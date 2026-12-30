#!/bin/sh
# f1emu: a virtual Wi-Fi card for the Flipper (wlan0) and pretend access points
# around it. The access points live in their own network namespace, as separate
# machines would, so the Flipper's own network setup never sees their side.
set -e
D=/run/f1emu
modprobe mac80211
# Out of the box the radio rules are the world's: nothing may be sent on 6 GHz and
# no access point may run on 5 GHz. A country opens both; Germany is the one the
# Wi-Fi project's own tests of 6 GHz on this simulator use. Without it (no `iw reg`,
# an old rules database) the networks on those bands are left out below.
iw reg set DE 2>/dev/null || true
for i in 1 2 3 4 5 6 7 8 9 10; do
  iw reg get 2>/dev/null | grep -q '^country DE' && break
  sleep 0.2
done
insmod $D/mac80211_hwsim.ko radios=7
ip netns add f1sim
mountpoint -q /sys/kernel/debug || mount -t debugfs none /sys/kernel/debug
# What a Wi-Fi 6 access point says of itself in its beacons: HE capabilities (20 MHz,
# one stream), HE operation with the 6 GHz channel $1 (an indoor access point) and
# the 6 GHz capabilities. The image's wpa_supplicant is built without Wi-Fi 6, and a
# station ignores a 6 GHz network that lacks these, so they are added by hand.
he() {
  printf 'ff1623%034dfafffaffff0c2400000201fcff%02x00%02x0006ff033b0000' 0 "$1" "$1"
}
ap() {  # ap RADIO SSID FREQ SIGNAL [PASSWORD [wpa3]]; SIGNAL is how strong it arrives, in dBm (-80 at the weakest)
  phy=$(basename "$(readlink /sys/class/net/wlan$1/phy80211)")
  # First of all out of the Flipper's sight, whether the network then comes up or not.
  iw phy "$phy" set netns name f1sim
  if [ "$3" -gt 3000 ]; then
    # The rules must let an access point send there (not `disabled`, not `no IR`).
    ip netns exec f1sim iw phy "$phy" info | grep -E "\* $3(\.0)? MHz" | grep -qvE 'disabled|no IR' || return 0
  fi
  {
    # Without a look around first (seconds, now that there are three bands to look
    # at): the network is there at once, in the Flipper's first scan.
    printf 'ap_scan=2\n'
    if [ "$3" -gt 5950 ]; then
      e=$(he $((($3 - 5950) / 5)))
      # 6 GHz knows only WPA3, with the password turned into a key either way.
      printf 'sae_pwe=2\nap_vendor_elements=%s\nap_assocresp_elements=%s\n' "$e" "$e"
    fi
    printf 'network={\n ssid="%s"\n mode=2\n frequency=%s\n' "$2" "$3"
    if [ "$6" = wpa3 ]; then printf ' key_mgmt=SAE\n proto=RSN\n pairwise=CCMP\n ieee80211w=2\n psk="%s"\n' "$5"
    elif [ -n "$5" ]; then printf ' key_mgmt=WPA-PSK\n proto=RSN\n pairwise=CCMP\n psk="%s"\n' "$5"
    else printf ' key_mgmt=NONE\n'; fi
    printf '}\n'
  } > $D/ap$1.conf
  if [ "$3" -gt 3000 ]; then
    # An older wpa_supplicant may not know these settings or refuse the band: then
    # this network is not there, and the state does not list it.
    up=
    if ip netns exec f1sim wpa_supplicant -B -i wlan$1 -c $D/ap$1.conf -P $D/ap$1.pid >/dev/null 2>&1; then
      for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        if ip netns exec f1sim iw dev wlan$1 info | grep -q 'type AP'; then up=1; break; fi
        sleep 0.2
      done
    fi
    if [ -z "$up" ]; then
      [ ! -e $D/ap$1.pid ] || kill "$(cat $D/ap$1.pid)" 2>/dev/null || true
      rm -f $D/ap$1.conf
      return 0
    fi
  else
    ip netns exec f1sim wpa_supplicant -B -i wlan$1 -c $D/ap$1.conf -P $D/ap$1.pid >/dev/null
  fi
  # The simulator hands every frame over at the sender's `rx_rssi` (-100 to -1)
  # plus its transmit power, which the country's rules set per band: held at
  # 20 dBm here. The file takes no minus sign, so the number goes in the way a
  # negative one is stored.
  ip netns exec f1sim iw dev wlan$1 set txpower fixed 2000 2>/dev/null || true
  printf '%u' $(($4 - 20)) > /sys/kernel/debug/ieee80211/$phy/hwsim/rx_rssi 2>/dev/null || true
  ip netns exec f1sim ip addr add 10.77.$1.1/24 dev wlan$1
  ip netns exec f1sim dnsmasq --interface=wlan$1 --bind-interfaces --except-interface=lo --no-resolv --port=0 \
    --dhcp-range=10.77.$1.10,10.77.$1.99,1h --dhcp-option=3 --dhcp-option=6 --pid-file=$D/dnsmasq$1.pid
}
ap 1 "Flipper Lab" 2412 -45 "flipperone"
ap 2 "Coffee Shop Free WiFi" 2437 -65
ap 3 "HomeNet" 2462 -78 "correct horse battery"
# The same two places on the bands the Flipper's card also has: the home router's
# 5 GHz side, and a Wi-Fi 6E access point in the lab (radio 4 is the phone below).
ap 5 "HomeNet 5G" 5180 -80 "correct horse battery"
ap 6 "Flipper Lab 6E" 5975 -55 "flipperone" wpa3

# The Router profile makes the Flipper's own card an access point (router-ap-5g.service,
# on 2.4 GHz should that fail). The service gave up at boot, for want of a card, and its
# network's name is too long here: the OS ends it with the board's serial number, 16
# characters on the device, and without one takes the 32 of the machine ID, which makes
# a name NetworkManager refuses (32 bytes at most). The profiles are handed to it again
# with the name cut to that, in /run, and the service is started anew.
own=
if systemctl cat router-ap-5g.service >/dev/null 2>&1; then
  mkdir -p /run/NetworkManager/system-connections
  for f in /etc/NetworkManager/system-connections/wifi-router*.nmconnection; do
    grep -qE '^ssid=.{33}' "$f" 2>/dev/null || continue
    sed -E 's/^(ssid=.{32}).*/\1/' "$f" > "/run/NetworkManager/system-connections/${f##*/}"
    chmod 600 "/run/NetworkManager/system-connections/${f##*/}"
  done
  nmcli connection reload
  # The fallback's failure is the boot's, like this one's was: gone once 5 GHz is up.
  if systemctl restart router-ap-5g.service 2>/dev/null; then systemctl reset-failed router-ap-2g.service 2>/dev/null || true; fi
  # A moment more for the 2.4 GHz one, which starts by itself when 5 GHz has failed.
  for i in 1 2 3 4 5 6 7 8 9 10; do
    own=$(iw dev wlan0 info | sed -n 's/^[[:space:]]*ssid //p')
    [ -z "$own" ] || break
    sleep 1
  done
fi

# A pretend phone that joins "Flipper Lab" and rejoins every 40 seconds, so there
# is always traffic, and a fresh WPA2 handshake, in the air to look at.
phy=$(basename "$(readlink /sys/class/net/wlan4/phy80211)")
ip netns add f1phone
iw phy "$phy" set netns name f1phone
mkdir -p $D/phone
net="Flipper Lab" pass=flipperone
if [ -n "$own" ]; then
  # A router is there for its clients: the phone joins the Flipper's own network instead.
  psk=$(nmcli -s -g 802-11-wireless-security.psk connection show "$(nmcli -g GENERAL.CONNECTION device show wlan0)") || psk=
  [ -z "$psk" ] || { net=$own; pass=$psk; }
fi
printf 'ctrl_interface=%s/phone\nnetwork={\n ssid="%s"\n psk="%s"\n}\n' $D "$net" "$pass" > $D/phone.conf
ip netns exec f1phone wpa_supplicant -B -i wlan4 -c $D/phone.conf -P $D/phone.pid >/dev/null
ip netns exec f1phone ip addr add 10.77.1.200/24 dev wlan4
if [ "$net" != "Flipper Lab" ]; then
  # It asks the Flipper for an address, again every few seconds until it has joined and
  # got one, and has its internet through it.
  cat > $D/phone-dhcp.sh <<'S'
#!/bin/sh
case "$1" in bound|renew)
  ip addr replace "$ip/${mask:-24}" dev "$interface"
  ip route replace default via "$router"
  mkdir -p /etc/netns/f1phone && echo "nameserver $dns" > /etc/netns/f1phone/resolv.conf;;
esac
S
  chmod +x $D/phone-dhcp.sh
  ip netns exec f1phone busybox udhcpc -i wlan4 -b -t 2 -T 2 -A 2 -p $D/phone-dhcp.pid -s $D/phone-dhcp.sh >/dev/null 2>&1 || true
fi
setsid sh -c "while sleep 40; do ip netns exec f1phone wpa_cli -p $D/phone -i wlan4 reassociate; ip netns exec f1phone ping -c 3 -W 1 10.77.1.1; done" >/dev/null 2>&1 &
# Airplane Mode and the Wi-Fi switch of the device's menus turn off every radio the kernel
# has, and that includes the neighbours', whichever namespace they are in. Turned on again,
# their cards stay down: only the Flipper's has a NetworkManager to bring it back. So it is
# done here, each time a radio is switched on. Up is all they need; the access points and
# the phone then take up where they were. One that is still off refuses, which is fine.
setsid sh -c 'rfkill event | while read -r event; do
  case $event in *" op 2 soft 0 "*) ;; *) continue ;; esac
  printf "link set wlan%s up\n" 1 2 3 5 6 | ip -n f1sim -force -batch -
  ip -n f1phone link set wlan4 up
done' >/dev/null 2>&1 &
# The tap that sees every frame of the simulated air.
ip link set hwsim0 up
