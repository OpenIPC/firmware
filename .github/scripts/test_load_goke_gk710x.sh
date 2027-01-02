#!/bin/sh
# load_goke (gk710x family): which sensor it binds at boot.
#
# Runs the real script the way S70vendor does (load_goke -i) under busybox
# sh, as on the camera. insmod, mknod, fw_printenv and ipcinfo are shell
# functions defined by a wrapper that sources the script -- busybox sh runs
# its own applets ahead of anything on PATH, but not ahead of functions -- so
# every module load is recorded and the U-Boot env and the sensor ipctool
# detects are whatever a case says. The module, sensor-table and /tmp
# directories are the script's LOAD_GOKE_* seams.

set -eu

if ! command -v busybox >/dev/null 2>&1; then
	echo "FAIL busybox is needed: it is the shell the camera runs"
	exit 1
fi

script=$(pwd)/general/package/goke-osdrv-gk710x/files/script/load_goke
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=$((fail + 1)); }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cat >"$work/wrapper" <<'EOF'
insmod() { echo "insmod $*" >>"$CALLS"; }
mknod() { :; }
fw_printenv() { [ "$1" = -n ] && shift; sed -n "s/^$1=//p" "$ENV_FILE" | grep . || return 1; }
ipcinfo() { echo "ipcinfo $*" >>"$CALLS"; [ -n "$DETECTED" ] && echo "$DETECTED"; }
sensordetect() { echo "sensordetect" >>"$CALLS"; }
set -- -i
. "$SCRIPT"
EOF

# run ENV DETECTED TABLES EXTENSIONS: the exit status of load_goke -i; the
# calls it made are in $work/calls, its output in $work/out
run() {
	rm -rf "$work/mod" "$work/sensors" "$work/tmp"
	mkdir -p "$work/mod" "$work/sensors" "$work/tmp"
	printf '%s\n' "$1" | tr ' ' '\n' >"$work/env"
	for t in $3; do : >"$work/sensors/${t}_hw.bin"; done
	for e in $4; do : >"$work/mod/${e}_ex.ko"; done
	[ -z "${KEY-}" ] || echo "$KEY" >"$work/mod/fw_key"
	: >"$work/calls"
	rc=0
	(PATH="$PATH" SCRIPT="$script" CALLS="$work/calls" ENV_FILE="$work/env" \
		DETECTED="$2" LOAD_GOKE_MODULES="$work/mod" \
		LOAD_GOKE_SENSORS="$work/sensors" LOAD_GOKE_TMP="$work/tmp" \
		busybox sh "$work/wrapper" >"$work/out" 2>&1) || rc=$?
	echo "$rc"
}

bound() { readlink "$work/tmp/sensor_hw.bin" 2>/dev/null | sed 's|.*/||; s|_hw\.bin$||'; }

# The env names an installed sensor: bound by name, ipctool not asked.
rc=$(run "sensor=jxf37" "" "jxf37" "")
[ "$rc" = 0 ] && [ "$(bound)" = jxf37 ] && ok "env sensor=jxf37 is bound" ||
	bad "env sensor=jxf37 -- rc $rc, bound '$(bound)': $(cat "$work/out")"
grep -q '^ipcinfo' "$work/calls" && bad "ipctool asked although the env named the sensor" ||
	ok "ipctool not asked when the env names the sensor"
grep -q 'insmod sensor.ko' "$work/calls" && grep -q 'insmod media.ko' "$work/calls" &&
	ok "media and sensor modules loaded" || bad "modules -- $(tr '\n' ';' <"$work/calls")"

grep -qx 'insmod hal.ko' "$work/calls" && ok "the vendor's hal.ko gets no key" ||
	bad "hal.ko without a key -- $(tr '\n' ';' <"$work/calls")"

# goke-opensdk's hal.ko: the key the image carries goes with it.
KEY=0123456789abcdef
rc=$(run "sensor=jxf37" "" "jxf37" "")
KEY=
[ "$rc" = 0 ] && grep -qx 'insmod hal.ko fw_key=0123456789abcdef' "$work/calls" &&
	ok "hal.ko gets the firmware key of the image" ||
	bad "hal.ko with a key -- rc $rc: $(tr '\n' ';' <"$work/calls")"

# No env: the sensor ipctool finds on the bus is bound.
rc=$(run "" "jxf37" "jxf37" "")
[ "$rc" = 0 ] && [ "$(bound)" = jxf37 ] && ok "no env: the detected jxf37 is bound" ||
	bad "no env, detected jxf37 -- rc $rc, bound '$(bound)': $(cat "$work/out")"

# The env names a sensor without tables: detection decides instead.
rc=$(run "sensor=sc1135" "jxf37" "jxf37" "")
[ "$rc" = 0 ] && [ "$(bound)" = jxf37 ] && ok "env sensor without tables: detection binds jxf37" ||
	bad "env sc1135 without tables -- rc $rc, bound '$(bound)': $(cat "$work/out")"

# Nothing usable: no guess, a failure that says how to set it.
rc=$(run "" "imx307" "jxf37" "")
[ "$rc" != 0 ] && [ -z "$(bound)" ] && ok "undetectable sensor: nothing bound, load_goke fails" ||
	bad "detected imx307 without tables -- rc $rc, bound '$(bound)'"
grep -q 'fw_setenv sensor' "$work/out" && grep -q 'jxf37' "$work/out" &&
	ok "the failure names fw_setenv and the installed tables" ||
	bad "failure message -- $(cat "$work/out")"
grep -q '^sensordetect' "$work/calls" && bad "the unshipped sensordetect was run" ||
	ok "sensordetect not run"
rc=$(run "" "" "jxf37" "")
[ "$rc" != 0 ] && [ -z "$(bound)" ] && ok "nothing detected: nothing bound" ||
	bad "nothing detected -- rc $rc, bound '$(bound)'"

# A sensor with an extension module: the link resolves and it is loaded.
rc=$(run "sensor=gc1034" "" "gc1034" "gc1034")
if [ "$rc" = 0 ] && [ -e "$work/tmp/sensor_ex.ko" ] &&
	grep -q "insmod $work/tmp/sensor_ex.ko" "$work/calls"; then
	ok "gc1034_ex.ko is linked where it is and loaded"
else
	bad "gc1034 extension -- rc $rc, link '$(readlink "$work/tmp/sensor_ex.ko" || true)': $(tr '\n' ';' <"$work/calls")"
fi

if [ "$fail" -ne 0 ]; then
	echo "$fail load_goke (gk710x) check(s) failed."
	exit 1
fi
echo
echo "All load_goke (gk710x) checks passed."
