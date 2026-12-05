#!/bin/sh
# f1emu: a pretend laptop on a virtual network cable in the Flipper's second
# Ethernet port. The Flipper shares its internet over that cable, as a router
# would, and the laptop asks it for an address.
set -e
D=/run/f1emu
case "$1" in
  up)
    lsmod | grep -q '^veth' || insmod $D/veth.ko
    ip netns add laptop
    # end1 is the name of the device's second Ethernet port.
    ip link add end1 type veth peer name eth0 netns laptop
    ip netns exec laptop ip link set lo up
    ip netns exec laptop ip link set eth0 up
    # The Router profile of the OS has its own plan for this port, a place in
    # its LAN bridge; that is used where there is one. Elsewhere the Flipper
    # shares its connection over the port.
    own=
    for uuid in $(nmcli -t -f UUID,TYPE connection show | sed -n 's/:802-3-ethernet$//p'); do
      [ "$(nmcli -g connection.interface-name connection show "$uuid")" = end1 ] && own=$uuid && break
    done
    if [ -n "$own" ]; then
      # NetworkManager leaves virtual cables alone unless told otherwise. Only
      # here: with no profile waiting for the port it makes one up on the spot
      # and tries that first.
      nmcli device set end1 managed yes
    else
      nmcli connection add save no type ethernet ifname end1 con-name f1emu-laptop ipv4.method shared ipv6.method disabled >/dev/null
      own=f1emu-laptop
    fi
    nmcli connection up "$own" >/dev/null
    cat > $D/udhcpc.sh <<'S'
#!/bin/sh
case "$1" in bound|renew)
  ip addr replace "$ip/${mask:-24}" dev "$interface"
  ip route replace default via "$router"
  mkdir -p /etc/netns/laptop && echo "nameserver $dns" > /etc/netns/laptop/resolv.conf;;
esac
S
    chmod +x $D/udhcpc.sh
    ip netns exec laptop busybox udhcpc -i eth0 -b -p $D/udhcpc.pid -s $D/udhcpc.sh >/dev/null 2>&1
    ;;
  down)
    [ -f $D/udhcpc.pid ] && kill "$(cat $D/udhcpc.pid)" 2>/dev/null || true
    nmcli connection delete f1emu-laptop >/dev/null 2>&1 || true
    ip link del end1 2>/dev/null || true
    # Whatever still runs on the laptop goes with it: the shell of the page's
    # terminal, a `sim laptop run`. The namespace's name goes first, by which
    # the terminal tells an unplugged laptop from a shell that was left.
    pids=$(ip netns pids laptop 2>/dev/null) || true
    ip netns del laptop 2>/dev/null || true
    [ -z "$pids" ] || kill -HUP $pids 2>/dev/null || true
    rm -rf /etc/netns/laptop
    ;;
esac
