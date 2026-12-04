// SPDX-License-Identifier: GPL-2.0
/*
 * f1emu: three small things of the Flipper One's M.2 slot that no kernel test
 * driver provides.
 *
 * The slot's radio switch: an rfkill named "M.2 WWAN", as rfkill-gpio makes
 * on the device from the W_DISABLE1# line. flipctl finds it by that name.
 *
 * The modem's network interface: flipctl tells a modem's interface from an
 * Ethernet port by its DEVTYPE, and the pretend operator's end of the cable
 * (sim/cell.sh) is a veth, which has none. The interface named by `wwan=`
 * is given the type until it goes away.
 *
 * The SIM selector: one output of the GPIO1 bank, high for the SIM tray and
 * low for the eSIM chip. flipctl looks for the bank by its address, asks for
 * line C0 and sets it; the level stays when the line is let go, as on the
 * device. It is also the parameter sim_sel, for sim/modemmanager to read.
 */
#include <linux/gpio/driver.h>
#include <linux/module.h>
#include <linux/netdevice.h>
#include <linux/platform_device.h>
#include <linux/rfkill.h>
#include <linux/rtnetlink.h>

static char *wwan = "wwan0";
module_param(wwan, charp, 0444);
MODULE_PARM_DESC(wwan, "interface to mark as a modem's");

/* GPIO1_C0, as flipctl counts it: 2 * 8 + 0. High at boot, as the device tree sets it. */
#define SIM_SEL 16
static int sim_sel = 1;
module_param(sim_sel, int, 0644);
MODULE_PARM_DESC(sim_sel, "SIM selector: 1 the SIM tray, 0 the eSIM");

static struct platform_device *slot;
static struct platform_device *bank;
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

static int f1emu_netdev_event(struct notifier_block *nb, unsigned long event, void *ptr)
{
	if (event == NETDEV_UNREGISTER && netdev_notifier_info_to_dev(ptr) == marked) {
		marked->dev.type = NULL;
		marked = NULL;
	}
	return NOTIFY_DONE;
}

static struct notifier_block f1emu_netdev_nb = { .notifier_call = f1emu_netdev_event };

static int __init f1emu_init(void)
{
	struct net_device *dev;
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
	err = register_netdevice_notifier(&f1emu_netdev_nb);
	if (err)
		goto no_notifier;
	rtnl_lock();
	dev = __dev_get_by_name(&init_net, wwan);
	if (dev && !dev->dev.type) {
		dev->dev.type = &wwan_type;
		marked = dev;
	}
	rtnl_unlock();
	return 0;

no_notifier:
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
	unregister_netdevice_notifier(&f1emu_netdev_nb);
	rtnl_lock();
	if (marked)
		marked->dev.type = NULL;
	rtnl_unlock();
	gpiochip_remove(&f1emu_gpio);
	platform_device_unregister(bank);
	rfkill_unregister(radio);
	rfkill_destroy(radio);
	platform_device_unregister(slot);
}

module_init(f1emu_init);
module_exit(f1emu_exit);
MODULE_DESCRIPTION("f1emu: Flipper One M.2 radio switch, SIM selector and modem interface type");
MODULE_LICENSE("GPL");
