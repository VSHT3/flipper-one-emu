#!/bin/sh
# f1emu: a pretend laptop on the Flipper's USB-C1 port. The cable is the
# kernel's loopback USB port (dummy_hcd): the OS puts its real gadget on it,
# network link, serial console and MTP, as it does on the device, and what a
# computer would see at the other end appears here. The network card of that
# end is the laptop's (a network namespace); the OS's own settings give it an
# address. Sharing the Flipper's internet over the link is this script's doing,
# not the OS's: it turns on forwarding and points the laptop at the Flipper.
#
# The other end is on a USB port of this same kernel, so the Flipper also sees
# its own gadget as a device plugged into it (lsusb, /dev/ttyACM0) for as long
# as the laptop is plugged in.
set -e
D=/run/f1emu
PORT=/sys/class/udc/dummy_udc.0
RULE=/run/udev/rules.d/00-f1emu-usbpc.rules
case "$1" in
  up)
    ip netns list | grep -q '^usblaptop' && exit 0
    # Whenever a network card shows up at the laptop's end it is the laptop's,
    # not the Flipper's to configure: `card` below takes it. An app that puts a
    # gadget of its own on the port (a keyboard, a sound card) takes the OS's
    # away and with it the card, which comes back as a new one afterwards.
    mkdir -p /run/udev/rules.d
    echo 'SUBSYSTEM=="net", ACTION=="add", SUBSYSTEMS=="platform", KERNELS=="dummy_hcd.0", NAME="f1usbpc", ENV{NM_UNMANAGED}="1", RUN+="/usr/bin/systemd-run -q --no-block /bin/sh /run/f1emu/usbpc.sh card"' > $RULE
    udevadm control --reload
    ip netns add usblaptop
    ip netns exec usblaptop ip link set lo up
    cat > $D/usbpc-dhcp.sh <<'S'
#!/bin/sh
case "$1" in bound|renew)
  ip addr replace "$ip/${mask:-24}" dev "$interface"
  ip route replace default via 10.0.0.1;;
esac
S
    chmod +x $D/usbpc-dhcp.sh
    mkdir -p /etc/netns/usblaptop
    # The OS's own resolv.conf points at a resolver on its loopback, which the
    # laptop cannot reach; this file lists the servers behind it.
    grep nameserver /run/systemd/resolve/resolv.conf > /etc/netns/usblaptop/resolv.conf
    sysctl -qw net.ipv4.ip_forward=1
    nft add table ip f1emu
    nft 'add chain ip f1emu post { type nat hook postrouting priority 100 ; }'
    nft add rule ip f1emu post ip saddr 10.0.0.0/24 oifname != "flipusb0" masquerade
    # Two pairs of ports from the start, the module cannot be loaded again
    # with more: the second is the USB-A port (usba.sh), which may also have
    # been the one to load it.
    [ -e $PORT ] || insmod $D/dummy_hcd.ko num=2
    if [ -n "$(cat $PORT/function 2>/dev/null)" ]; then
      echo connect > $PORT/soft_connect
    else
      # The OS gave up on its gadget at boot, for want of a port to put it on.
      # It takes the first port there is, which is this one.
      systemctl restart "$(systemctl list-unit-files 'usb-*gadget.service' --state=enabled --no-legend | cut -d' ' -f1 | head -1)"
    fi
    i=0
    until ip netns exec usblaptop ip link show usb0 >/dev/null 2>&1; do
      i=$((i + 1))
      [ $i -lt 150 ] || { echo "the Flipper's USB network link did not reach the laptop"; exit 1; }
      sleep 0.1
    done
    ;;
  card)
    # For a network card at the laptop's end of the cable. Started by udev as
    # a unit of its own: udev's helpers may not enter a network namespace.
    ip netns list | grep -q '^usblaptop' || exit 0
    ip link set f1usbpc netns usblaptop name usb0
    ip netns exec usblaptop ip link set usb0 up
    i=0
    until [ -e /sys/class/net/flipusb0 ] || [ $i -ge 50 ]; do i=$((i + 1)); sleep 0.1; done
    # The gadget says "cable connected" once, when its own end comes up, and
    # the laptop's card was not listening yet. Its end comes up once more.
    ip link set flipusb0 down
    ip link set flipusb0 up
    systemctl stop f1emu-usbpc 2>/dev/null || true
    systemd-run -q --unit f1emu-usbpc ip netns exec usblaptop busybox udhcpc -i usb0 -f -s $D/usbpc-dhcp.sh
    ;;
  down)
    rm -f $RULE
    udevadm control --reload
    systemctl stop f1emu-usbpc 2>/dev/null || true
    nft delete table ip f1emu 2>/dev/null || true
    # Pulling the plug takes the laptop's card with it.
    [ -e $PORT ] && echo disconnect > $PORT/soft_connect || true
    # Whatever still runs on the laptop goes with it, as in laptop.sh.
    pids=$(ip netns pids usblaptop 2>/dev/null) || true
    ip netns del usblaptop 2>/dev/null || true
    [ -z "$pids" ] || kill -HUP $pids 2>/dev/null || true
    rm -rf /etc/netns/usblaptop
    ;;
esac
