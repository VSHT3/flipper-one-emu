# TODO

What is left, most useful first within each section.

## Remote view (web UI)

- The video output: Kodi (TV-Media-Box) is slow, one frame in ten seconds,
  for want of a fast OpenGL in the image; `screenshot --vt` freezes once
  the console has moved to the video output; the page's big view was not
  clicked in a browser with a desktop on it. Desktop and TV were not tried
  together with the simulators. The settings for it stay on the
  instance's disk in `/etc`.
- The terminal on a laptop: no mouse reporting to programs, lines are not
  rewrapped on resize; not tried in a real browser by hand. The side
  column scrolls sideways by a few pixels (the Emulator row's buttons).
- A view without a password answers its own routes only when called by
  address or as `localhost` (a website's own name pointed at this PC is
  refused). Tried with curl, not with a real rebinding page.
- USB-A (`sim usba`) is not in the page yet.
- A shared view (`--listen 0.0.0.0`): the address printed is still
  `127.0.0.1`, not the PC's network address, and the connection is plain
  HTTP. `--open browser` and `--open app` with a password, a restart from
  the page, and suspend and resume with one were not run.
- The power meter follows Flipper's emulator of it. Check against the
  firmware once it drives the meter (flipperone-mcu-firmware issue 254; in
  December 2026 the firmware has the Wattmeter LED group and its brightness,
  not yet the rule that lights the segments).
- Portrait apps (a `rotate` line in the app's manifest, flipctl-slint #9):
  none is shipped yet. The panel's picture stays 256x144, so the page would
  show one sideways, as the device's own page does; turn the photo instead.
- The GPIO port's lines in the page; `sim gpio` is command line only. The
  Power and Wattmeter LED brightness are kept by the pretend MCU, but the
  page's power meter ignores them.
- `refresh()` in `view.js` swallows every exception from `show()`: a bug
  there shows only as an empty section. Say it in the page's message line.
- Just after a resume the page showed NO SIGNAL once and then reconnected
  by itself. Not looked into.
- A drag on the page's touchpad is sent when it ends, as one straight
  stroke; following the finger needs a faster path than one command per
  request.
- Device colour themes in the page. Open question: which colours, and of
  what, the page or the device in the photo.

## Reliability

- The boot hang of `-cpu max` on older QEMUs is narrowed down, not
  understood: with `arm64.nomops` it is gone on 8.2, 9.2, 10.0 and 10.1
  (the `cpu` workflow, 30 to 42 boots each), so it is the kernel's use of
  FEAT_MOPS under those QEMUs. QEMU 10.2.1 (Ubuntu 26.04's, in a container)
  hung all 30 boots with `max` even so, and 9.0.2 failed with `max` in
  another way that was not read; both get `cortex-a72`. Whether it is
  QEMU's emulation or the kernel that is wrong was not found out.
- Speed. Measured on the development PC, build 2511: boot 18 s (16 s of it
  inside the guest, of which `ldconfig`, `sshd-keygen` and `smbd` are about
  2 s each and run on every boot of an `--ephemeral` instance, each being a
  first boot); resume from suspend 2.5 s; a command over the shared SSH
  connection 0.1 s. Not tried: QEMU's translation cache size, fewer cores,
  pinning to the fast cores, and masking boot units from the kernel command
  line. An x86 build of the OS for a fast mode was considered and not begun:
  it would no longer be Flipper's image.
- The modules workflow publishes the simulators for the newest official
  build's kernel only. Older builds, 2511 included once a newer kernel is
  out, compile them locally. It only loads the simulators and reads `sim
  status`; it does not look at the device's screens.
- Flipper force-pushes its kernel, so the source of an older build's kernel
  disappears: GitHub answers 404 for those of 2494, 2495 and the 2511 in use
  here. A change of the module key (`sim/build.sh`, `sim/f1emu_s*.c`) leaves
  such a build without simulators unless its set was published before.
- Older builds (2494, 2495): the simulators were not rebuilt for their
  kernels after the LED, GPIO and NetworkManager changes, and none was
  booted since. Check the lamps under the OS's `99-network-leds.rules` and
  the modem's fixed address there.
- Never run: `--display gtk`, `--open app`. Both open a window.
- The microphone: the guest records from the PC's source, but the only
  source at hand was a silent one. Nobody has heard it work.
- Never tried: Fedora, an ARM64 host with KVM, a browser other than the one
  used for testing.
- Router profile: the 2.4 GHz fallback and the 6 GHz profile were not
  tried; the NAT table its LAN loses at boot is put back only by `sim on
  wifi|laptop`; `sim wifi` lists the Flipper's own access point at 0%, and
  the page still offers Join, which would take the card out of AP mode.

## Simulated hardware

- Modem: IPv4 only. No PIN or unlock, no roaming, one bearer. The APN the
  pretend network hands out (`internet`) follows a comment in the OS's
  `cellular` profile, not a real ModemManager.
- GPIO port: the twelve CPU pins are there (`sim gpio`). Missing: the port's
  I2C, UART, SPI and PWM, the MCU pins M40 and M41, pull-ups.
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
- `instance.json` is not written atomically; two `f1emu` processes saving
  at once (a stop while the proxy notes that the battery ran empty) could
  leave it broken.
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
- The panel and the haptic motor as the kernel's own drivers. The picture
  is flipctl's remote view (`panel none`). Buttons and touchpad are uinput
  devices (`sim/input`), not Flipper's driver; the motor needs a module of
  this project's own, since uinput refuses its `FF_CUSTOM` effects. The
  driver's Software Buttons device is not made. If the input
  daemon dies, flipctl keeps dead descriptors until the next `sim on`.
  Comes with the full MCU coupling.
- The boot chain: `start --boot-menu` runs Flipper's boot menu and the
  device's OS Profiles menu can switch profile (through a stand-in for
  `boot-profile`); both were used on build 2538. U-Boot, the installer
  (`flipperos-installer-initramfs`), the recovery image and
  `boot-profile --image` were not tried.
- Profiles: all five boot and were looked at on build 2511 (see the video
  output and Router entries above).
- USB host ports: USB-A takes a pretend flash drive, serial adapter or
  keyboard (`sim usba`); USB-C2 nothing. Not looked at: what flipctl's Disk
  Info and the apps make of them, typing with the pretend keyboard, the
  page. Real devices: the USB/IP entry above.
- USB Power Delivery and the Type-C port's state: the OS reads them from
  the MCU (UCSI). The battery simulator sets watts directly. Comes with the
  MCU, whose emulator has a model of the PD controller.
- Battery and charger: `test_power` is one generic battery with fixed
  numbers. Compared in December 2026: flipctl shows a wrong time left, 0 Ah
  capacity, no cycle count and no power flow on the idle screen; MTP's
  battery level and the KDE monitor page miss the supplies by name. Needs
  supplies of this project's own in `f1emu_sim`, replacing `test_power`:
  `bq28z620-0` (the gauge's properties, computed times, real capacity,
  settable temperature, announced on every change) and `bq257xx-charger`
  (`current_now`, `voltage_now`, which flipctl reads every second on the
  idle screen). The CPU temperature on the idle screen wants a thermal zone
  `package-thermal`.
- Bluetooth: no connections or pairing either way (it would need L2CAP,
  ATT and SMP in `sim/btcontroller`); a pretend host that pairs with the
  keyboard app; the adapter on the page; a `sim bluetooth` command to add
  or remove devices. System Info shows `-` for the adapter's maker.
- An instance whose directory path is long (over about 80 characters) goes
  without the shared SSH connection, since a socket's path may have 107
  bytes; its commands are slower. The sockets could live somewhere short.
- Wi-Fi as on the device: monitor mode on the simulated card did not
  capture 2.4 and 5 GHz frames when tried (6 GHz did); unfinished. The 5
  and 6 GHz networks were joined from the command line only. The apps that
  need the real chip are the entry above.
- Video: HDMI and DisplayPort are one QEMU screen with no GPU behind it;
  no CEC, no 4K timing, no hot-plug as the OS would see it on a cable. The
  NPU has nothing to stand in for it.
- Sound hardware: the guest's sound has the codec's names and the jack can
  be plugged (`sim jack`), checked with recorded test tones only. Suspend
  and resume with the sound units of build 2538 was not tried. Still no ALSA card, so the
  NAU8822 Bring-up app has nothing to talk to (`snd-dummy` or `snd-aloop`
  would at least give ALSA a card), no speaker switch, and the jack is not
  on the page.
- microSD and M.2: a command to pull and insert the card while running
  (QEMU's `eject` / `change` on `sd0` do it; tried by hand); the card and
  the SSD on the remote-view page; a SATA drive in M.2 (`ahci` is in the
  image); UHS speeds for the card (it does 7 to 9 MB/s); other QEMU
  versions and KVM. `f1emu snapshot save` on a stopped instance covers the
  system disk only, not the card or the drive (read from the code).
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
