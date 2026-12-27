# The serial protocol

Every fpvOS unit has a USB serial port (CDC-ACM) in every mode. A tool on the
host, such as the fpvOS Flasher or `tools/fpvos-update/client.py` in fpvOS,
uses it to read what the unit is, to change its mode and to update it. The
frames are the ones the vendor's PC tool uses (the "OTRA" frames), so one tool
can talk to stock units and fpvOS units alike.

The unit side is fpvos-update's receiver in fpvOS
(`br-external/package/fpvos-update/src/receiver.c`). It calls `fpvos-usb mode`
from this repository for the mode changes.

## Modes

| Mode | On USB, next to the serial port | How to get there |
|---|---|---|
| normal | USB network (CDC-ECM), the unit's address and SSH | at boot; from bridge: `normal`, no reboot |
| update | USB network; the unit runs from RAM, nothing else running, so it can be flashed | `update` (or `clean`): the unit reboots into it where it has to |
| bridge | its AR8030, as an AR8030 on USB (boot ROM, then the running chip) | `bridge`, from normal; no reboot |

Bridge mode is kept across reboots on a board whose settings name a
`SAVED_MODE` file (on persistent storage): `bridge` saves it, `normal` clears
it, and the image's start script boots into it (`fpvos-usb saved`). Without
one, a unit always boots in normal mode. Installing firmware through update
mode starts the new image in normal mode.
Update mode is the updater's clean mode, under its own name in this protocol.

USB identities (vendor:product), with the same serial number in every mode:

| Mode | Identity | Interfaces |
|---|---|---|
| normal, update | the board's own (P1 Air: 1d6b:0104) | ECM (or RNDIS) + ACM |
| bridge, boot ROM | 4152:8030 "AR8030 boot ROM" | ACM + one vendor interface, no endpoints |
| bridge, while the unit's chip loads | 1d6b:0104 "fpvOS serial" | ACM |
| bridge, running chip | 1d6b:8030 "AR8030" | ACM + a vendor interface, bulk in and out |

The serial port leaves the bus for about a second whenever the identity
changes; reopen it. Web Serial keys its permission by identity, so a browser
tool asks for the port again after a change.

## Frames

Little-endian. A 36-byte header, then `length` bytes of payload:

| Offset | Size | Field |
|---|---|---|
| 0 | 4 | magic `OTRA` |
| 4 | 2 | version 3292 (`dc 0c`) |
| 6 | 2 | type: 1 request, 2 reply |
| 8 | 2 | message id 0 |
| 10 | 2 | unused, 0xabcd |
| 12 | 4 | command |
| 16 | 2 | format 2 |
| 18 | 2 | user id 0 |
| 20 | 4 | payload length (at most 1 MiB) |
| 24 | 4 | sequence: one more for each request |
| 28 | 4 | retry count |
| 32 | 4 | CRC-32 of the header (this field zero) and the payload |

A reply has the request's header with type 2, its own length and CRC. A
request with a bad CRC gets the reply "CRC mismatch"; any other bad header
closes the port (the unit opens it again).

Replies to commands other than 0x3c and 0x76 carry `status` (s32, 0 = OK)
and a 64-byte text. For 0x74 and 0x75 three u32 come first: the request's
length, the bytes received so far and the file size.

## Commands

| Command | Payload | What it does |
|---|---|---|
| 0x3c find device | none | 300 bytes: max chunk (u32), firmware "development" (32), name (64), installed image hash or a text (64), USB serial (32), hardware (32), then the mode text at 236 (64) |
| 0x76 status | none | progress percent (u32), state (s32), text (64) |
| 3 | 32 bytes: a name, zero padded | one of the names below |
| 0x72 prepare | none | update mode only: ready for a file |
| 0x73 file start | 328 bytes: MD5 hex (32, zero padded to 64), size u32, 1 u32, destination (256) | `/tmp/pc/fpvos.fwu` to install, `/tmp/pc/fpvos.verify` to check only |
| 0x74 file data | the next chunk | a retry with the same sequence is acknowledged once |
| 0x75 file end | none | checks the MD5, then installs or verifies; follow with 0x76 |

Names for command 3:

| Name | What it does |
|---|---|
| `normal` | to normal mode: "OK". From bridge, 1 s later the bridge stops, the USB network comes back and the unit's own firmware is loaded into its chip again (about 5 s); if any of that fails, the unit reboots |
| `bridge` | to bridge mode: the unit's own radio users stop, "OK", then (1 s later) the USB network leaves and the boot ROM appears; refused in update mode |
| `update` | to update mode (the same as `clean`): "rebooting into clean mode" when the unit has to reboot for it, "OK" when it is already there |
| `reboot` | reboots |
| `stock` | where the board supports it: back to the stock firmware it kept |

The mode text in the 0x3c reply is "normal mode", "bridge mode" or "clean
RAM mode" (update mode); while an update runs it says what the update is
doing.

## Board ids

In bridge mode the vendor interface's string is `arlink board=<id>`, in the
boot ROM and in the running chip alike: the host reads it before it uploads
anything (`/sys/bus/usb/devices/<port>:1.<n>/interface`) and picks the
firmware and config built for that board. An id is 1 to 31 of `a-z`, `0-9`
and `-`. A real AR8030 on USB has no such string.

| Board id | Unit | Its AR8030 on | Open8030 profile | Bridge mode |
|---|---|---|---|---|
| `p1-air` | BETAFPV P1 Air (AR9311) | SDIO | `p1-air.c`, made by fpvOS from P1_SKY 1.0.44's radio image | yes |
| `draco-air` | HGLRC Draco A2 Pro Air (AR9311) | SDIO | `draco_air_pro.c` (fpvOS `br-external/board/draco-air/open8030-profile`) | yes |
| `ascent-vrx` | Caddx Ascent VRX (AR9311) | SDIO | `ascent-vrx.c` (fpvOS `vendor/open8030`) | yes, until it restarts |
| `ascent-lite` | Caddx Ascent Lite air (Hi3516CV610, board 482) | SDIO | `ascent-lite-plus.c` (one image for both) | yes (as the Lite+) |
| `ascent-lite-plus` | Caddx Ascent Lite+ air (board 472) | SDIO | `ascent-lite-plus.c` | yes |
| `ascent-gt-pro` | Caddx Ascent GT Pro 4W air (Hi3516CV610, board 4861) | SDIO | `ascent-gt-pro.c` | built, not yet run on a unit; only with a battery (its radio does not start without one) |
| `ascent-vrx-pro` | Caddx VRX Pro goggle (RK3568) | USB | `ascent-vrx-pro.c` | yes |
| `steadyview` | Skyzone SteadyView Digital ground (AR9311) | SDIO | `steadyview-vrx.c` | not yet |
| `skyzone-steadydigital` | Skyzone SteadyDigital ground (AR9311) | SDIO | `skyzone-steadydigital.c` | yes, kept across restarts |
| `p1-goggles` | BETAFPV VR04 HD goggles (AR9311, fpvOS's p1-gnd image) | SDIO | `betafpv-p1-goggle.c` | yes, until it restarts |
| `p1-goggles-pro` | BETAFPV VR04 HD Pro goggles (p1-gnd image) | SDIO | `betafpv-p1-goggle.c` | yes, until it restarts |
| `p1-nano-vrx` | BETAFPV P1 HD VRX, Standard or Nano (p1-gnd image) | SDIO | `betafpv-p1-nano-vrx.c` | yes, until it restarts |
| `p1-gnd` | a P1 ground unit whose kind fpvOS did not tell | SDIO | none | yes, until it restarts |

The id names the board, not the firmware: two boards may share a profile and
still differ in config (power tables, role). Ids are never reused; a new
board gets a new id here.

## Bridge mode, from the host

The host runs ar_libre's `arlink.ko` (USB). It takes the boot ROM, uploads
its firmware and config, and gets `/dev/arlinkN` once the running chip
appears; the unit puts the upload back together, loads its own chip with it
over SDIO and carries the frames both ways unchanged.

The firmware has to be a build for the board's profile that the chip can run
on the unit's own bus: over SDIO (for Open8030: the SDIO transport, not
`AR_FORCE_USB`) on every board but the VRX Pro, whose chip is on its USB host
port and runs a USB build (`AR_FORCE_USB`, the goggle's own
`open8030-vrxpro-usb.img`). The wrong one leaves the chip silent and the unit
has to be power cycled.

ar_libre's `arlink.ko` (2026-11-04 and later) leaves the serial port's
interfaces alone, and when the interface names a board it loads `fw_name`
and `cfg_name` from `/lib/firmware/<id>/` only: a board with no firmware
there gets no upload rather than another board's.

To leave bridge mode, send `normal`: the unit's own firmware and config go
back into its chip, without a reboot. A failed bridge brings the USB network
back by itself (with its log in `/run/fpvos-usb/bridge.log`), still in bridge
mode until `normal`.

## Heat guard

In bridge mode the unit's own software is stopped, and with it whatever
watched its temperature and limited its power: the host sets the radio's
power, up to what the board's config allows (4 W on the GT Pro). So the
bridge watches the temperature itself, on every board. Each has a
`temperature` hook (the SoC's sensor, the one the unit's own heat protection
reads; the AR8030 has none of its own) and `HEAT_LIMIT_C` in its settings,
100 C on all of them:

- `bridge` is refused when the unit is within 10 C of the limit, or has no
  reading. The reply's text says which ("too hot for bridge mode: 91 C, it
  starts under 90 C").
- From then on the bridge reads the temperature every 2 s, in the boot ROM
  stage too. At the limit, or after 30 s without a reading, the unit does
  what `normal` does, by itself: the bridge leaves the bus, the unit's own
  firmware goes back into its chip and its own software starts again, with
  its heat protection. The saved mode is cleared, so the next boot is normal.
  The reason is in `/run/fpvos-usb/guard` and in the bridge's log.
- A bridge that failed stays running for the guard alone, until `normal`.

The host sees the serial port's mode text go from "bridge mode" to "normal
mode", and the AR8030 leave the bus. It can go back to bridge mode once the
unit is 10 C under the limit.

## Temperature

The bridge answers one control request of its own, in the boot ROM stage and
with the running chip, so the host can see the limit coming:

| bmRequestType | bRequest | wValue, wIndex | wLength | Data |
|---|---|---|---|---|
| 0xc0 (vendor, device to host, device) | 0x54 | 0 | 8 | the temperature, then the limit (0: none): two s32, little-endian, millidegrees C |

A shorter read (4 bytes or more) gets the temperature alone. The request
stalls while the unit has no reading, and on a bridge from before the guard
(which refuses every request to the running chip). The reading is at most 2 s
old. On the unit, `fpvos-usb temperature` prints the same.
