#!/bin/sh
# Mode changes and the gadget edits, against a fake configfs tree and fake
# board hooks. $1: a host build of fpvos-usb.
set -eu
bin=$(realpath "$1")
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export FPVOS_USB_RUN=$t/run FPVOS_USB_LIBEXEC=$t/libexec FPVOS_USB_CONF=$t/conf \
	FPVOS_USB_CONFIGFS=$t/configfs FPVOS_USB_SELF=$t/self FPVOS_USB_REBOOT=$t/reboot
fail() { echo "FAIL: $*" >&2; exit 1; }
mkdir -p "$t/libexec"
cat > "$t/conf" <<E
# a comment
GADGET="fpvos"
UDC=8000000.usb
KEEP=acm.usb0
BOARD=p1-air
E
printf '#!/bin/sh\necho stopped >> %s/calls\n' "$t" > "$t/libexec/radio-stop"
printf '#!/bin/sh\necho "$1" >> %s/calls\n' "$t" > "$t/self"
printf '#!/bin/sh\necho reboot >> %s/calls\n' "$t" > "$t/reboot"
chmod +x "$t/libexec/radio-stop" "$t/self" "$t/reboot"
wait_for() { i=0; while ! grep -qx "$1" "$t/calls" 2>/dev/null && [ $i -lt 30 ]; do sleep 0.1; i=$((i+1)); done; }

[ "$("$bin" mode)" = normal ] || fail "starts in normal mode"
"$bin" mode normal || fail "normal in normal mode is nothing to do"
st=0; "$bin" mode update 2>/dev/null || st=$?
[ "$st" = 2 ] || fail "update is the updater's, not a mode here ($st)"

"$bin" mode bridge || fail "bridge starts"
[ "$("$bin" mode)" = bridge ] || fail "mode reads bridge"
wait_for bridge
[ "$(cat "$t/calls")" = "stopped
bridge" ] || fail "radio stopped, then the bridge started: $(cat "$t/calls")"
"$bin" mode bridge || fail "bridge again is nothing to do"
[ "$(wc -l < "$t/calls")" = 2 ] || fail "no second bridge"
"$bin" mode normal || fail "back to normal starts at once"
wait_for unbridge
[ "$(tail -n1 "$t/calls")" = unbridge ] || fail "the way back started: $(cat "$t/calls")"

# SAVED_MODE: bridge is kept for the next boot until normal clears it.
[ "$("$bin" saved)" = normal ] || fail "nothing saved without SAVED_MODE"
rm -rf "$t/run" "$t/calls"
echo "SAVED_MODE=$t/saved" >> "$t/conf"
[ "$("$bin" saved)" = normal ] || fail "nothing saved yet"
"$bin" mode bridge || fail "bridge starts (saved)"
[ "$(cat "$t/saved")" = bridge ] && [ "$("$bin" saved)" = bridge ] || fail "bridge saved"
wait_for bridge
rm -rf "$t/run"                 # a reboot: the RAM state is gone, the saved mode is not
[ "$("$bin" mode)" = normal ] && [ "$("$bin" saved)" = bridge ] || fail "saved mode survives a reboot"
"$bin" mode normal || fail "normal clears the saved mode"
[ ! -e "$t/saved" ] && [ "$("$bin" saved)" = normal ] || fail "saved mode cleared"
sed -i '/^SAVED_MODE=/d' "$t/conf"

# A board with a heat limit: bridge mode does not start hot or without a
# reading, and the bridge's guard leaves it at the limit, as `normal` does.
rm -rf "$t/run" "$t/calls"
echo "HEAT_LIMIT_C=100" >> "$t/conf"
echo "SAVED_MODE=$t/saved" >> "$t/conf"
st=0; "$bin" mode bridge 2>"$t/err" || st=$?
[ "$st" = 1 ] && [ "$("$bin" mode)" = normal ] && grep -q "no temperature reading" "$t/err" ||
	fail "a limit without a reading stays normal ($st): $(cat "$t/err")"
[ ! -e "$t/calls" ] || fail "the radio was stopped for a bridge that did not start"
[ "$(cat "$t/run/refused")" = "no temperature reading: bridge mode needs one" ] || fail "the reason is left for the updater"
st=0; "$bin" temperature > /dev/null 2>&1 || st=$?
[ "$st" = 1 ] || fail "temperature without a hook says so ($st)"
temp() { printf '#!/bin/sh\n%s\n' "$1" > "$t/libexec/temperature"; chmod +x "$t/libexec/temperature"; }
temp 'echo 91'
st=0; "$bin" mode bridge 2>"$t/err" || st=$?
[ "$st" = 1 ] && [ "$("$bin" mode)" = normal ] && grep -q "too hot for bridge mode: 91 C, it starts under 90 C" "$t/err" ||
	fail "within the margin of the limit stays normal ($st): $(cat "$t/err")"
temp 'exit 3'
st=0; "$bin" mode bridge 2>/dev/null || st=$?
[ "$st" = 1 ] || fail "a hook that fails is no reading ($st)"
temp 'echo warm'
st=0; "$bin" mode bridge 2>/dev/null || st=$?
[ "$st" = 1 ] || fail "a hook that prints no number is no reading ($st)"
temp 'sleep 30; echo 40'
st=0; "$bin" mode bridge 2>/dev/null || st=$?
[ "$st" = 1 ] || fail "a hook that hangs is no reading ($st)"
[ ! -e "$t/calls" ] && [ ! -e "$t/saved" ] || fail "nothing stopped or saved by a bridge that did not start"
[ "$(cat "$t/run/refused")" = "no temperature reading: bridge mode needs one" ] || fail "the reason for the updater: $(cat "$t/run/refused")"
temp 'echo 61.5'
[ "$("$bin" temperature)" = "61.5 C, bridge mode ends at 100 C" ] || fail "temperature: $("$bin" temperature)"
"$bin" mode bridge || fail "bridge starts under the limit"
wait_for bridge
[ "$(cat "$t/saved")" = bridge ] || fail "bridge saved (heat limit)"
[ ! -e "$t/run/refused" ] || fail "no reason left once bridge mode starts"
# cool: the guard goes on watching
"$bin" guard > "$t/guard.log" 2>&1 &
guard=$!
sleep 1
kill -0 $guard 2>/dev/null || fail "the guard left bridge mode at 61.5 C: $(cat "$t/guard.log")"
[ "$(tail -n1 "$t/calls")" = bridge ] || fail "nothing started while cool: $(cat "$t/calls")"
kill $guard; wait $guard 2>/dev/null || true
# hot: out of bridge mode, and not into it again at the next boot
temp 'echo 101'
"$bin" guard > "$t/guard.log" 2>&1 || fail "the guard ends once it has left bridge mode"
grep -q "guard: 101 C, the limit is 100 C: leaving bridge mode" "$t/guard.log" || fail "the guard says why: $(cat "$t/guard.log")"
[ "$(cat "$t/run/guard")" = "101 C, the limit is 100 C" ] || fail "the reason is left in the run directory"
[ ! -e "$t/saved" ] && [ "$("$bin" saved)" = normal ] || fail "the guard clears the saved mode"
wait_for unbridge
[ "$(tail -n1 "$t/calls")" = unbridge ] || fail "the guard starts the way back: $(cat "$t/calls")"
rm -f "$t/libexec/temperature"
sed -i '/^HEAT_LIMIT_C=/d;/^SAVED_MODE=/d' "$t/conf"

# A radio-stop that fails keeps the unit in normal mode.
rm -rf "$t/run" "$t/calls"
printf '#!/bin/sh\necho "no radio here" > "$FPVOS_USB_REFUSED"\nexit 1\n' > "$t/libexec/radio-stop"
st=0; "$bin" mode bridge 2>/dev/null || st=$?
[ "$st" = 1 ] && [ "$("$bin" mode)" = normal ] || fail "radio-stop failure stays normal"
[ "$(cat "$t/run/refused")" = "no radio here" ] || fail "radio-stop's own reason is left for the updater"

# Bad names never become paths.
printf 'GADGET=../x\nUDC=u\nKEEP=acm.usb0\nBOARD=p1-air\n' > "$t/conf"
printf '#!/bin/sh\n' > "$t/libexec/radio-stop"
"$bin" mode bridge >/dev/null 2>&1 && fail "GADGET with a path refused"
# No board id, or one that is not one: no bridge (the host could not pick firmware).
for b in '' 'P1' '../x' '-p1'; do
	printf 'GADGET=fpvos\nUDC=u\nKEEP=acm.usb0\nBOARD=%s\n' "$b" > "$t/conf"
	"$bin" mode bridge >/dev/null 2>&1 && fail "BOARD '$b' refused"
done
[ ! -e "$t/calls" ] || fail "no radio stopped for a refused bridge"

# The bridge on a tree without FunctionFS: it fails, and the unit's own USB
# set (network and serial port, its identity) comes back.
printf 'GADGET=fpvos\nUDC=8000000.usb\nKEEP=acm.usb0\nBOARD=p1-air\n' > "$t/conf"
g=$t/configfs/usb_gadget/fpvos
mkdir -p "$g/configs/c.1" "$g/functions/ecm.usb0" "$g/functions/acm.usb0" "$g/strings/0x409"
ln -s "$g/functions/ecm.usb0" "$g/configs/c.1/ecm.usb0"
ln -s "$g/functions/acm.usb0" "$g/configs/c.1/acm.usb0"
printf '0x1d6b\n' > "$g/idVendor"; printf '0x0104\n' > "$g/idProduct"
printf 'P1 Air development network\n' > "$g/strings/0x409/product"
: > "$g/UDC"
"$bin" bridge > "$t/bridge.log" 2>&1 && fail "bridge without FunctionFS fails"
[ "$(ls "$g/configs/c.1" | tr '\n' ' ')" = "acm.usb0 ecm.usb0 " ] || fail "network and serial port linked: $(ls "$g/configs/c.1")"
grep -q 'ecm.usb0 unlinked' "$t/bridge.log" || fail "the network was taken away first"
[ ! -e "$g/functions/ffs.arlink" ] || fail "FunctionFS function removed"
[ "$(cat "$g/UDC")" = 8000000.usb ] || fail "bound again"
[ "$(cat "$g/idVendor"):$(cat "$g/idProduct")" = 0x1d6b:0x0104 ] || fail "own identity back"
[ "$(cat "$g/strings/0x409/product")" = "P1 Air development network" ] || fail "own product back"

# With a heat limit a bridge that failed stays, for its guard: the chip may be
# running the host's firmware all the same. Hot, it leaves bridge mode.
echo "HEAT_LIMIT_C=100" >> "$t/conf"
temp 'echo 50'
: > "$t/calls"
"$bin" bridge > "$t/bridge.log" 2>&1 &
held=$!
sleep 1
kill -0 $held 2>/dev/null || fail "a failed bridge with a heat limit stays: $(cat "$t/bridge.log")"
grep -q 'guard: still watching the temperature' "$t/bridge.log" || fail "it says it stays: $(cat "$t/bridge.log")"
[ "$(cat "$g/UDC")" = 8000000.usb ] && [ "$(ls "$g/configs/c.1" | tr '\n' ' ')" = "acm.usb0 ecm.usb0 " ] ||
	fail "the unit's own USB set is back while it stays"
[ ! -s "$t/calls" ] || fail "nothing started while cool: $(cat "$t/calls")"
temp 'echo 120'
wait_for unbridge; wait_for unbridge
[ "$(cat "$t/calls")" = unbridge ] || fail "the held bridge's guard starts the way back: $(cat "$t/calls") $(cat "$t/bridge.log")"
kill $held; wait $held 2>/dev/null || true
rm -f "$t/libexec/temperature" "$t/run/guard"
sed -i '/^HEAT_LIMIT_C=/d' "$t/conf"

# The way back, as the bridge leaves things: the network unlinked, FunctionFS
# linked, the bridge's identity; the saved USB set in the run directory.
mkdir -p "$t/run" "$g/functions/ffs.arlink"
rm "$g/configs/c.1/ecm.usb0"
ln -s "$g/functions/ffs.arlink" "$g/configs/c.1/ffs.arlink"
printf '0x1d6b\n' > "$g/idVendor"; printf '0x8030\n' > "$g/idProduct"; printf 'AR8030\n' > "$g/strings/0x409/product"
printf 'a0 0x1d6b\na1 0x0104\na5 P1 Air development network\nf ecm.usb0\nf ../x\n' > "$t/run/gadget.saved"
printf 'bridge\n' > "$t/run/mode"
: > "$t/calls"
printf '#!/bin/sh\necho radio-start >> %s/calls\n' "$t" > "$t/libexec/radio-start"
chmod +x "$t/libexec/radio-start"
"$bin" unbridge > "$t/unbridge.log" 2>&1 || fail "unbridge: $(cat "$t/unbridge.log")"
[ "$(ls "$g/configs/c.1" | tr '\n' ' ')" = "acm.usb0 ecm.usb0 " ] || fail "unbridge: network back, FunctionFS gone: $(ls "$g/configs/c.1")"
[ ! -e "$g/functions/ffs.arlink" ] || fail "unbridge: FunctionFS function removed"
[ "$(cat "$g/idProduct")" = 0x0104 ] && [ "$(cat "$g/strings/0x409/product")" = "P1 Air development network" ] || fail "unbridge: own identity"
[ "$(cat "$g/UDC")" = 8000000.usb ] || fail "unbridge: bound"
[ "$(cat "$t/calls")" = radio-start ] || fail "unbridge: radio-start ran: $(cat "$t/calls")"
[ "$("$bin" mode)" = normal ] || fail "unbridge: normal mode"
[ ! -e "$t/run/gadget.saved" ] || fail "unbridge: saved set used up"

# Shutdown in bridge mode: the bridge's USB set undone, no radio-start, no
# reboot of its own (the unit is shutting down already). In normal mode: nothing.
: > "$t/calls"
"$bin" shutdown || fail "shutdown in normal mode is nothing to do"
[ ! -s "$t/calls" ] || fail "shutdown in normal mode ran something"
rm "$g/configs/c.1/ecm.usb0"; mkdir -p "$g/functions/ffs.arlink"
ln -s "$g/functions/ffs.arlink" "$g/configs/c.1/ffs.arlink"
printf 'f ecm.usb0\n' > "$t/run/gadget.saved"; printf 'bridge\n' > "$t/run/mode"
"$bin" shutdown > "$t/shutdown.log" 2>&1 || fail "shutdown: $(cat "$t/shutdown.log")"
[ "$(ls "$g/configs/c.1" | tr '\n' ' ')" = "acm.usb0 ecm.usb0 " ] || fail "shutdown: USB set back: $(ls "$g/configs/c.1")"
[ ! -s "$t/calls" ] || fail "shutdown: no radio-start, no reboot: $(cat "$t/calls")"
[ "$("$bin" mode)" = normal ] || fail "shutdown: normal mode"

# No radio-start hook, or one that fails: a reboot instead.
printf 'f ecm.usb0\n' > "$t/run/gadget.saved"; printf 'bridge\n' > "$t/run/mode"; : > "$t/calls"
rm "$t/libexec/radio-start"
"$bin" unbridge > "$t/unbridge.log" 2>&1
[ "$(cat "$t/calls")" = reboot ] || fail "unbridge without radio-start reboots: $(cat "$t/calls")"
# Nothing saved (no bridge ran): a reboot too.
: > "$t/calls"; rm -f "$t/run/gadget.saved"
"$bin" unbridge > "$t/unbridge.log" 2>&1
[ "$(cat "$t/calls")" = reboot ] || fail "unbridge with nothing saved reboots"
echo ok
