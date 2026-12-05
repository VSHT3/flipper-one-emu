// SPDX-License-Identifier: GPL-2.0
/*
 * f1emu: the controller of the microSD slot.
 *
 * QEMU's `virt` machine has no SD controller, so `f1emu start --sd` puts the
 * card into QEMU's SD host controller on the PCI bus (`-device sdhci-pci`),
 * a plain SDHCI with nothing of any vendor about it.
 *
 * The kernel's own driver for such controllers, sdhci-pci, is not an option:
 * its Kconfig entry selects MMC_SDHCI_IO_ACCESSORS, which puts six more
 * members at the front of struct sdhci_ops, and the SDHCI core is built into
 * the Flipper kernel without them. A sdhci-pci module would hand that core a
 * structure it reads differently. This is the part of sdhci-pci a standard
 * controller needs, compiled against the core as the running kernel has it.
 */
#include <linux/module.h>
#include <linux/pci.h>
#include <linux/mmc/host.h>

#include "sdhci.h"

/*
 * QEMU saves this controller's registers with a snapshot of the machine but not
 * its PCI configuration. After `f1emu suspend` and the next start the device is
 * back as it leaves a reset, with no address for its registers and memory
 * access off; the OS, which knows nothing of that, reads all ones. The first
 * command then fails before it reaches the card, and the SDHCI core resets the
 * controller: the moment to put the configuration back. The command is tried
 * again by the block layer and goes through.
 */
static void f1emu_sdhci_reset(struct sdhci_host *host, u8 mask)
{
	struct pci_dev *pdev = to_pci_dev(mmc_dev(host->mmc));
	u16 command;

	pci_read_config_word(pdev, PCI_COMMAND, &command);
	if (!(command & PCI_COMMAND_MEMORY)) {
		pci_restore_state(pdev);
		pci_save_state(pdev);	/* restoring uses the saved state up */
	}
	sdhci_reset(host, mask);
}

static const struct sdhci_ops f1emu_sdhci_ops = {
	.set_clock		= sdhci_set_clock,
	.set_bus_width		= sdhci_set_bus_width,
	.reset			= f1emu_sdhci_reset,
	.set_uhs_signaling	= sdhci_set_uhs_signaling,
};

static int f1emu_sdhci_probe(struct pci_dev *pdev, const struct pci_device_id *id)
{
	struct sdhci_host *host;
	int ret;

	ret = pcim_enable_device(pdev);
	if (ret)
		return ret;
	host = sdhci_alloc_host(&pdev->dev, 0);
	if (IS_ERR(host))
		return PTR_ERR(host);
	host->ioaddr = pcim_iomap_region(pdev, 0, KBUILD_MODNAME);
	if (IS_ERR(host->ioaddr))
		return PTR_ERR(host->ioaddr);
	host->hw_name = "f1emu microSD slot";
	host->ops = &f1emu_sdhci_ops;
	host->irq = pdev->irq;
	pci_set_master(pdev);
	pci_save_state(pdev);
	pci_set_drvdata(pdev, host);
	return sdhci_add_host(host);
}

static void f1emu_sdhci_remove(struct pci_dev *pdev)
{
	sdhci_remove_host(pci_get_drvdata(pdev), 0);
}

static const struct pci_device_id f1emu_sdhci_ids[] = {
	{ PCI_DEVICE_CLASS(PCI_CLASS_SYSTEM_SDHCI << 8, 0xffff00) },
	{ }
};
MODULE_DEVICE_TABLE(pci, f1emu_sdhci_ids);

static struct pci_driver f1emu_sdhci_driver = {
	.name		= KBUILD_MODNAME,
	.id_table	= f1emu_sdhci_ids,
	.probe		= f1emu_sdhci_probe,
	.remove		= f1emu_sdhci_remove,
};
module_pci_driver(f1emu_sdhci_driver);

MODULE_DESCRIPTION("f1emu: the microSD slot, QEMU's SD host controller on PCI");
MODULE_LICENSE("GPL");
