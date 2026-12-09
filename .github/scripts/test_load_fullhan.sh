#!/bin/sh
# load_fullhan (FH885xV200/V210): where it puts the media pool.
#
# vmm.ko's mmz has to start where the kernel's memory (mem=) ends and stop a
# megabyte short of the end of the DDR, which holds the ARC625's firmware.
# Every V200/V210 camera runs this script, on 64 MB and 128 MB chips, booted
# by OpenIPC's U-Boot (mem=32M) or with a vendor environment left behind
# (mem=36M), so each of those is a case below. Where the pool would come out
# under 32M on a 64 MB chip, the script lowers mem= in U-Boot's bootargs and
# reboots, once: the environment is a file here, and reboot a function. A
# vendor environment's mem=${osmem} has that variable lowered instead, and a
# chip that reports no DDR size is taken as the smallest, 64 MB.
#
# Runs the real script under busybox sh, as on the camera, from a wrapper that
# defines insmod, logger and the GPIO writes away as shell functions -- busybox
# sh runs its own applets ahead of anything on PATH, but not ahead of
# functions. /proc/cmdline and /proc/driver/chip come from
# LOAD_FULLHAN_CMDLINE and LOAD_FULLHAN_CHIP; SCRIPT_UNDER_TEST runs another copy
# of the script, such as the comment-stripped one that ships.

set -eu

if ! command -v busybox >/dev/null 2>&1; then
	echo "FAIL busybox is needed: it is the shell the camera runs"
	exit 1
fi

script=${SCRIPT_UNDER_TEST:-$(pwd)/general/package/fullhan-osdrv-fh8852v200/files/script/load_fullhan}
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=$((fail + 1)); }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cat >"$work/wrapper" <<'EOF'
insmod() { echo "insmod $*" >>"$CALLS"; }
logger() { echo "logger $*" >>"$CALLS"; }
set_gpio() { :; }
cd() { :; }
reboot() { echo "reboot" >>"$CALLS"; [ -z "${REBOOT_FAILS:-}" ]; }
bootcount-clear() { echo "bootcount-clear" >>"$CALLS"; }
fw_printenv() {
	[ "$1" = -n ] && [ -f "$ENVF" ] || return 1
	sed -n "s/^$2=//p" "$ENVF" | grep . || return 1
}
fw_setenv() {
	[ -f "$ENVF" ] && [ -z "${ENV_RO:-}" ] || return 1
	grep -v "^$1=" "$ENVF" >"$ENVF.new"; echo "$1=$2" >>"$ENVF.new"
	mv "$ENVF.new" "$ENVF"
}
# the script defines set_gpio itself; run it with that definition replaced
sed 's/^set_gpio()$/real_set_gpio()/' "$SCRIPT" >"$WORK/script"
. "$WORK/script"
EOF

# run CMDLINE CHIP-FILE-CONTENT [BOOTARGS [NAME=VALUE]]: no BOOTARGS, no
# environment; NAME=VALUE is one more variable in it
run() {
	printf '%s\n' "$1" >"$work/cmdline"
	if [ $# -ge 3 ]; then printf 'bootargs=%s\n' "$3" >"$work/env"; else rm -f "$work/env"; fi
	if [ $# -ge 4 ]; then printf '%s\n' "$4" >>"$work/env"; fi
	if [ -n "$2" ]; then printf '%b' "$2" >"$work/chip"; else rm -f "$work/chip"; fi
	: >"$work/calls"
	rc=0
	(SCRIPT="$script" CALLS="$work/calls" WORK="$work" ENVF="$work/env" \
		LOAD_FULLHAN_CMDLINE="$work/cmdline" LOAD_FULLHAN_CHIP="$work/chip" \
		busybox sh "$work/wrapper" >"$work/out" 2>&1) || rc=$?
}

pool() {
	if grep -qxF "insmod vmm.ko mmz=anonymous,0,$1 anony=1" "$work/calls"; then
		ok "$2"
	else
		bad "$2 -- want $1, got: $(grep vmm "$work/calls" | tr '\n' ';')"
	fi
	if [ "$rc" = 0 ] && grep -q '^insmod jpeg.ko' "$work/calls"; then :; else
		bad "$2 -- the script did not run to its end (exit $rc): $(tail -3 "$work/out" | tr '\n' ';')"
	fi
}
logged() {
	if grep -q "^logger .*$1" "$work/calls"; then ok "$2"; else bad "$2 -- no log matching '$1'"; fi
}
rebooted() {
	if [ "$rc" = 0 ] && grep -qx reboot "$work/calls" && ! grep -q '^insmod' "$work/calls"; then
		ok "$1"
	else
		bad "$1 -- exit $rc, calls: $(tr '\n' ';' <"$work/calls")"
	fi
}
bootargs() { envvar bootargs "$@"; }
envvar() {
	got=$(sed -n "s/^$1=//p" "$work/env")
	if [ "$got" = "$2" ]; then ok "$3"; else bad "$3 -- $1 '$got', want '$2'"; fi
}
not_rebooted() {
	if grep -qx reboot "$work/calls"; then bad "$1 -- rebooted"; else ok "$1"; fi
}
quiet() {
	if grep -q '^logger' "$work/calls"; then bad "$1 -- logged: $(grep '^logger' "$work/calls" | tr '\n' ';')"; else ok "$1"; fi
}

chip() { printf 'chip_name\t: %s\nddr_size\t: %sMbit\nplat_id\t\t: 0x19112201\npkg_id\t\t: 0x7850b\n' "$1" "$2"; }
boot='console=ttyS0,115200 panic=20 root=/dev/mtdblock3 rootfstype=squashfs init=/init mtdparts=sfc:256k(boot)'

echo "=== OpenIPC U-Boot, mem=32M ==="

run "mem=32M $boot" "$(chip FH8852V200 512)" "mem=32M $boot"
rebooted "64 MB: mem= lowered and the camera rebooted, before any module"
bootargs "mem=31M $boot" "... to mem=31M, the rest of the bootargs as they were"
logged "mem=32M -> mem=31M" "... and says so"

if [ "$(grep -v '^logger' "$work/calls" | tr '\n' ' ')" = "bootcount-clear reboot " ]; then
	ok "... the boot counter cleared first: a planned reboot is not a failed boot"
else
	bad "... the boot counter not cleared before the reboot: $(tr '\n' ';' <"$work/calls")"
fi

REBOOT_FAILS=1 run "mem=32M $boot" "$(chip FH8852V200 512)" "mem=32M $boot"
pool "0xA2000000,31M" "64 MB, the reboot fails: the modules load, with a pool that fits mem=32M"
logged "the reboot failed" "... and says so"

run "mem=31M $boot" "$(chip FH8852V200 512)" "mem=31M $boot"
pool "0xA1F00000,32M" "64 MB after that reboot: 32M, a megabyte short of the ARC"
quiet "... and says nothing"
not_rebooted "... and is not rebooted again"

run "mem=32M $boot" "$(chip FH8852V200 512)" "mem=31M $boot"
pool "0xA2000000,31M" "64 MB, bootargs already lowered but not what booted: no second reboot"
not_rebooted "... none"
logged "boot with mem=31M" "... and says what to boot with"

run "mem=32M $boot" "$(chip FH8852V200 512)"
pool "0xA2000000,31M" "64 MB, no U-Boot environment: the pool stays clear of the ARC"
logged "boot with mem=31M" "... and says what to boot with"

ENV_RO=1 run "mem=32M $boot" "$(chip FH8852V200 512)" "mem=32M $boot"
pool "0xA2000000,31M" "64 MB, an environment that cannot be written: no reboot"
not_rebooted "... none"

run "$boot mem=32M" "$(chip FH8852V200 512)" "$boot mem=32M"
rebooted "64 MB, mem= last in the bootargs: lowered too"
bootargs "$boot mem=31M" "... in place"

run "mem=32m $boot" "$(chip FH8852V200 512)" "mem=32m $boot"
rebooted "64 MB, mem=32m (a lower-case m, as the kernel takes it): lowered too"
bootargs "mem=31m $boot" "... its unit kept"

run "mem=36M@0 $boot" "$(chip FH8852V200 512)" "mem=36M@0 $boot"
rebooted "64 MB, mem=36M@0: lowered too"
bootargs "mem=31M@0 $boot" "... its address kept"

run "mem=32M@0xA0000000 $boot" "$(chip FH8852V200 512)" "mem=32M@0xA0000000 $boot"
rebooted "64 MB, mem=32M at the DDR's own address: lowered too"
bootargs "mem=31M@0xA0000000 $boot" "... its address kept"

run "mem=32M $boot" "$(chip FH8852V200 512)" "mem=32M mem=32M $boot"
pool "0xA2000000,31M" "bootargs with two such mem=: none rewritten"
not_rebooted "... no reboot"

run "mem=32M $boot" "$(chip FH8852V200 512)" "mem=320M $boot"
pool "0xA2000000,31M" "bootargs whose mem= only starts like this one: left alone"
not_rebooted "... no reboot"

run "mem=32M $boot" "$(chip FH8856V200 1024)" "mem=32M $boot"
pool "0xA2000000,64M" "128 MB: 64M, the largest pool seen streaming there"
quiet "... and says nothing"
not_rebooted "... nor reboots"

run "mem=64M $boot" "$(chip FH8856V200 1024)" "mem=64M $boot"
pool "0xA4000000,63M" "128 MB, mem=64M: 63M, a megabyte short of the ARC"
not_rebooted "... no reboot: 63M is room enough"

run "$boot mem=32M" "$(chip FH8856V200 1024)"
pool "0xA2000000,64M" "mem= as the last argument"

echo "=== a vendor environment left behind, mem=36M ==="

run "mem=36M $boot" "$(chip FH8856V200 1024)"
pool "0xA2400000,64M" "128 MB: the pool starts above the kernel, not 4 MB inside it"

run "mem=36M@0 $boot" "$(chip FH8856V200 1024)"
pool "0xA2400000,64M" "mem=36M@0: the same"

run "mem=36M@0xA0000000 $boot" "$(chip FH8856V200 1024)"
pool "0xA2400000,64M" "mem=36M at the DDR's own address: the same"

run "mem=36M $boot" "$(chip FH8852V200 512)"
pool "0xA2400000,27M" "64 MB, no environment: the pool starts above the kernel"
logged "the ISP or snapshots may not start" "... and says the pool is small"

run "mem=36M $boot" "$(chip FH8852V200 512)" "mem=36M $boot"
rebooted "64 MB with that environment: mem= lowered and rebooted"
bootargs "mem=31M $boot" "... to mem=31M"

echo "=== a vendor environment that takes mem= from a variable ==="

# As fw_printenv returns a stored one: the $ escaped, for U-Boot to expand at
# boot (the F1602-D2's, OpenIPC/majestic#412).
uboot='mem=\${osmem} console=ttyS0,115200 panic=20 root=/dev/mtdblock3'
bare='mem=${osmem} console=ttyS0,115200 panic=20 root=/dev/mtdblock3'

run "mem=32M $boot" "$(chip FH8852V200 512)" "$uboot" "osmem=32M"
rebooted "64 MB, bootargs mem=\${osmem}: the variable lowered and the camera rebooted"
envvar osmem "31M" "... to 31M"
bootargs "$uboot" "... the bootargs as they were"
logged "mem=32M -> mem=31M in U-Boot's osmem" "... and says where"

run "mem=31M $boot" "$(chip FH8852V200 512)" "$uboot" "osmem=31M"
pool "0xA1F00000,32M" "after that reboot: 32M, a megabyte short of the ARC"
not_rebooted "... and is not rebooted again"

run "mem=32M $boot" "$(chip FH8852V200 512)" "$bare" "osmem=32M"
rebooted "the same with the \$ unescaped: lowered too"
envvar osmem "31M" "... to 31M"
bootargs "$bare" "... the bootargs as they were"

run "mem=32M $boot" "$(chip FH8852V200 512)" "$uboot" "osmem=36M"
pool "0xA2000000,31M" "a variable that is not what booted: left alone"
not_rebooted "... no reboot"

run "mem=32M $boot" "$(chip FH8852V200 512)" "$uboot"
pool "0xA2000000,31M" "a variable that is not set: left alone"
not_rebooted "... no reboot"

echo "=== a chip that does not report its DDR size: 64 MB ==="

run "mem=32M $boot" "$(chip UNKNOWN 0)" "$uboot" "osmem=32M"
rebooted "the Tuya F1602-D2 (ddr_size 0, mem=\${osmem}): lowered and rebooted"
envvar osmem "31M" "... to 31M"
logged "reports no DDR size (0): taken as 64 MB" "... and says what it took the DDR to be"

run "mem=31M $boot" "$(chip UNKNOWN 0)" "$uboot" "osmem=31M"
pool "0xA1F00000,32M" "... and after that reboot, 32M below the ARC"
not_rebooted "... no second reboot"

run "mem=32M $boot" "$(chip UNKNOWN 0)"
pool "0xA2000000,31M" "ddr_size 0, no environment: the pool stays clear of a 64 MB chip's ARC"

run "mem=32M $boot" ""
pool "0xA2000000,31M" "no /proc/driver/chip: the same"
logged "reports no DDR size (none)" "... and says so"

run "mem=32M $boot" "$(chip FH8856V200 768)"
pool "0xA2000000,31M" "a DDR size no such chip has: the same"

run "mem=64M $boot" "$(chip UNKNOWN 0)"
pool "0xA2000000,32M" "ddr_size 0 with mem=64M: the fixed layout, as before"

echo "=== nothing to go on: the fixed layout ==="

run "$boot" "$(chip FH8856V200 1024)"
pool "0xA2000000,32M" "no mem= on the command line"
logged "media pool left at" "... and says so"

run "mem=128M $boot" "$(chip FH8856V200 1024)"
pool "0xA2000000,32M" "mem= covering the whole DDR"

run "mem=32m $boot" "$(chip FH8856V200 1024)"
pool "0xA2000000,64M" "mem= with a lower-case m, as the kernel takes it"

run "mem=33554432 $boot" "$(chip FH8856V200 1024)"
pool "0xA2000000,32M" "mem= not in megabytes"

run "mem=36M@0x80000000 $boot" "$(chip FH8856V200 1024)"
pool "0xA2000000,32M" "mem= somewhere other than the DDR's start"
logged "media pool left at" "... and says so"

run "mem=32M mem=16M@0xA4000000 $boot" "$(chip FH8856V200 1024)"
pool "0xA2000000,32M" "two mem= (a second bank)"

run "mymem=64M $boot" "$(chip FH8856V200 1024)"
pool "0xA2000000,32M" "an argument that only ends in mem="

if [ "$fail" -ne 0 ]; then
	echo "$fail check(s) failed"
	exit 1
fi
echo "all load_fullhan checks passed"
