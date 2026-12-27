#!/bin/sh
# The Ascent GT Pro's radio-stop against stand-ins for its files and tools:
# what it refuses before it touches anything, and the serial port it needs.
set -eu
cd "$(dirname "$0")/.."
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
G=$t/sys/kernel/config/usb_gadget/fpvos
sed -e "s#/tmp/air-radio#$t/air-radio#g" -e "s#/run/update-mode#$t/update-mode#g" \
	-e "s#/sys/kernel/config#$t/sys/kernel/config#g" -e "s#/proc/modules#$t/modules#g" \
	boards/ascent-gt-pro/radio-stop > "$t/radio-stop"
grep -q "$t/air-radio" "$t/radio-stop" && grep -q "$t/modules" "$t/radio-stop" || fail "the hook's paths changed: update this test"
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$t/bin/$1"; chmod +x "$t/bin/$1"; }
fresh() {
	rm -rf "$t/bin" "$t/sys" "$t/air-radio" "$t/update-mode" "$t/calls" "$t/refused"
	mkdir -p "$t/bin" "$G/configs/c.1" "$G/functions/acm.gs0" "$G/functions/ncm.usb0"
	: > "$t/calls"; : > "$t/modules"
	stub insmod "echo \"insmod \$*\" >> $t/calls"
	stub pidof 'exit 1'
	stub usb-up "echo \"usb-up \$*\" >> $t/calls; rm -f $G/configs/c.1/ncm.usb0; ln -s $G/functions/acm.gs0 $G/configs/c.1/acm.gs0"
}
run() { st=0; PATH=$t/bin:$PATH FPVOS_USB_REFUSED=$t/refused sh "$t/radio-stop" 2> "$t/err" || st=$?; }
serial() { ln -s "$G/functions/acm.gs0" "$G/configs/c.1/acm.gs0"; }
net() { ln -s "$G/functions/ncm.usb0" "$G/configs/c.1/ncm.usb0"; }
radio() { printf 'radio_dir=/tmp/o8030\nradio_fw=open8030.img\nradio_cfg=bb_config_sky.json\n' > "$t/air-radio"; }

# No radio at this boot (USB power alone): refused, nothing touched.
fresh; serial; run
[ "$st" = 1 ] && [ ! -s "$t/calls" ] || fail "no radio: refused before anything ($st): $(cat "$t/calls")"
[ "$(cat "$t/refused")" = "the radio did not start at this boot: it takes a battery" ] || fail "no radio: the reason: $(cat "$t/refused")"
[ "$(wc -c < "$t/refused")" -le 64 ] || fail "the reason fits the updater's reply"
# The update system has no radio to give.
fresh; serial; radio; : > "$t/update-mode"; run
[ "$st" = 1 ] && [ ! -s "$t/calls" ] && [ "$(cat "$t/refused")" = "no bridge mode in the update system" ] || fail "update system: refused"
# From the serial port: FunctionFS loaded, the gadget left alone.
fresh; serial; radio; run
[ "$st" = 0 ] || fail "serial port up: $(cat "$t/err")"
[ "$(cat "$t/calls")" = "insmod /usrdata/fpv/air/usb/usb_f_fs.ko" ] || fail "serial port up: $(cat "$t/calls")"
[ ! -e "$t/refused" ] || fail "no reason when it goes ahead"
# FunctionFS there already: not loaded twice.
fresh; serial; radio; echo "usb_f_fs 40960 0 - Live 0x0" > "$t/modules"; run
[ "$st" = 0 ] && [ ! -s "$t/calls" ] || fail "module loaded already: $(cat "$t/calls")"
# From the network: usb-up brings the serial port first.
fresh; net; radio; run
[ "$st" = 0 ] && grep -qx "usb-up serial" "$t/calls" && [ -L "$G/configs/c.1/acm.gs0" ] || fail "network up: $(cat "$t/calls") $(cat "$t/err")"
# No serial port comes: refused.
fresh; net; radio; stub usb-up "echo \"usb-up \$*\" >> $t/calls"; stub sleep 'exit 0'; run
[ "$st" = 1 ] && [ "$(cat "$t/refused")" = "no serial port on USB" ] || fail "no serial port: refused ($st)"
echo ok
