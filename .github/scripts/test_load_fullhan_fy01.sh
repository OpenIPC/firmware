#!/bin/sh
# load_fullhan (FY01): where it puts the media pool, and that it loads the
# modules in the SDK's order.
#
# The pool runs from the end of the kernel's memory (mem=) to the ramoops area
# U-Boot names in the bootargs, or to 256 MB when it names none. The last
# 36 KiB of the DDR hold ramoops and U-Boot's boot counter: a pool over them
# would lose both.

set -eu

if ! command -v busybox >/dev/null 2>&1; then
	echo "FAIL busybox is needed: it is the shell the recorder runs"
	exit 1
fi

script=${SCRIPT_UNDER_TEST:-$(pwd)/general/package/fullhan-osdrv-fy01/files/script/load_fullhan}
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=$((fail + 1)); }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cat >"$work/wrapper" <<'EOF'
insmod() {
	echo "$*" | sed 's|^/lib/modules/[^ ]*/fullhan/[^ /]*/||' >>"$CALLS"
	case "$1" in */"${BROKEN:-none}".ko) return 1 ;; esac
}
. "$SCRIPT"
EOF

# run CMDLINE [BROKEN-MODULE]
run() {
	printf '%s\n' "$1" >"$work/cmdline"
	: >"$work/calls"
	rc=0
	SCRIPT=$script CALLS=$work/calls BROKEN=${2:-} LOAD_FULLHAN_CMDLINE=$work/cmdline \
		busybox sh "$work/wrapper" -i >"$work/out" 2>&1 || rc=$?
}

pool() {
	if [ "$rc" = 0 ] && grep -qxF "mmz.ko mmz=anonymous,0,$1 anony=1" "$work/calls"; then
		ok "$2"
	else
		bad "$2 -- want $1, exit $rc, got: $(head -1 "$work/calls") $(cat "$work/out")"
	fi
}
refused() {
	if [ "$rc" != 0 ] && [ ! -s "$work/calls" ]; then ok "$1"; else bad "$1 -- exit $rc"; fi
}

tail="console=ttyS0,115200 root=/dev/mtdblock3"

run "mem=128M $tail bootcount=0x9ffff000 ramoops.mem_address=0x9fff7000 ramoops.mem_size=0x8000"
pool 0x88000000,393180K "512 MB: from 128 MB to ramoops"

order="mmz fy_media fybase sys viu vpu vou fyfb vppu jpeg vdu bgm_cv bgm veu i2s acw"
got=$(sed 's/\.ko.*//' "$work/calls" | tr '\n' ' ')
if [ "$got" = "$order " ]; then ok "the SDK's order"; else bad "order: $got"; fi

run "mem=128M $tail bootcount=0x8ffff000 ramoops.mem_address=0x8fff7000 ramoops.mem_size=0x8000"
pool 0x88000000,131036K "256 MB: from 128 MB to ramoops"

run "mem=128M $tail"
pool 0x88000000,131072K "no ramoops: to 256 MB"

run "mem=64M $tail ramoops.mem_address=0x8FFF7000"
pool 0x84000000,196572K "mem=64M, and an address in capitals"

run "$tail ramoops.mem_address=0x9fff7000"
refused "no mem=: nothing is loaded"

run "mem=256M $tail"
refused "no room above mem=: nothing is loaded"

run "mem=128M $tail" mmz
if [ "$rc" != 0 ] && [ "$(wc -l <"$work/calls")" = 1 ]; then
	ok "no pool: the rest is not loaded"
else
	bad "no pool: exit $rc, calls: $(tr '\n' ';' <"$work/calls")"
fi

for broken in viu vou acw; do
	run "mem=128M $tail" $broken
	if [ "$rc" != 0 ] && [ "$(wc -l <"$work/calls")" = 16 ] &&
	   grep -q "$broken.ko did not load" "$work/out"; then
		ok "$broken fails: the others are loaded, and it is an error"
	else
		bad "$broken fails: exit $rc, $(wc -l <"$work/calls") calls"
	fi
done

[ "$fail" = 0 ] || { echo "$fail failed"; exit 1; }
