#!/bin/sh
# f1emu: what Flipper's boot menu needs to run in QEMU. `f1emu start
# --boot-menu` adds this to the menu's initramfs as /etc/init.d/S05f1emu,
# with the files of /lib/f1emu, and the menu's own init runs it before udev.
[ "$1" = start ] || exit 0
D=/lib/f1emu

# QEMU's disk and console. The kernel has their drivers as modules, and the
# menu's image has no modules at all: it is made to run on whatever kernel
# the boot loader hands it. These three come out of the OS image.
for m in virtio_mmio virtio_blk virtio_console; do insmod $D/$m.ko; done

# The menu draws in characters on the debug UART as well as on the panel. Its
# launcher takes for that UART the first console=ttyS*, ttyAMA* or ttyFIQ* of
# the kernel command line that is a device. QEMU's console is hvc0, so hvc0
# also goes by the name f1emu puts on the command line.
i=0
while [ ! -c /dev/hvc0 ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
ln -sf hvc0 /dev/ttyFIQ0

# The menu finds the filesystems that hold profiles by partition type: the
# root partition of a Flipper's storage. An instance's disk is that partition
# alone, with no table around it, so udev is told the type.
echo 'SUBSYSTEM=="block", KERNEL=="vda", ENV{ID_PART_ENTRY_TYPE}="b921b045-1df0-41c3-af44-4c6f280d3fae"' \
  > /etc/udev/rules.d/61-f1emu.rules

# boot-profile hands over to a profile without a second kernel boot only on
# the board the profile's device tree is for, and asks the running tree which
# board this is. QEMU's tree names none ("the running device tree names no
# board"). It is shown the Flipper One's instead, as the OS image has it.
# That file has no memory node, which is as well: a profile the tool will not
# pivot into (one with device tree overlays, such as No-Graphics) it would
# boot with a Rockchip device tree, in a machine that has none of that
# hardware, and without the memory node it refuses and says so.
fdtget -ts $D/fdt / compatible | tr ' \n' '\0\0' > $D/compatible
mount --bind $D/compatible /sys/firmware/devicetree/base/compatible
mount --bind $D/fdt /sys/firmware/fdt
