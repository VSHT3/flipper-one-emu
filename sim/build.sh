#!/bin/bash
# f1emu: builds the hardware simulators for the kernel this guest is running.
# Runs inside a throwaway instance, with the image's own compiler, so the
# modules match the kernel exactly. Results land in /root/out.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
REL=$(uname -r)
SHA=${REL##*-g}
[ "$SHA" != "$REL" ] || { echo "kernel $REL does not name the commit it was built from"; exit 1; }
apt-get update -qq
apt-get install -y -qq flex bison bc libssl-dev libelf-dev >/dev/null
rm -rf /root/k /root/out
mkdir -p /root/k /root/out
cd /root/k
# Into a file first, so curl can try again: GitHub answers 429 while it is
# still packing the archive of a commit nobody asked for before, which the
# kernel of a new image always is.
curl -fsSL --retry 8 --retry-delay 20 -o /root/k.tar.gz "https://github.com/flipperdevices/flipper-linux-kernel/archive/$SHA.tar.gz"
tar xzf /root/k.tar.gz --strip-components=1
rm /root/k.tar.gz
# test_power gives its battery's temperature as 26, meaning degrees, but the
# property counts tenths of a degree: the OS showed 2.6 °C. No parameter sets
# it. 25 °C is where Flipper's own model of the gauge starts.
sed -i 's/val->intval = 26;/val->intval = 250;/' drivers/power/supply/test_power.c
cp "/boot/config-$REL" .config
# PCI_HOST_GENERIC is the driver of QEMU's PCI bus, where the card of `--sd` and the
# drive of `--nvme` sit; it only adds a module. MMC_SDHCI_PCI must stay off: it selects
# MMC_SDHCI_IO_ACCESSORS, which changes a structure of the SDHCI core built into the
# running kernel (see f1emu_sdhci.c, which is used instead).
# BT_HCIVHCI is /dev/vhci, the kernel's end of a Bluetooth controller that a program
# plays (sim/btcontroller); it only adds a module too.
scripts/config -m MAC80211_HWSIM -m TEST_POWER -m WWAN_HWSIM -m VETH -m DRM_VIRTIO_GPU -m VIRTIO_INPUT -m USB_DUMMY_HCD \
  -m PCI_HOST_GENERIC -m BT_HCIVHCI
make olddefconfig >/dev/null
# The tarball has no git history, so the -g<commit> suffix has to be given back.
make -j"$(nproc)" LOCALVERSION="-g$SHA" modules_prepare >/dev/null
[ "$(cat include/config/kernel.release)" = "$REL" ] || { echo "version mismatch: built $(cat include/config/kernel.release), running $REL"; exit 1; }
# Without the full kernel build there is no symbol list to check against; the
# symbols exist in the running kernel, so missing ones are only warnings here.
MODULES="drivers/net/wireless/virtual/mac80211_hwsim.ko drivers/power/supply/test_power.ko drivers/net/wwan/wwan_hwsim.ko
  drivers/net/veth.ko drivers/gpu/drm/virtio/virtio-gpu.ko drivers/virtio/virtio_dma_buf.ko drivers/virtio/virtio_input.ko
  drivers/usb/gadget/udc/dummy_hcd.ko drivers/pci/controller/pci-host-generic.ko drivers/bluetooth/hci_vhci.ko"
make -j"$(nproc)" LOCALVERSION="-g$SHA" KBUILD_MODPOST_WARN=1 $MODULES 2>&1 | grep -v 'modpost' || true
cp $MODULES /root/out/
# The project's own modules (f1emu_*.c, copied in beside this script), against the same
# tree. The SD controller's is built on the SDHCI core's header, which is not a public one.
for own in f1emu_sim f1emu_sdhci; do
  mkdir -p "/root/$own"
  cp "/root/$own.c" "/root/$own/"
  printf 'obj-m := %s.o\nccflags-y := -I$(srctree)/drivers/mmc/host\n' "$own" > "/root/$own/Makefile"
  make -j"$(nproc)" LOCALVERSION="-g$SHA" KBUILD_MODPOST_WARN=1 M="/root/$own" modules 2>&1 | grep -v 'modpost' || true
  cp "/root/$own/$own.ko" /root/out/
done
