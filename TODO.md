# TODO

What is left, most useful first within each section.

## Remote view (web UI)

- The video output with the Desktop profile: the picture and the input were
  tested with a test pattern only, never with the KDE session.
- Minimal profile: put a text console on the video output, so there is
  something to see and type into.
- Wi-Fi panel: join a network from the page, and show each network's strength.
- Run on a laptop: a real terminal instead of one command at a time.
- A password for the page when it is shared with `--listen 0.0.0.0`.
- The power meter follows Flipper's emulator of it. Check against the
  firmware once it drives the meter (flipperone-mcu-firmware issue 254; in
  December 2026 the firmware has the Wattmeter LED group and its brightness,
  not yet the rule that lights the segments).
- Portrait apps (a `rotate` line in the app's manifest, flipctl-slint #9):
  none is shipped yet. The panel's picture stays 256x144, so the page would
  show one sideways, as the device's own page does; turn the photo instead.
- The modem's radio switch and SIM card in the page's column; they are on
  the device's own page and in `sim modem` only.
- Device colour themes in the page. Open question: which colours, and of
  what, the page or the device in the photo.

## Reliability

- The CI hang is worked around, not understood: QEMU 8.2 gets the CPU model
  `cortex-a72` instead of `max`. Which feature of `max` stops this kernel was
  not isolated, and QEMU 9 and 10 were never tried; they get `cortex-a72`
  too, which boots about ten seconds slower than `max` does on QEMU 11.
- The `simulators` CI job (builds the modules inside the runner's emulated
  guest) ran once, on 4 December 2026, and passed: 17 minutes for the build
  on QEMU 8.2. It only loads the simulators and reads `sim status`; it does
  not look at the device's screens.
- Never run: `--display gtk`, `--open app`. Both open a window.
- The microphone: the guest records from the PC's source, but the only
  source at hand was a silent one. Nobody has heard it work.
- Never tried: Fedora, an ARM64 host with KVM, a browser other than the one
  used for testing.
- Router profile: its LAN bridge has no ports here. Give it a second network
  card as `end1`, so a laptop can sit behind the router.

## Simulated hardware

- Modem: NetworkManager lists the pretend modem as a disconnected device.
  The data link is `sim/cell.sh`'s doing, not a connection NetworkManager
  made, so the OS's own cellular profiles play no part. (Airplane Mode does
  work: NetworkManager blocks the M.2 switch and the modem goes off.)
- GPIO port: nothing of it is here. `gpio-sim` cannot be loaded into
  Flipper's kernel (it needs the interrupt simulator, built in or not at
  all), but a plain chip from `f1emu_sim` works, as the SIM selector shows.
  Give that module the header's lines, with a way to set and read them from
  the PC. Not looked at: what the OS's `ext-gpio` group and aggregator
  expect, and the port's I2C, UART and PWM.
- Real USB devices from the PC (a Wi-Fi stick, a serial adapter) over
  USB/IP. The guest's side is there (`vhci-hcd` loads, the image has the
  `usbip` tools since build 2511 at the latest); the PC's side needs root
  and the `usbip` package, so it was never tried.
- The onboard Wi-Fi for the Wi-Fi Scanner and Radio Detector apps: they
  take the MT7921 at USB port `2-1.1` and the rfkill `Onboard WiFi+BT`, in
  monitor mode. `mac80211_hwsim` is neither. The rfkill could come from
  `f1emu_sim`; the USB device would need a model of the chip.
- USB: only the Composite gadget and the USB Keyboard app were tried on the
  loopback port. Not tried: Audio Bridge, Device Bridge, MTP from the
  laptop's end, the serial console on `/dev/ttyACM0`.
- An empty battery only reads 0%. The real device would shut down.
- Sub-GHz, LoRa and the other radios: nothing in the OS shows them yet, so
  there is nothing to drive. Revisit when Flipper ships that software.
- The MCU: Flipper's `flipper-one-mcu-emulator` (m33mu) runs the real MCU
  firmware with models of the charger, fuel gauge, LEDs, buttons and its own
  screen. Tried in December 2026: it builds here with wolfSSL and libtpms
  turned off, boots the `dev` firmware from that repository's CI in two
  seconds, and its script (also called `f1emu`) reads the screen, the LED
  chains and the charger. Two ways to use it. Loosely: run it beside QEMU,
  set its battery and charger models from `sim battery` and `sim usb`, and
  draw its LED chains and its screen in the page; that needs no link, but
  the firmware lights the meter only once issue 254 is done, and its LEDs
  are dark while its host model is off. Fully: an I2C adapter in the guest
  (a module of this project, like `f1emu_sim`) that carries the kernel's
  `flipper-one-mcu` driver to m33mu's I2C1 master, plus the SPI panel; then
  buttons, LEDs and the panel would be the real drivers'.

## Missing from the device

What the published specs and Flipper's software have and this does not, in
the order it would be noticed. The ideas are untried unless they say so.

- The MCU's half: boot and Starting Linux screens, power menu, self check,
  auto power off, MCU settings, recovery. See the MCU entry above.
- The panel, buttons, touchpad, haptics and LEDs as the kernel's own
  drivers. The picture is flipctl's remote view and keys go in through its
  web page; flipctl logs `panel none` and `buttons none yet`. Comes with
  the full MCU coupling, or with a small display and input module of this
  project's own.
- The boot chain: U-Boot, the boot menu, the installer and the recovery
  image. QEMU is handed the kernel and initrd of one profile. The boot menu
  and the installer are initramfs images of their own
  (`flipperos-boot-menu`, `flipperos-installer-initramfs`) and could be
  started the same way. Switching profile from the device's menu was never
  tried here.
- Profiles: Minimal is the one used. Router boots with three services
  failing; Desktop, TV-Media-Box and No-Graphics were hardly looked at.
- Port names: the device's Ethernet ports are `end0` and `end1`, QEMU's
  cards are `eth0` and `eth1`. flipctl's own network lamps, the Router
  profile and the Ethernet Tester app go by the device's names. Rename them
  on the kernel command line or with a udev rule from `credentials()`.
- USB host ports (USB-A, USB-C2): nothing can be plugged in. `dummy_hcd`
  takes `num=` for more ports than the one used as USB-C1; a second one
  with a gadget made here (a flash drive, a serial adapter, a keyboard)
  would be a pretend device in USB-A. Real devices: the USB/IP entry above.
- USB Power Delivery and the Type-C port's state: the OS reads them from
  the MCU (UCSI). The battery simulator sets watts directly. Comes with the
  MCU, whose emulator has a model of the PD controller.
- Battery and charger: `test_power` is one generic battery. The device has
  a BQ25792 charger and a BQ28Z620 gauge with their own names and
  properties, which flipctl's power pages may read; not compared.
- Bluetooth: none. The kernel's virtual controller (`hci_vhci`, if it can
  be built as a module like the others) with BlueZ's emulator behind it
  would give the OS an adapter and pretend devices around it.
- Wi-Fi as on the device: 6 GHz networks and monitor mode around the
  simulated card were not tried; the apps that need the real chip are the
  entry above.
- Video: HDMI and DisplayPort are one QEMU screen with no GPU behind it;
  no CEC, no 4K timing, no hot-plug as the OS would see it on a cable. The
  NPU has nothing to stand in for it.
- Sound hardware: the guest's PipeWire is tunnelled to the PC, so there is
  no NAU8822 codec, no headphone jack to plug, no speaker switch. The
  NAU8822 Bring-up app has nothing to talk to. `snd-dummy` or `snd-aloop`
  would at least give ALSA a card.
- microSD: no slot. flipctl and the gadget scripts look for
  `/dev/mmcblk0`; QEMU's `virt` machine has no SD controller this kernel is
  known to drive. A second virtio disk would be storage, but not under
  that name.
- The M.2 slot as a slot: only the 5G modem is pretended. An NVMe or SATA
  drive would need QEMU's PCIe to work with this kernel without ACPI, which
  was not checked.
- LoRa and SDR modules: the LoRa module is to carry MeshCore, Meshtastic
  and Reticulum; nothing of it is in the OS yet. The SDR module's chip is
  not decided.
- The processor: eight equal emulated cores, not four fast and four slow,
  and on an x86 PC far slower than the device. Nothing to do short of an
  ARM64 host with KVM, which is untested.

## Automation and AI agents

- `screen` knows the screen's name, not its words: flipctl does not log
  them. Ask Flipper for that, or read the panel's pixels with its font.
- `--device`: try it on a real Flipper One.
- `mcp`: try it with an agent; so far only by hand.
- `test`: a file of steps (keys, waits, expected screens) instead of flags.

## Project

- AUR: `packaging/aur/PKGBUILD` builds; publish it.
- `upgrade` was run once, from build 2494 to 2495.
- Link to wasabicover258/Flipper-Emulator for Windows and Flipper Zero, once
  that is agreed with its author.
