# fpvOS_usb

What an fpvOS unit shows on USB: a serial port in every mode, and next to it
the USB network (normal and update modes) or the unit's own AR8030 radio chip
(bridge mode). A tool on the host changes the mode over the serial port.
[docs/protocol.md](docs/protocol.md) has the protocol and the modes.

- `src/`: `fpvos-usb`, the mode changes (`fpvos-usb mode ...`) and the
  bridge (`fpvos-usb bridge`).
- `boards/<board>/`: what differs per unit: `fpvos-usb.conf` (installed as
  `/etc/default/fpvos-usb`, with the board id the host picks firmware by) and
  the hooks in `/usr/libexec/fpvos-usb/`: `radio-stop` (stops whatever uses
  the radio), `chip-load DIR IMAGE [CONFIG]` (loads the unit's AR8030 with an
  image: the host's in bridge mode), `radio-start` (the way back: the
  unit's own firmware in its chip, then what uses it) and `temperature`
  (prints the SoC's temperature in degrees C). With `HEAT_LIMIT_C` in the
  settings the bridge ends itself at that temperature and gives the host
  the reading: the heat guard, on every board
  ([docs/protocol.md](docs/protocol.md), "Heat guard").
  An image runs `fpvos-usb shutdown` before its own USB gadget goes down at
  shutdown: unbinding the gadget under the bridge's endpoints hangs the
  reboot.
- `tests/`: host tests.

The serial port's updater is fpvos-update's receiver, in fpvOS: it answers
the protocol and calls `fpvos-usb mode` for mode changes. fpvOS builds this
repository as the `fpvos-usb` package.

## Boards

| Board | State |
|---|---|
| BETAFPV P1 Air (AR9311, fpvOS's own 6.18 kernel) | built; not yet run on a unit |
| HGLRC Draco A2 Pro Air (AR9311, fpvOS's own 6.18 kernel) | `draco-air`: the P1 Air's hooks; installs over its serial port reported on a unit by the contributor, bridge mode not yet run on one |
| Ascent VRX (AR9311) | `ascent-vrx`: the SteadyDigital's hooks (same SoC, kernel and radio sequencer); built, not yet run on a unit |
| BETAFPV P1 ground units (AR9311, fpvOS's p1-gnd image) | `p1-gnd`: the same hooks; its board id set at boot from the unit (goggles, goggles Pro, Nano VRX); built, not yet run on a unit |
| Ascent Lite/Lite+ air (Hi3516CV610, stock kernel) | `ascent-lite`, `ascent-lite-plus`: stock's ACM gadget, FunctionFS as a module fpvOS builds; normal, bridge (host upload, frames both ways) and back without a reboot verified on a Lite+; the chip reset by its GPIO7_3; bridge mode kept across reboots (SAVED_MODE in the app volume) |
| Ascent GT Pro 4W air (Hi3516CV610, the Lite's kernel, fpvOS on the bank stock is not on) | `ascent-gt-pro`: fpvOS's own gadget (the serial port alone, or the network alone), the Lite's chip-load; bridge only from a radio that started at this boot (a battery); built, not yet run on a unit |
| VRX Pro goggle (RK3568, chip on USB) | built; normal, bridge and back verified on a unit, the chip loaded by its power GPIOs; no host upload tried yet |

The stock P1 Air kernel (4.9.38) has no FunctionFS: bridge mode needs the
fpvOS kernel (`./build.sh p1-air-source`).

## Build

```
make CROSS_COMPILE=aarch64-buildroot-linux-musl-
make test
```

The tests run on the host (Linux: they use its USB headers): the boot ROM
upload put back together, the frame scanner, the heat guard, every board's
settings and hooks, and the mode changes and gadget edits against a fake
configfs tree.

## License

GPL-2.0-or-later.
