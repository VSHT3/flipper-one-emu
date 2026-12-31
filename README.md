# f1emu

Runs Flipper One OS on a Linux PC in QEMU. No root.

![The remote view: the device with a charger and two network cables plugged in, and the column of controls](docs/remote-view.jpg)

It downloads an official Flipper OS image, reads the kernel out of it, boots
it and opens the device's remote view in a browser. The OS, menus, App
Manager and apps come from the image unmodified; only the hardware is
emulated.

Unofficial, not affiliated with Flipper Devices. This repository contains no
Flipper software; images are downloaded from `dl-linux-images.flipp.dev`.

## Requirements

`qemu-system-aarch64`, AArch64 UEFI firmware (EDK2), `qemu-img`, `zstd`,
`btrfs-progs`, `ssh`, Python 3.11+. About 10 GB of free disk. Optional:
`pactl` (PipeWire or PulseAudio) for sound, `sshfs` for the shared folder.

| Distro | Install |
|---|---|
| Arch | `pacman -S qemu-system-aarch64 qemu-img zstd btrfs-progs openssh` |
| Debian/Ubuntu | `apt install qemu-system-arm qemu-efi-aarch64 qemu-utils zstd btrfs-progs openssh-client` |
| Fedora | `dnf install qemu-system-aarch64 edk2-aarch64 qemu-img zstd btrfs-progs openssh-clients` |

The Arch line is what this was developed on; CI boots the newest build on
Ubuntu 24.04. Fedora is untested. `f1emu doctor` reports what is missing.

## Use

```
f1emu start                  # first run downloads the newest build (2 GB)
f1emu suspend                # stop, keeping where it was: the next start takes seconds
f1emu stop                   # shut the OS down
f1emu status
```

On a PC with an x86 processor the Flipper's ARM processor is emulated in
software, so the OS takes 20 to 90 seconds to boot. `f1emu suspend` (or
**Suspend** in the page) saves disk and memory instead of shutting down, and
the next `f1emu start` reads them back: about two seconds here, with
everything as it was, simulators and Wi-Fi connection included. A start that
asks for another machine (`-m`, `-c`, `--profile`, a new QEMU) boots afresh
instead. Not for `--ephemeral` instances, which keep nothing.

The remote view is at `http://127.0.0.1:8899/`. Click the buttons on the
picture or use the keyboard: arrows, Enter, Backspace, Tab, `z x c v b`, `a`.
The column on its right holds what the emulator adds: the simulated
hardware, the video output, screenshots, snapshots, factory reset and shut
down.

The page runs commands in the guest for whoever can open it. `--password
TEXT` makes it ask for a password first; `--password` alone makes one up and
prints it once. A view shared with `--listen 0.0.0.0` always has one. The
address `f1emu start` prints (`http://…/?key=<password>`) logs a browser in
with one click, and so does `f1emu open`, without the password. `password =
"..."` in `config.toml` sets it for every start. Only a check value is kept
in the instance, never the password; `f1emu restart` keeps it. The
connection is plain HTTP, so the password is readable on the network it
crosses. Tested with curl and headless Brave on one PC, not from a second
machine.

![The device's menu, as saved by `f1emu screenshot`](docs/panel-menu.png)

Build 2538's main menu no longer has it, but on older builds the
**Testing: flipctl2** entry swaps the device's interface, and with
it the page, for Flipper's test version, which has none of the above. To get
back: `f1emu ssh --root -- 'systemctl stop fake-flipctl-node-server; systemctl start flipctl'`.

| Command | What it does |
|---|---|
| `start` | Boot. Options: `--build`, `--variant`, `--profile`, `--kernel`, `--boot-menu`, `-m`, `-c`, `-p`, `--ssh-port`, `--listen`, `--password [TEXT]`, `--forward`, `--no-network`, `--no-audio`, `--mic`, `--audio-sink NAME`, `--audio-source NAME`, `--sim`, `--video`, `--sd SIZE\|none`, `--nvme SIZE\|none`, `--disk-size`, `--ephemeral`, `--open browser\|app\|none`, `--display gtk`, `--append`, `--qemu-arg`, `-n NAME` |
| `stop [--force] [--all]`, `suspend` | Clean shutdown, or kill; `suspend` (`stop --suspend`) keeps the running state for the next start |
| `restart [--reset]` | Stop and start again with the options of the last start; `--reset` erases the disk in between |
| `ssh [--root] [-- CMD]` | Shell in the guest (`user` has passwordless sudo) |
| `push` / `pull` | Copy files in and out (`push` defaults to `~/Files/`) |
| `mount DIR [GUEST_DIR]` / `umount` | Show the device's `~/Files` (or another folder) as a folder on the PC |
| `audio on\|off [--mic]` | Connect the guest's sound, and optionally the PC microphone, while it runs |
| `apps list\|install\|run\|remove` | The device's App Manager from the terminal; `list` also shows which installed apps have an update |
| `apps add FILE` | Copy your own `.fap.AppImage` or `.fap.py` into the device's app list; a script's runtime is installed with it if missing |
| `sim on [wifi battery modem laptop video]` | Load pretend hardware (see below); `sim status` shows it |
| `sim battery [LEVEL] [--speed N]`, `sim usb none\|charger\|device\|laptop` | Set the battery, how fast it empties and fills, and what is plugged into USB-C1 |
| `sim modem --signal N --operator NAME --tech lte\|5gnr --radio on\|off --card physical\|esim` | Set what the 5G modem reports, its radio switch and which SIM it is on |
| `sim wifi`, `sim wifi join NAME [PASSWORD]`, `sim wifi leave` | The networks the Flipper hears; join or leave one as its own Wi-Fi page would |
| `sim gpio [LINE 0\|1]` | List the GPIO port's lines, or put a level on one from outside |
| `sim jack none\|headphones\|headset`, `sim jack press a\|b\|c\|d` | Plug the 3.5 mm jack; press a key of the headset |
| `sim usba none\|stick\|serial\|keyboard [TEXT]` | Plug a pretend flash drive, serial adapter or keyboard into USB-A |
| `sim laptop on\|off\|run CMD` | A pretend laptop on ETH1 that gets its internet from the Flipper |
| `sim pcap FILE [--seconds N]` | Capture the simulated Wi-Fi air, WPA2 handshakes included |
| `press KEY...` | Press device buttons; `--hold SECONDS` for a long press, `--down` / `--up` to keep a key held |
| `touch swipe\|tap\|move\|lift\|status` | Stroke the touchpad (needs a simulator on) |
| `screenshot FILE [--scale N] [--grey] [--vt] [--video]` | Save the panel (or the boot console, or the video output) as PNG |
| `log [-f] [--journal]` | Boot console or systemd journal |
| `snapshot save\|load\|delete\|list` | Snapshots. Of a stopped instance, its disk. Of a running one, disk and memory: `load` goes back to that moment without a boot |
| `reset` | Factory reset one instance |
| `upgrade [BUILD]` | Move an instance to another build, keeping `~/Files` and `~/Apps` |
| `screen`, `wait screen [NAME]`, `wait app NAME` | What the device shows, as text; wait for it (see below) |
| `test [--snapshot TAG] [--app FILE] [--run APP] [--keys KEY...]` | One throwaway run that keeps the screen and the log |
| `mcp` | Offer the commands to an AI agent |
| `completion bash\|zsh\|fish` | Print a shell completion script |
| `builds [--remote]`, `fetch`, `profiles`, `rm-build` | Manage downloaded OS builds |
| `desktop install\|remove` | Application-menu launcher |
| `doctor`, `purge` | Check requirements; delete everything |

Several instances can run side by side: `f1emu start -n second --build 2490`.

Profiles are Basic (the default), Desktop-Computer, Router and TV-Media-Box.
Builds from before the rename of December 2026 call the first two Minimal and
Desktop and also have No-Graphics. Either name works on every build.

## Scripts and AI agents

Every command takes `--json`: the result goes to stdout as JSON, everything
meant for people to stderr, and a failure is `{"ok": false, "error": ...}`
with exit code 1.

- `f1emu screen` reads flipctl's own log and reports the name of the screen
  (`idle`, `menu`, `apps`), the last menu entry opened, the app in front and
  the status line. flipctl does not log the words it draws, so for those a
  script still needs `screenshot`. To learn where it stands, `f1emu` sends
  flipctl the release of a key that was not pressed. On a real device only
  the log is read, and a screen left with `back` is reported until the next
  key.
- `f1emu wait screen` returns when the panel's picture changes, `wait screen
  menu` when that screen is shown, `wait app NAME` when the app is in front.
  Menus slide in over about a second; the picture changes at the first frame
  of that.
- `f1emu test` boots a fresh instance of its own, copies in `--app` files,
  starts `--run`, presses `--keys`, writes `screen.png`, `screen.json` and
  `flipctl.log` to `--out`, and deletes the instance. `--snapshot TAG` starts
  from the disk of a snapshot of the instance named with `-n`. It boots from
  that disk; the snapshot's memory is not used.
- `f1emu mcp` is a Model Context Protocol server on stdin and stdout with the
  tools `status`, `start`, `stop`, `press`, `screen`, `screenshot`, `wait`,
  `apps`, `sim`, `shell` and `test`. For Claude Code:
  `claude mcp add f1emu -- f1emu mcp`. Exercised by hand with JSON-RPC lines,
  not yet with an agent.
- `ssh`, `press`, `screenshot`, `apps`, `screen` and `wait` take `--device
  ADDRESS` and then talk to a real Flipper One instead: its remote view is
  the same web server. Checked only against the emulated device's own port,
  never against real hardware; `ssh`, `screen` and `wait` need your SSH key
  on the device.

Defaults can be set in `~/.config/flipper-one-emu/config.toml`:

```toml
build = "2494"      # pin a known-good build instead of the newest
memory = 4096
cpus = 8
port = 8899
open = "app"        # browser | app | none
audio = true        # play the guest's sound on this PC
mic = false         # give the guest this PC's microphone
password = "..."    # ask for this before showing the remote view
```

Data lives in `~/.local/share/flipper-one-emu`.

The defaults are the base Flipper One: 4 GB of RAM and the eight cores of
its RK3576. The device is also sold with 8 GB and with 16 GB (and 128 GB of
storage instead of 64 GB): `-m 8192` or `-m 16384`, and `--disk-size 128G`
when creating the instance.

## Simulated hardware

`f1emu start --sim all`, or **Simulated hardware: turn on** in the remote
view. The simulators are a few kernel modules for the image's kernel. This
project's CI builds them for the newest official build and `f1emu` downloads
that set (under 1 MB). For a kernel or a source revision nobody has built
yet it compiles them itself inside a throwaway instance, which takes a few
minutes, once.

- **Buttons and touchpad:** with any simulator on, the guest has the
  device's `Flipper One Buttons` and `Flipper One Touchpad` as kernel input
  devices (uinput, `sim/input`), with the names, keys and axes of Flipper's
  driver. flipctl grabs and reads them as on the device, and `f1emu press`
  goes through them (`--json` says `"via": "input device"`); without them
  it uses the device's web page as before. `f1emu touch swipe down 300`,
  `touch swipe X1 Y1 X2 Y2`, `touch tap` and `touch move X Y` / `lift`
  stroke the pad (1024 by 800), and dragging across the pad on the photo
  does the same. flipctl itself uses the pad only on its keyboard screen;
  lists do not scroll with it. Hosted apps open the pad themselves (the USB
  keyboard app moved the laptop's pointer with it). Tried on build 2511
  only. No haptic motor, and the finger's pressure value is a guess.
- **Wi-Fi:** a virtual Wi-Fi card (`mac80211_hwsim`) and five access points
  around it: `Flipper Lab` (2.4 GHz, WPA2, password `flipperone`, strong),
  `Flipper Lab 6E` (6 GHz, WPA3, same password), `Coffee Shop Free WiFi`
  (open, medium), `HomeNet` (WPA2, weak) and `HomeNet 5G` (5 GHz). The
  networks have no internet behind them. Joining the 2.4, 5 and 6 GHz ones
  with `sim wifi join` was tried on build 2511; from the device's own menu
  only 2.4 GHz was. Monitor mode on the card was not got working. Scanning and
  connecting work as on a real card, from the device's own menu too. A
  pretend phone rejoins `Flipper Lab` every 40 seconds, so a capture always
  has a handshake in it. `f1emu sim wifi` lists the networks the Flipper
  hears with signal, security and password; `sim wifi join 'Flipper Lab'
  flipperone` joins one through NetworkManager the way the device's own
  Wi-Fi page does (a wrong password is reported and leaves no profile
  behind), and `sim wifi leave` disconnects. The page shows each network's
  strength and has a Join or Leave button for it.
- **Battery and USB-C1:** a fake battery (`test_power`). It empties and fills
  with the power flow, as the 24 Wh pack would; `--speed 60` makes that sixty
  times faster, `--speed 0` keeps the level where it is set. The level, a
  charger, or a device drawing power from the Flipper can be set; the OS
  shows the matching power flow. An empty battery with nothing charging it
  turns the Flipper off: the OS itself ignores an empty battery (on the
  device the pack's protection cuts the power), so the simulator shuts the
  OS down cleanly. `f1emu status` then shows the instance stopped and says
  why; the next start has a fresh battery at 50%. Still wrong, because
  `test_power` cannot be told otherwise: the time left (always one hour),
  the capacity in Ah (0), no cycle count, and no power flow number on the
  idle screen. `sim usba stick`, `serial` or `keyboard` plugs a pretend
  device into USB-A (a second loopback port): a 64 MB FAT32 flash drive
  `/dev/sda1` that the OS does not mount by itself, a serial adapter
  `/dev/ttyACM0` whose output comes back as input, or a keyboard that
  `sim usba keyboard TEXT` types on. Seen on build 2511 that each appears
  in the guest and goes with `sim usba none`; what flipctl and the apps do
  with them was not looked at. `sim usb laptop` plugs in a computer over
  the kernel's loopback USB port (`dummy_hcd`): the OS puts its real USB
  gadget on it, network link (`flipusb0`), serial console and MTP, and gives
  the laptop its address, as it does on the real device. Sharing the
  internet over that link is added by the simulator; the OS itself only
  provides the link. The port is also what the USB apps need (USB Keyboard,
  Audio Bridge, Device Bridge): while one holds it the laptop sees that
  gadget instead and has no network. The laptop's end is a port of the same
  kernel, so while it is plugged in the Flipper lists its own gadget as a
  device (`lsusb`, USB Analyzer) and has the laptop's end of the serial
  console as `/dev/ttyACM0`.
- **5G modem:** a pretend ModemManager (`sim/modemmanager`) takes the real
  one's place on the bus and answers the Flipper's 5G Modem pages with
  made-up readings, per-antenna ones included. NetworkManager makes the data
  connection as on the device: it enables the modem, connects it with a gsm
  profile (the OS's own `cellular` where it connects by itself, as in build
  2538; on older builds `cellular-test-network`, added in memory for the test
  SIM, and `cellular-vodafone-uk` works too with `nmcli connection up`) and
  puts the address, a last-choice default route and the DNS on `wwan0`.
  `sim/cell.sh` is only the operator at the far end; data really flows, by
  way of the Flipper's Ethernet. The radio switch and the SIM selector work,
  on the device's page, in the emulator's column and as `sim modem --radio
  off` and `--card esim`: a kernel module of this project
  (`sim/f1emu_sim.c`) is the M.2 slot's rfkill and the selector's GPIO, and
  the modem restarts when the card changes. Radio off, Airplane Mode or
  `nmcli connection down` take the address away; it is back in 3 to 13 s.
  IPv4 only. Builds from before December 2026 read the modem by running
  `mmcli`, `qmicli` and `nmcli` instead; those get stand-ins for the three
  and a fixed address, show `lte` on the RSRP line instead of a number, and
  have neither switch. That path was not booted again after these changes.
- **Bluetooth:** `f1emu sim on bluetooth` (part of `--sim all`) gives the OS
  an adapter, `hci0`, with its rfkill switch: the kernel's virtual
  controller (`hci_vhci`) with a small controller of this project behind it
  (`sim/btcontroller`, Bluetooth 4.2, BR/EDR and Low Energy). BlueZ powers
  it on. Three pretend devices are in range: `bluetoothctl scan on` finds
  *Simulated Keyboard* and *Simulated Heart Rate* (Low Energy) and
  *Simulated Headphones* (BR/EDR). System Info shows the adapter and its
  address, and the USB BT Keyboard Touchpad app advertises over it.
  `f1emu sim status` says whether it is powered, scanning or advertising.
  Nothing can be connected or paired, in either direction: an attempt fails
  or times out. The remote-view page does not show Bluetooth. Tried on
  builds 2511 and 2538.
- **Network LEDs and GPIO port:** with any simulator on, the guest has the
  device's four RGB LEDs (`/sys/class/leds/flipper-one:rgb:eth0`, `eth1`,
  `wifi`, `link`) from the kernel's own LED driver, with a pretend MCU
  behind it (`sim/f1emu_sim.c`). flipctl drives them as on the device. The
  GPIO port's twelve CPU pins are `/dev/ext_gpio`, made by the OS's own
  `ext-gpio.sh`, with the names `GPIO_A2` … `GPIO_B5`: `gpioget`, `gpioset`
  and `gpiomon` work as `user`. `f1emu sim gpio` lists the lines with what
  the guest drives, and `sim gpio GPIO_A3 1` puts a level on a pin from
  outside. Not there: the port's I2C, UART, SPI and PWM, the two MCU pins,
  pull-ups. Tested on builds 2511 and 2538. From build 2538 on flipctl keeps
  the LED brightness in the device's metadata partition; the emulator's is in
  memory, so the setting lasts until the emulator stops.
- **microSD card and M.2 SSD:** `f1emu start --sd 8G` puts an empty microSD
  card in the slot (`/dev/mmcblk0`), `--nvme 64G` an NVMe SSD in the M.2
  slot (`/dev/nvme0n1`; its link is one lane at 2.5 GT/s). Each is a file of the
  instance and stays in for later starts, with what was written to it,
  until `--sd none` or `--nvme none`; `f1emu status` shows them. They need
  two modules of the simulator set (the driver of QEMU's PCI bus and this
  project's `sim/f1emu_sdhci.c`), loaded after boot; without the options
  nothing is loaded. Tried on build 2511 with QEMU 11.1 only: both were
  partitioned, formatted, mounted, written and read back, and they survive
  `stop`, `restart` and `suspend`. System Info lists the card, Disk Info
  shows its space once mounted, Disk Benchmark lists both. The card is slow
  (7 to 9 MB/s) and takes no discards. Nothing in the OS mounts a card by
  itself, and its Files screen says "Not implemented".
- **Laptop on ETH1:** a second machine on a virtual cable. The Flipper shares
  its connection with it, and `sim laptop run` runs commands on it. **Open a
  terminal** in the page docks a shell on a plugged-in laptop (ETH1 or
  USB-C1) under the device: bash in the laptop's network namespace, as
  root, with the Flipper's files. It is a small terminal written for this
  page (colours, UTF-8, 2000 lines of scrollback; `vi`, `less`, `htop`,
  `nmtui` and `nano` draw in it), resized with the window; Ctrl+Shift+C
  copies, Ctrl+Shift+V pastes. Unplugging the laptop or stopping the
  Flipper ends the shell and says so. Tried on build 2511 in headless Brave
  only: no real keyboard, mouse selection, input method or other browser.
- **Sound and the 3.5 mm jack:** the guest's sound server gets the names
  the device's codec (NAU8822) has, which flipctl and the apps ask for by
  name. Newer builds (seen on 2538) have a Speaker, or Headphones while the
  jack is in use, and separate built-in and headset microphones; older ones
  have one output and one two-channel source, the built-in microphone left,
  a headset's right. `--audio-sink NAME` and `--audio-source NAME` choose
  which sink and source of the PC they are tunnelled to. `sim jack
  headphones` or `headset` plugs the jack, as switches of the driver's
  `Flipper One Headset` input device (with any simulator on; `Flipper One
  NAU8822 flipper-one-headset-jack` where the kernel has the newer jack
  driver, a name taken from its source), and `sim jack press a` presses a
  headset key. There is still no ALSA card and no codec for the NAU8822
  Bring-up app. Checked on builds 2511 and 2538 with a test tone from an
  app, recorded on the PC in each jack state; not through real speakers or
  a real microphone, and the headset's keys were not read back.
- **Boot menu and profile switch:** `f1emu start --boot-menu` runs
  Flipper's own boot menu (downloaded with the build, 9 MB) in QEMU, drawn
  in the terminal; arrows and Enter choose a profile, and after its
  countdown it boots the marked one, which is the instance's profile from
  then on. In a running instance the device's Settings, OS Profiles menu
  can start another profile: the OS's `boot-profile` needs the board's
  device tree, so a stand-in hands the request to `f1emu`, which starts the
  instance again with that profile. Checked on build 2511: the menu booted
  its default (Desktop) untouched, and `boot-profile @Router` in the guest
  brought the instance back as Router with its simulators. On build 2538 the
  menu started Basic by itself and Desktop Computer by hand, and the
  device's OS Profiles screen switched from Basic to Desktop Computer. Not
  checked: U-Boot, the installer and the recovery image.
- **Video output:** every instance has a screen, a keyboard and a pointer on
  its video port. `f1emu start --video`, `sim on video` or **Turn on** in the
  remote view loads the drivers for them. The picture is shown in the remote
  view; click it to use it with mouse and keyboard. The Desktop profile's KDE
  session appears there about a minute after the screen is turned on;
  `f1emu` makes KWin and Qt Quick paint in software, because the image's
  OpenGL without a graphics processor is too slow to use. TV-Media-Box
  shows Kodi after about 40 seconds, which needs OpenGL and so redraws only
  every ten seconds or so. Basic (Minimal) and Router show the text console with a
  login prompt (user, password user); kernel messages go to the twelfth
  console, Alt+F12. No-Graphics has the output switched off, as on the
  device. These settings are written to the instance's disk (`/etc`), the
  one place the simulators leave something behind. On the Router profile
  `--sim wifi` brings up the Flipper's own access point
  (`FlipperOne_5GHz_…`) on the simulated card, and the pretend phone joins
  it and has its internet through the Flipper. Tried on build 2511 with
  keys and mouse sent to the page's input address, not clicked in a
  browser: a command typed into Konsole and into the console, menu keys in
  Kodi.

In the remote view the cables are shown at the device's real ports. ETH1
plugs in with a click, USB-C1 asks what to plug in. The lights follow the
simulated state:

- ETH0, ETH1, WI-FI and LINK show what flipctl wrote to the device's LEDs:
  colour, on or off, breathing while a port has a link but no address, and
  the Link brightness of Settings → LED Brightness. On builds whose
  simulators have no LEDs the page works them out from the ports instead.
- The power meter follows Flipper's own
  [power meter emulator](https://dev.repetren.com/power_meter_demo/), the
  reference for the firmware
  ([issue 254](https://github.com/flipperdevices/flipperone-mcu-firmware/issues/254)):
  bars for watts from the battery (one more every 2 W up to 8 W, colours
  beyond), chevrons for watts coming in (above 0, 7.5, 15 and 27 W). The
  firmware is unfinished and the published hardware docs draw it differently,
  so the real device may end up otherwise.

Tested in the page on build 2494, Minimal profile: every control of the
column, live snapshots, factory reset, shut down, and mouse and keyboard
reaching the guest's input devices. Not tested: more than one browser. On
build 2511 the
simulators were checked on the device's own screens (Network menu, the 5G
Modem pages with radio switch, SIM switch and antennas, status bar, USB
Analyzer, USB Keyboard) and with `sim status`. In the page on 2511, in
headless Brave: the Wi-Fi Join and Leave buttons, the modem's Radio switch
and SIM card choice, and the lamps. Suspend was used from the command line;
the page's Suspend button sends the same command and was not clicked. On
build 2495 (December 2026, after a local build of the modules for its
kernel): `--sim all` with a microSD card, the buttons through the input
device, the jack, a flash drive in USB-A, both laptops and joining the
6 GHz network all ran and showed in `sim status`; its screens were not
looked at. Build 2494 was not started with any of this.

LoRa and the other radios are not simulated: nothing in the OS shows them.
The Wi-Fi Scanner and Radio Detector apps find no Wi-Fi here: they look for
the device's own Wi-Fi chip at its USB port, not for any Wi-Fi card.

## How it works

- The image's root partition is a btrfs filesystem with one subvolume per
  profile. `btrfs restore` reads the boot entries, kernel and initramfs from
  it in user space, so nothing is mounted and no root is needed.
- QEMU boots `virt` with UEFI and `acpi=off`. The Flipper kernel is
  device-tree only and panics in `time_init` when ACPI tables are present.
- The image is never modified. Each instance is a qcow2 overlay on top of it.
- Guest changes are passed as systemd credentials on the kernel command line:
  an SSH key, a udev rule that gives QEMU's network card the device's name
  for it (`end0`), and a drop-in for `flipctl.service` that selects software
  rendering (and, for builds up to 2495, drops the missing `seat1`). Without
  the drop-in the menus work but apps do not start.
- The address you open is a small local proxy in front of the device's web
  page. It passes everything through and adds one script that redraws the
  256x144 panel at a whole multiple, so text stays even at any window size.
  It refuses requests that come from other websites, and without a password
  answers only to an address or `localhost`, not to a name from `/etc/hosts`.
  The device's own port is on a random loopback address, new at every start.

## Limits

- On x86 the ARM CPU is emulated in software. KVM on an ARM64 host is wired
  up but untested.
- Sound works by tunnelling the guest's PipeWire to the PC's sound server,
  not through an emulated sound card. The microphone is off unless asked for;
  with `--mic` the guest gets a source it can record from, which was checked
  with a silent one only.
- Without `sim`, there is no Wi-Fi, modem or battery. The USB host ports are
  never there: the kernel has no driver for any USB controller QEMU can
  emulate. USB-C1 exists only as the loopback port of `sim usb laptop`.
  Ethernet works through NAT.
- Suspend keeps a copy of the guest's memory in the instance's disk file,
  which grows by about a gigabyte the first time and keeps that size. Saving
  a state right after a live `snapshot load` took 17 s here instead of one;
  why was not found.
- The Router profile boots and answers, and with `sim laptop on` the laptop
  sits behind its LAN bridge and is online through it. Its access points
  fail at boot without a Wi-Fi card; with the simulated one they were not
  tried.
- The vendor 6.1 kernel has no virtio drivers, so the mainline kernel is used.
- Flipper publishes development builds several times a day and the image
  layout can change. Pin `build` in the config if a new one breaks.

## License and credits

GPL-3.0-or-later, see [LICENSE](LICENSE).

`sim/meter.json` holds the shapes of the power meter from the light guide
artwork in [flipperone-mechanics](https://github.com/flipperdevices/flipperone-mechanics)
(CERN-OHL-P-2.0, Flipper Devices Inc.). Port positions and the power meter's
behaviour follow [docs.flipper.net/one](https://docs.flipper.net/one). The
cable pictures in `sim/cables` are rendered by `tools/render_cables.py` from
models written for this project.
