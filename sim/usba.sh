#!/bin/sh
# f1emu: a pretend device in the Flipper's USB-A port. The kernel's loopback
# USB port (dummy_hcd) is loaded with two pairs of ports. The first is USB-C1
# (usbpc.sh): the Flipper is the device there. The second is USB-A: the
# Flipper is the host, and the device is a gadget made here, a flash drive, a
# serial adapter or a keyboard, out of the kernel's own gadget functions. The
# OS finds it the way it finds a real one: lsusb, a disk, a tty, a keyboard.
#
#   usba.sh stick|serial|keyboard   plug one in (whatever was in comes out)
#   usba.sh none                    pull it out
#   usba.sh type MODS.KEY ...       press keys of the keyboard, one after another
set -e
D=/run/f1emu
G=/sys/kernel/config/usb_gadget/f1emu-usba
UDC=dummy_udc.1
HOST=/sys/devices/platform/dummy_hcd.1
IMG=$D/usba.img

# The flash drive: 64 MB with one FAT32 partition, as they come from the shop,
# and a couple of files. Made once: the same stick goes in again later, with
# whatever the Flipper wrote to it, until the guest stops.
stick() {
  [ -e $IMG ] && return 0
  truncate -s 64M $IMG.new
  # The partition table by hand (type 0x0c from sector 2048 to the end): the
  # image has no tool that writes one without being asked questions.
  printf '\000\040\041\000\014\050\040\010\000\010\000\000\000\370\001\000' | dd of=$IMG.new bs=1 seek=446 conv=notrunc 2>/dev/null
  printf '\125\252' | dd of=$IMG.new bs=1 seek=510 conv=notrunc 2>/dev/null
  loop=$(losetup -f --show -o 1048576 $IMG.new)
  busybox mkdosfs -n F1EMU "$loop" >/dev/null
  mkdir -p $D/usba.mnt
  mount "$loop" $D/usba.mnt
  mkdir $D/usba.mnt/notes
  echo "A pretend flash drive, plugged into the Flipper's USB-A port by \`f1emu sim usba stick\`." > $D/usba.mnt/README.TXT
  echo "It keeps what is written to it until the emulator stops." >> $D/usba.mnt/README.TXT
  echo "Hello from USB-A." > $D/usba.mnt/notes/hello.txt
  umount $D/usba.mnt
  losetup -d "$loop"
  mv $IMG.new $IMG
}

# Wait for what the Flipper's own side makes of the device, and name its file in /dev.
found() {
  i=0
  while :; do
    for f in $HOST/usb*/*-1/$1; do
      [ ! -e "$f" ] || { echo "/dev/$2${f##*/}"; return 0; }
    done
    i=$((i + 1))
    [ $i -lt 100 ] || { echo "the Flipper did not take the $3 in USB-A; see \`dmesg\` in the guest" >&2; return 1; }
    sleep 0.1
  done
}

unplug() {
  rm -f $D/usba $D/usba.hidg
  systemctl stop f1emu-usba-serial 2>/dev/null || true
  [ -d $G ] || return 0
  umount $G/UDC 2>/dev/null || true
  echo "" > $G/UDC 2>/dev/null || true
  for f in $G/configs/c.1/*.*; do [ ! -L "$f" ] || rm "$f"; done
  for f in $G/functions/*; do [ ! -d "$f" ] || rmdir "$f"; done
  rmdir $G/configs/c.1/strings/0x409 $G/configs/c.1 $G/strings/0x409 $G 2>/dev/null || true
  [ ! -d $G ] || { echo "the device in USB-A could not be taken apart; see $G in the guest" >&2; exit 1; }
}

plug() {
  if [ ! -e /sys/class/udc/$UDC ]; then
    [ ! -e /sys/class/udc/dummy_udc.0 ] || { echo "this guest's loopback USB port was loaded with one pair of ports, by an older f1emu; restart the instance" >&2; exit 1; }
    insmod $D/dummy_hcd.ko num=2
  fi
  case "$1" in
    stick) product="Flash Drive"; id=0xa4a5; stick;;
    serial) product="Serial Adapter"; id=0xa4a7;;
    keyboard) product="Keyboard"; id=0xa4ac;;
  esac
  mkdir -p $G/strings/0x409 $G/configs/c.1/strings/0x409
  # The numbers Linux's own gadgets of these three kinds go by, so lsusb names them.
  echo 0x0525 > $G/idVendor
  echo $id > $G/idProduct
  echo 0x0200 > $G/bcdUSB
  echo f1emu > $G/strings/0x409/manufacturer
  echo "$product" > $G/strings/0x409/product
  echo F1E0000000A1 > $G/strings/0x409/serialnumber
  echo "$product" > $G/configs/c.1/strings/0x409/configuration
  echo 100 > $G/configs/c.1/MaxPower
  case "$1" in
    stick)
      F=$G/functions/mass_storage.0
      mkdir $F
      echo 1 > $F/lun.0/removable
      echo "f1emu   Flash Drive     0100" > $F/lun.0/inquiry_string
      echo $IMG > $F/lun.0/file;;
    serial)
      # Gadget serial ports are numbered as they are made, and the OS puts its
      # login prompt on number 0 (90-flipserial.rules), which has to stay the
      # port of its own gadget on USB-C1. While that gadget is not there (not
      # started yet, or an app holds the port) a placeholder keeps the number.
      F=$G/functions/acm.usba
      mkdir $G/functions/acm.hold $F
      rmdir $G/functions/acm.hold;;
    keyboard)
      F=$G/functions/hid.usba
      mkdir $F
      echo 1 > $F/protocol
      echo 1 > $F/subclass
      echo 8 > $F/report_length
      # The boot keyboard's report: modifiers, a spare byte, six keys. In octal: dash's printf has no hex.
      printf '\005\001\011\006\241\001\005\007\031\340\051\347\025\000\045\001\165\001\225\010\201\002\225\001\165\010\201\003\225\005\165\001\005\010\031\001\051\005\221\002\225\001\165\003\221\003\225\006\165\010\025\000\045\145\005\007\031\000\051\145\201\000\300' > $F/report_desc;;
  esac
  ln -s $F $G/configs/c.1/
  echo $UDC > $G/UDC
  # flipctl gives an app the device port (USB Keyboard, Audio Bridge, Device
  # Bridge) only while no gadget at all is bound, as is right on a board with
  # one device port. This one is on a port the board does not have, so it says
  # of itself what an unbound gadget says: nothing.
  : > $D/usba.unbound
  mount --bind $D/usba.unbound $G/UDC
  case "$1" in
    stick) node=$(found '*:1.0/host*/target*/*/block/sd*/sd*1' "" "flash drive");;
    serial)
      node=$(found '*:1.0/tty/ttyACM*' "" "serial adapter")
      # What is wired to the adapter: its own output. Every byte comes back.
      tty=/dev/ttyGS$(cat $F/port_num)
      systemd-run -q --unit f1emu-usba-serial sh -c "stty -F $tty raw -echo && exec cat $tty > $tty";;
    keyboard)
      node=$(found '*:1.0/*/input/input*/event*' input/ "keyboard")
      echo "/dev/$(sed -n 's/^DEVNAME=//p' "/sys/dev/char/$(cat $F/dev)/uevent")" > $D/usba.hidg;;
  esac
  echo "$1 $node" > $D/usba
  echo "$node"
}

case "$1" in
  stick|serial|keyboard)
    [ "$(cut -d' ' -f1 $D/usba 2>/dev/null)" != "$1" ] || { cut -d' ' -f2 $D/usba; exit 0; }
    unplug
    # A device that did not make it all the way in comes out again.
    trap '[ -e $D/usba ] || unplug' EXIT
    plug "$1"
    ;;
  none)
    unplug
    ;;
  type)
    # Each key goes down and up again. A report waits for the Flipper to ask
    # for it, which it does while something there has the keyboard open.
    hidg=$(cat $D/usba.hidg 2>/dev/null) || { echo "no keyboard in USB-A" >&2; exit 1; }
    shift
    for key; do
      printf "\\$(printf %03o "${key%.*}")\\000\\$(printf %03o "${key#*.}")\\000\\000\\000\\000\\000" > "$hidg"
      printf '\000\000\000\000\000\000\000\000' > "$hidg"
    done
    ;;
esac
