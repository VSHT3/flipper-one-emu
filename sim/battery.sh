#!/bin/sh
# f1emu: lets the pretend battery empty and fill as a real one would. The fake
# battery only ever reports the numbers it was given, so this adds up the power
# flowing in or out and moves the level to match. It also turns the Flipper off
# when the battery is empty.
# Run as `battery.sh SPEED`: SPEED times faster than a real battery, 0 for a
# level that stays where it is put.
D=/run/f1emu
P=/sys/module/test_power/parameters
SPEED=${1:-1}
STEP=5
# One percent of the pack, in microwatt-seconds. The pack holds 24 Wh
# (docs.flipper.net/one/general/tech-specs).
ONE=864000000
echo $$ > $D/battery.pid
acc=0
while sleep $STEP; do
  level=$(cat $P/battery_capacity)
  was=$level
  # A full battery stops taking current; once it is no longer full, the
  # source in USB-C1 charges it again with what that source can give. Told by
  # the current: the fake battery's status does not read back.
  now=$(cat $P/battery_current)
  can=$(cat $D/cable_current)
  if [ "$now" -gt 0 ] && [ "$level" -ge 100 ]; then
    echo full > $P/battery_status
    echo 0 > $P/battery_current
  elif [ "$now" -eq 0 ] && [ "$can" -gt 0 ] && [ "$level" -lt 100 ]; then
    echo charging > $P/battery_status
    echo "$can" > $P/battery_current
  fi
  # Milliamps times millivolts is microwatts.
  acc=$(( acc + $(cat $P/battery_current) / 1000 * ($(cat $P/battery_voltage) / 1000) * STEP * SPEED ))
  while [ $acc -ge $ONE ] && [ "$level" -lt 100 ]; do level=$((level + 1)); acc=$((acc - ONE)); done
  while [ $acc -le -$ONE ] && [ "$level" -gt 0 ]; do level=$((level - 1)); acc=$((acc + ONE)); done
  # At either end there is nothing left to add up.
  if [ "$level" -ge 100 ] || [ "$level" -le 0 ]; then acc=0; fi
  [ "$level" = "$was" ] || echo "$level" > $P/battery_capacity
  # An empty pack with nothing charging it: the device goes off. The OS does not
  # do that itself (its UPower is told to ignore an empty battery and flipctl
  # has no warning); on the device the pack's protection cuts the power. Here
  # the OS is shut down properly, as `f1emu stop` does it, so its disk is left
  # whole. Told by the current, like everything here. The line on the console
  # is how f1emu knows why the guest went away; keep its wording.
  if [ "$level" -le 0 ] && [ "$(cat $P/battery_current)" -lt 0 ]; then
    echo "f1emu: battery empty, powering off" | tee /dev/hvc0 | logger -t f1emu
    systemctl poweroff
    exit
  fi
done
