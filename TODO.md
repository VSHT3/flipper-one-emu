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
- GPIO: `gpio-sim` cannot be loaded into Flipper's kernel (it needs the
  interrupt simulator, built in or not at all). Ask Flipper to turn on
  `CONFIG_GPIO_SIM`, or boot a kernel built here.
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
