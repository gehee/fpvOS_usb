#!/bin/sh
# Every board in boards/: settings that load, the four hooks, and the heat
# guard's two parts (a limit and a temperature hook). $1: a host build of
# fpvos-usb.
set -eu
bin=$(realpath "$1")
cd "$(dirname "$0")/.."
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
n=0
for b in boards/*/; do
	b=${b%/}
	id=${b#boards/}
	for h in radio-stop chip-load radio-start temperature; do
		[ -f "$b/$h" ] && [ -x "$b/$h" ] || fail "$id: no $h hook"
		sh -n "$b/$h" || fail "$id: $h does not parse"
	done
	grep -qx "BOARD=$id" "$b/fpvos-usb.conf" || fail "$id: its settings name another board"
	limit=$(sed -n 's/^HEAT_LIMIT_C=//p' "$b/fpvos-usb.conf")
	[ -n "$limit" ] && [ "$limit" -ge 60 ] && [ "$limit" -le 110 ] || fail "$id: HEAT_LIMIT_C '$limit'"
	# The settings as the program reads them, with a hook that gives a reading.
	mkdir -p "$t/$id"
	printf '#!/bin/sh\necho 55.0\n' > "$t/$id/temperature"
	chmod +x "$t/$id/temperature"
	out=$(FPVOS_USB_CONF=$b/fpvos-usb.conf FPVOS_USB_LIBEXEC=$t/$id FPVOS_USB_RUN=$t/$id/run "$bin" temperature) ||
		fail "$id: its settings do not load"
	[ "$out" = "55.0 C, bridge mode ends at $limit C" ] || fail "$id: $out"
	n=$((n + 1))
done
[ "$n" -ge 8 ] || fail "only $n boards"
echo "ok ($n boards)"
