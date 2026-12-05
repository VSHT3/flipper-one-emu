// SPDX-License-Identifier: GPL-2.0
/*
 * f1emu: the small things of the Flipper One's board that no kernel test
 * driver provides.
 *
 * The M.2 slot's radio switch: an rfkill named "M.2 WWAN", as rfkill-gpio makes
 * on the device from the W_DISABLE1# line. flipctl finds it by that name.
 *
 * The modem's network interface: flipctl tells a modem's interface from an
 * Ethernet port by its DEVTYPE, and the pretend operator's end of the cable
 * (sim/cell.sh) is a veth, which has none. The interface named by `wwan=`
 * is given the type, whether it is there already or comes later, until it
 * goes away.
 *
 * The SIM selector: one output of the GPIO1 bank, high for the SIM tray and
 * low for the eSIM chip. flipctl looks for the bank by its address, asks for
 * line C0 and sets it; the level stays when the line is let go, as on the
 * device. It is also the parameter sim_sel, for sim/modemmanager to read.
 *
 * The GPIO port: the GPIO4 bank, whose lines A2 to B5 are the port's twelve
 * CPU pins. Flipper OS gathers them into the chip ext_gpio itself
 * (ext-gpio.sh, through gpio-aggregator), by the bank's label. What the guest
 * drives reads back from the parameters ext_dir and ext_out; what is put on a
 * pin from outside is written to ext_in as "<offset>=<0|1>", and an input
 * that waits for an edge gets its interrupt.
 *
 * The LEDs, with `mcu=1`: the MCU's LED registers behind a register map, on a
 * device with a child named flipper-one-leds. The kernel's own driver for the
 * board's LED controller binds to that and makes the four network LEDs and
 * the group brightnesses exactly as on the device. What it sent the MCU reads
 * back from the parameter led_state.
 */
#include <linux/gpio/driver.h>
#include <linux/interrupt.h>
#include <linux/irq.h>
#include <linux/jiffies.h>
#include <linux/module.h>
#include <linux/netdevice.h>
#include <linux/platform_device.h>
#include <linux/regmap.h>
#include <linux/rfkill.h>
#include <linux/rtnetlink.h>
#include <linux/spinlock.h>

static char *wwan = "wwan0";
module_param(wwan, charp, 0444);
MODULE_PARM_DESC(wwan, "interface to mark as a modem's");

/* GPIO1_C0, as flipctl counts it: 2 * 8 + 0. High at boot, as the device tree sets it. */
#define SIM_SEL 16
static int sim_sel = 1;
module_param(sim_sel, int, 0644);
MODULE_PARM_DESC(sim_sel, "SIM selector: 1 the SIM tray, 0 the eSIM");

/*
 * Off unless asked for. With the controller there flipctl drives the lamps and
 * shows its Haptics & LEDs menu, which moves the rows below it: an f1emu that
 * loads this module without knowing of the LEDs keeps the device it had.
 */
static bool mcu;
module_param(mcu, bool, 0444);
MODULE_PARM_DESC(mcu, "also be the MCU's LED controller");

static struct platform_device *slot;
static struct platform_device *bank;
static struct platform_device *ext_bank;
static struct platform_device *mcu_dev;
static struct platform_device *mcu_leds;
static struct regmap *mcu_map;
static struct rfkill *radio;
static struct net_device *marked;
static const struct device_type wwan_type = { .name = "wwan" };

/* Nothing to switch: sim/modemmanager reads the state and plays the modem's part. */
static int f1emu_set_block(void *data, bool blocked)
{
	return 0;
}

static const struct rfkill_ops f1emu_rfkill_ops = { .set_block = f1emu_set_block };

static int f1emu_gpio_get(struct gpio_chip *gc, unsigned int offset)
{
	return offset == SIM_SEL ? sim_sel : 0;
}

static int f1emu_gpio_set(struct gpio_chip *gc, unsigned int offset, int value)
{
	if (offset == SIM_SEL)
		sim_sel = !!value;
	return 0;
}

static int f1emu_gpio_get_direction(struct gpio_chip *gc, unsigned int offset)
{
	return GPIO_LINE_DIRECTION_OUT;
}

static int f1emu_gpio_input(struct gpio_chip *gc, unsigned int offset)
{
	return 0;
}

static struct gpio_chip f1emu_gpio = {
	.label = "f1emu-gpio1",
	.owner = THIS_MODULE,
	.base = -1,
	.ngpio = 32,
	.get = f1emu_gpio_get,
	.set = f1emu_gpio_set,
	.get_direction = f1emu_gpio_get_direction,
	.direction_input = f1emu_gpio_input,
	.direction_output = f1emu_gpio_set,
};

/*
 * The GPIO4 bank, one bit a line. A line is an input until the guest makes it
 * an output, as the pins are after reset, and stays what it was made when it
 * is let go. An output reads back what the guest drives; what is put on it
 * from outside waits until it is an input again.
 */
static DEFINE_SPINLOCK(ext_lock);
static u32 ext_dir;		/* 1: the guest drives the line */
static u32 ext_out;		/* the level the guest drives */
static u32 ext_in;		/* the level put on the pin from outside */
static u32 ext_irq_on;		/* the guest waits for an edge */
static u8 ext_irq_type[32];
module_param(ext_dir, uint, 0444);
MODULE_PARM_DESC(ext_dir, "GPIO4 lines the guest drives, a bit each");
module_param(ext_out, uint, 0444);
MODULE_PARM_DESC(ext_out, "levels the guest drives on GPIO4, a bit each");

static int ext_get(struct gpio_chip *gc, unsigned int offset)
{
	return !!((ext_dir & BIT(offset) ? ext_out : ext_in) & BIT(offset));
}

static int ext_set(struct gpio_chip *gc, unsigned int offset, int value)
{
	unsigned long flags;

	spin_lock_irqsave(&ext_lock, flags);
	if (value)
		ext_out |= BIT(offset);
	else
		ext_out &= ~BIT(offset);
	spin_unlock_irqrestore(&ext_lock, flags);
	return 0;
}

static int ext_get_direction(struct gpio_chip *gc, unsigned int offset)
{
	return ext_dir & BIT(offset) ? GPIO_LINE_DIRECTION_OUT : GPIO_LINE_DIRECTION_IN;
}

static int ext_direction_input(struct gpio_chip *gc, unsigned int offset)
{
	unsigned long flags;

	spin_lock_irqsave(&ext_lock, flags);
	ext_dir &= ~BIT(offset);
	spin_unlock_irqrestore(&ext_lock, flags);
	return 0;
}

static int ext_direction_output(struct gpio_chip *gc, unsigned int offset, int value)
{
	unsigned long flags;

	spin_lock_irqsave(&ext_lock, flags);
	if (value)
		ext_out |= BIT(offset);
	else
		ext_out &= ~BIT(offset);
	ext_dir |= BIT(offset);
	spin_unlock_irqrestore(&ext_lock, flags);
	return 0;
}

static void ext_irq_mask(struct irq_data *d)
{
	struct gpio_chip *gc = irq_data_get_irq_chip_data(d);
	unsigned long flags;

	spin_lock_irqsave(&ext_lock, flags);
	ext_irq_on &= ~BIT(irqd_to_hwirq(d));
	spin_unlock_irqrestore(&ext_lock, flags);
	gpiochip_disable_irq(gc, irqd_to_hwirq(d));
}

static void ext_irq_unmask(struct irq_data *d)
{
	struct gpio_chip *gc = irq_data_get_irq_chip_data(d);
	unsigned long flags;

	gpiochip_enable_irq(gc, irqd_to_hwirq(d));
	spin_lock_irqsave(&ext_lock, flags);
	ext_irq_on |= BIT(irqd_to_hwirq(d));
	spin_unlock_irqrestore(&ext_lock, flags);
}

static int ext_irq_set_type(struct irq_data *d, unsigned int type)
{
	if (type & ~IRQ_TYPE_EDGE_BOTH)
		return -EINVAL;
	ext_irq_type[irqd_to_hwirq(d)] = type;
	return 0;
}

static const struct irq_chip ext_irq_chip = {
	.name = "f1emu-gpio4",
	.irq_mask = ext_irq_mask,
	.irq_unmask = ext_irq_unmask,
	.irq_set_type = ext_irq_set_type,
	.flags = IRQCHIP_IMMUTABLE,
	GPIOCHIP_IRQ_RESOURCE_HELPERS,
};

/* The label is the SoC driver's name for the bank, which ext-gpio.sh asks for. */
static struct gpio_chip f1emu_ext = {
	.label = "gpio4",
	.owner = THIS_MODULE,
	.base = -1,
	.ngpio = 32,
	.get = ext_get,
	.set = ext_set,
	.get_direction = ext_get_direction,
	.direction_input = ext_direction_input,
	.direction_output = ext_direction_output,
};

/* "<offset>=<0|1>": one pin at a time, so two writers cannot undo each other. */
static int ext_in_set(const char *val, const struct kernel_param *kp)
{
	unsigned int offset, level;
	unsigned long flags;
	bool edge;

	if (sscanf(val, "%u=%u", &offset, &level) != 2 || offset >= 32 || level > 1)
		return -EINVAL;
	spin_lock_irqsave(&ext_lock, flags);
	edge = level != !!(ext_in & BIT(offset)) && !(ext_dir & BIT(offset)) &&
	       ext_irq_on & BIT(offset) &&
	       ext_irq_type[offset] & (level ? IRQ_TYPE_EDGE_RISING : IRQ_TYPE_EDGE_FALLING);
	if (level)
		ext_in |= BIT(offset);
	else
		ext_in &= ~BIT(offset);
	spin_unlock_irqrestore(&ext_lock, flags);
	if (edge && f1emu_ext.irq.domain)
		generic_handle_domain_irq_safe(f1emu_ext.irq.domain, offset);
	return 0;
}

static const struct kernel_param_ops ext_in_ops = { .set = ext_in_set, .get = param_get_uint };
module_param_cb(ext_in, &ext_in_ops, &ext_in, 0644);
MODULE_PARM_DESC(ext_in, "levels put on GPIO4 pins from outside, a bit each; write <offset>=<0|1>");

/*
 * The MCU's LED registers, as the kernel's flipper-one-mcu.h numbers them
 * (not included: kernels of older builds have no such file). Three group
 * brightnesses, each scaling a group of LEDs, 255 being full, then the
 * colours of the four network LEDs in RGB565.
 */
#define MCU_LEDS_GROUP	0x0300	/* link, power, wattmeter */
#define MCU_LEDS_COLOR	0x0310	/* link, wifi, eth1, eth0 */
static u16 mcu_group[3] = { 255, 255, 255 };
static u16 mcu_color[4];
static unsigned long mcu_changed[4];	/* when the colour last changed, in jiffies */

static int mcu_reg_read(void *context, unsigned int reg, unsigned int *val)
{
	unsigned int i = (reg - MCU_LEDS_GROUP) / 2, c = (reg - MCU_LEDS_COLOR) / 2;

	if (reg >= MCU_LEDS_GROUP && i < ARRAY_SIZE(mcu_group))
		*val = mcu_group[i];
	else if (reg >= MCU_LEDS_COLOR && c < ARRAY_SIZE(mcu_color))
		*val = mcu_color[c];
	else
		return -EIO;
	return 0;
}

static int mcu_reg_write(void *context, unsigned int reg, unsigned int val)
{
	unsigned int i = (reg - MCU_LEDS_GROUP) / 2, c = (reg - MCU_LEDS_COLOR) / 2;

	if (reg >= MCU_LEDS_GROUP && i < ARRAY_SIZE(mcu_group)) {
		mcu_group[i] = val & 0xff;
	} else if (reg >= MCU_LEDS_COLOR && c < ARRAY_SIZE(mcu_color)) {
		if (mcu_color[c] != val) {
			mcu_color[c] = val;
			mcu_changed[c] = jiffies;
		}
	} else {
		return -EIO;
	}
	return 0;
}

static const struct regmap_config mcu_regmap_config = {
	.reg_bits = 16,
	.reg_stride = 2,
	.val_bits = 16,
	.max_register = MCU_LEDS_COLOR + 2 * (ARRAY_SIZE(mcu_color) - 1),
	.reg_read = mcu_reg_read,
	.reg_write = mcu_reg_write,
};

/*
 * One line: each LED's colour as the MCU has it and the milliseconds since it
 * last changed, which tells a breathing lamp from a steady one, then the
 * group brightnesses.
 */
static int led_state_get(char *buf, const struct kernel_param *kp)
{
	static const char * const names[] = { "link", "wifi", "eth1", "eth0" };
	unsigned long now = jiffies;
	int i, n = 0;

	for (i = 0; i < ARRAY_SIZE(names); i++)
		n += sysfs_emit_at(buf, n, "%s=%04x,%u ", names[i], mcu_color[i],
				   jiffies_to_msecs(now - mcu_changed[i]));
	n += sysfs_emit_at(buf, n, "groups=%u,%u,%u\n", mcu_group[0], mcu_group[1], mcu_group[2]);
	return n;
}

static const struct kernel_param_ops led_state_ops = { .get = led_state_get };
module_param_cb(led_state, &led_state_ops, NULL, 0444);
MODULE_PARM_DESC(led_state, "what the LED driver sent the MCU");

static int __init mcu_init(void)
{
	int i, err;

	for (i = 0; i < ARRAY_SIZE(mcu_changed); i++)
		mcu_changed[i] = jiffies;
	mcu_dev = platform_device_register_simple("f1emu-mcu", PLATFORM_DEVID_NONE, NULL, 0);
	if (IS_ERR(mcu_dev))
		return PTR_ERR(mcu_dev);
	mcu_map = regmap_init(&mcu_dev->dev, NULL, NULL, &mcu_regmap_config);
	err = PTR_ERR_OR_ZERO(mcu_map);
	if (err)
		goto no_map;
	/* The LED driver takes the register map from its parent, as from the MCU's own driver. */
	mcu_leds = platform_device_register_data(&mcu_dev->dev, "flipper-one-leds", PLATFORM_DEVID_NONE, NULL, 0);
	err = PTR_ERR_OR_ZERO(mcu_leds);
	if (err)
		goto no_leds;
	return 0;

no_leds:
	regmap_exit(mcu_map);
no_map:
	platform_device_unregister(mcu_dev);
	return err;
}

static void mcu_exit(void)
{
	platform_device_unregister(mcu_leds);
	regmap_exit(mcu_map);
	platform_device_unregister(mcu_dev);
}

/* The name is taken at POST_INIT so that the first uevent already carries the type. */
static int f1emu_netdev_event(struct notifier_block *nb, unsigned long event, void *ptr)
{
	struct net_device *dev = netdev_notifier_info_to_dev(ptr);

	switch (event) {
	case NETDEV_POST_INIT:
	case NETDEV_REGISTER:
	case NETDEV_CHANGENAME:
		if (!marked && !dev->dev.type && net_eq(dev_net(dev), &init_net) && !strcmp(dev->name, wwan)) {
			dev->dev.type = &wwan_type;
			marked = dev;
		}
		break;
	case NETDEV_UNREGISTER:
		if (dev == marked) {
			marked->dev.type = NULL;
			marked = NULL;
		}
		break;
	}
	return NOTIFY_DONE;
}

static struct notifier_block f1emu_netdev_nb = { .notifier_call = f1emu_netdev_event };

static int __init f1emu_init(void)
{
	struct gpio_irq_chip *girq = &f1emu_ext.irq;
	int err;

	slot = platform_device_register_simple("f1emu-m2", PLATFORM_DEVID_NONE, NULL, 0);
	if (IS_ERR(slot))
		return PTR_ERR(slot);
	radio = rfkill_alloc("M.2 WWAN", &slot->dev, RFKILL_TYPE_WWAN, &f1emu_rfkill_ops, NULL);
	err = radio ? rfkill_register(radio) : -ENOMEM;
	if (err)
		goto no_radio;
	/* The name is the address flipctl finds the bank by. */
	bank = platform_device_register_simple("2ae10000.gpio", PLATFORM_DEVID_NONE, NULL, 0);
	err = PTR_ERR_OR_ZERO(bank);
	if (err)
		goto no_bank;
	f1emu_gpio.parent = &bank->dev;
	err = gpiochip_add_data(&f1emu_gpio, NULL);
	if (err)
		goto no_chip;
	ext_bank = platform_device_register_simple("2ae40000.gpio", PLATFORM_DEVID_NONE, NULL, 0);
	err = PTR_ERR_OR_ZERO(ext_bank);
	if (err)
		goto no_ext_bank;
	f1emu_ext.parent = &ext_bank->dev;
	gpio_irq_chip_set_chip(girq, &ext_irq_chip);
	girq->handler = handle_simple_irq;
	girq->default_type = IRQ_TYPE_NONE;
	err = gpiochip_add_data(&f1emu_ext, NULL);
	if (err)
		goto no_ext_chip;
	/* Registering also tells of every interface there is, the one to mark among them. */
	err = register_netdevice_notifier(&f1emu_netdev_nb);
	if (err)
		goto no_notifier;
	err = mcu ? mcu_init() : 0;
	if (err)
		goto no_mcu;
	return 0;

no_mcu:
	unregister_netdevice_notifier(&f1emu_netdev_nb);
	rtnl_lock();
	if (marked)
		marked->dev.type = NULL;
	rtnl_unlock();
no_notifier:
	gpiochip_remove(&f1emu_ext);
no_ext_chip:
	platform_device_unregister(ext_bank);
no_ext_bank:
	gpiochip_remove(&f1emu_gpio);
no_chip:
	platform_device_unregister(bank);
no_bank:
	rfkill_unregister(radio);
no_radio:
	if (radio)
		rfkill_destroy(radio);
	platform_device_unregister(slot);
	return err;
}

static void __exit f1emu_exit(void)
{
	if (mcu)
		mcu_exit();
	unregister_netdevice_notifier(&f1emu_netdev_nb);
	rtnl_lock();
	if (marked)
		marked->dev.type = NULL;
	rtnl_unlock();
	gpiochip_remove(&f1emu_ext);
	platform_device_unregister(ext_bank);
	gpiochip_remove(&f1emu_gpio);
	platform_device_unregister(bank);
	rfkill_unregister(radio);
	rfkill_destroy(radio);
	platform_device_unregister(slot);
}

module_init(f1emu_init);
module_exit(f1emu_exit);
MODULE_DESCRIPTION("f1emu: Flipper One M.2 radio switch, SIM selector, modem interface type, GPIO port and LED controller");
MODULE_LICENSE("GPL");
