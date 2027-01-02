#!/bin/sh
# load_novatek (NT98562/NT98566): what it does to the U-Boot environment.
#
# The vendor U-Boot lays memory out from osmem and the kernel takes mem= from
# bootargs; load_novatek keeps the two from disagreeing (check_mem, #2657) and
# moves a 128 MB board from the old osmem=32M to 48M once (set_default_osmem,
# #2107). Both write the environment of a camera nobody is watching, so every
# case that must NOT write is tested as carefully as the ones that must.
#
# Runs the real script the way S70vendor does at boot, under busybox sh as on
# the camera, from a wrapper that defines insmod, devmem, fw_printenv,
# fw_setenv, ipcinfo and logger as shell functions -- busybox sh runs its own
# applets ahead of anything on PATH, but not ahead of functions -- so every
# module load and environment write is recorded. The device tree and the
# kernel command line come from LOAD_NOVATEK_DT and LOAD_NOVATEK_CMDLINE.

set -eu

if ! command -v busybox >/dev/null 2>&1; then
	echo "FAIL busybox is needed: it is the shell the camera runs"
	exit 1
fi

script=$(pwd)/general/package/novatek-osdrv-nt9856x/files/script/load_novatek
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=$((fail + 1)); }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cat >"$work/wrapper" <<'EOF'
insmod() { echo "insmod $*" >>"$CALLS"; }
# The sensor clock's gate, source and divider registers hold what is written
# to them, in files under $REGS; every write to them is recorded.
devmem() {
	[ -f "${REGS:-/nonexistent}/$1" ] || return 0
	if [ $# = 3 ]; then
		printf '0x%08x\n' "$(($3))" >"$REGS/$1"
		echo "devmem $1 $(cat "$REGS/$1")" >>"$CALLS"
	else
		cat "$REGS/$1"
	fi
}
logger() { :; }
# With a fake pinmux node, ipcinfo records the last pinmux command written
# before it ran, and finds an IMX415 only once I2C_1 is on its pads -- or,
# with LATE set, only once the vendor modules are in and I2C_1 is routed.
ipcinfo() {
	if [ -n "${GPIO:-}" ]; then
		# The fallback: a sensor that answers only out of reset, or never.
		[ -z "${DEAD:-}" ] && [ "$(cat "$GPIO/gpio65/value")" = 1 ] && echo imx415
		:
	elif [ -n "${PINMUX:-}" ]; then
		echo "ipcinfo after: $(cat "$PINMUX/pinmux_set" 2>/dev/null)" >>"$CALLS"
		if [ -n "${LATE:-}" ]; then
			grep -q '^insmod hdal/kwrap.ko' "$CALLS" &&
				[ "$(cat "$PINMUX/pinmux_set" 2>/dev/null)" = "i2c 0x1" ] && echo imx415
		else
			[ "$(cat "$PINMUX/pinmux_set" 2>/dev/null)" = "i2c 0x1" ] && echo imx415
		fi
	else
		echo sc501ai
	fi
}
fw_printenv() { [ "$1" = -n ] && shift; sed -n "s/^$1=//p" "$ENV_FILE" | grep . || return 1; }
fw_setenv() {
	if [ "$1" = --script ]; then
		echo "fw_setenv --script" >>"$CALLS"
		sed 's/^/batch /' "$2" >>"$CALLS"
	else
		echo "fw_setenv $*" >>"$CALLS"
	fi
}
export SENSOR=${TEST_SENSOR:-sc501ai}
[ -n "${PINMUX:-}" ] && SENSOR=
set -- -i
. "$SCRIPT"
EOF

# A one-address, one-size reg property: 8 big-endian bytes, base 0.
reg() {
	mkdir -p "$(dirname "$1")"
	size=$(( $2 << 20 ))
	printf "\\000\\000\\000\\000\\$(printf %03o $(( (size >> 24) & 255 )))\\$(printf %03o $(( (size >> 16) & 255 )))\\$(printf %03o $(( (size >> 8) & 255 )))\\$(printf %03o $(( size & 255 )))" >"$1"
}

# run DRAM_MB DT_MEM_MB CMDLINE then the environment, one key=value per
# argument; every call is left in $work/calls
run() {
	rm -rf "$work/dt"
	reg "$work/dt/nvt_memory_cfg/dram/reg" "$1"
	reg "$work/dt/memory/reg" "$2"
	printf '%s\n' "$3" >"$work/cmdline"
	shift 3
	: >"$work/env"
	for kv in "$@"; do
		printf '%s\n' "$kv" >>"$work/env"
	done
	: >"$work/calls"
	rc=0
	(cd "$work" && TEST_SENSOR="${TEST_SENSOR:-}" SCRIPT="$script" CALLS="$work/calls" ENV_FILE="$work/env" \
		LOAD_NOVATEK_DT="$work/dt" LOAD_NOVATEK_CMDLINE="$work/cmdline" \
		PINMUX="${PINMUX:-}" LATE="${LATE:-}" LOAD_NOVATEK_PINMUX="${PINMUX:-}" LOAD_NOVATEK_SENSORS="$work/sensors" \
		GPIO="${GPIO:-}" DEAD="${DEAD:-}" REGS="${REGS:-}" LOAD_NOVATEK_GPIO="${GPIO:-/nonexistent}" \
		busybox sh "$work/wrapper" >"$work/out" 2>&1) || rc=$?
}

# The script ran to its end (0), or stopped where it means to (check_mem's
# exit 1) -- so a no-write case cannot pass because the script died first.
exited() {
	if [ "$rc" = "$1" ]; then ok "$2"; else bad "$2 -- exit $rc, want $1: $(tail -3 "$work/out" | tr '\n' ';')"; fi
}

has() {
	if grep -qF -- "$1" "$work/calls"; then ok "$2"; else bad "$2 -- no '$1' in: $(tr '\n' ';' <"$work/calls")"; fi
}
lacks() {
	if grep -qF -- "$1" "$work/calls"; then bad "$2 -- found '$1' in: $(tr '\n' ';' <"$work/calls")"; else ok "$2"; fi
}
loaded() {
	if grep -q '^insmod nvt_sen_sc501ai.ko' "$work/calls"; then ok "$1"; else bad "$1 -- HDAL and the sensor were not loaded"; fi
}

lit='earlyprintk console=ttyS0,115200 mem=32M panic=20 root=/dev/mtdblock3 rootfstype=squashfs'
ph='earlyprintk console=ttyS0,115200 mem=${osmem} panic=20 root=/dev/mtdblock3 rootfstype=squashfs'

echo "=== sensors ==="

TEST_SENSOR=imx415
run 128 48 "$lit" "osmem=48M" "bootargs=$lit" "osmem_default=48M"
has "insmod nvt_sen_imx415.ko sen_cfg_path=/etc/sensors/sen_imx415.cfg" "imx415 loads its own driver and cfg"
lacks "Invalid sensor" "... and is not refused"
exited 0 "... and the script runs to its end"
TEST_SENSOR=sc430ai
run 128 48 "$lit" "osmem=48M" "bootargs=$lit" "osmem_default=48M"
has "insmod nvt_sen_sc430ai.ko sen_cfg_path=/etc/sensors/sen_sc430ai.cfg" "sc430ai loads its own driver and cfg"
lacks "Invalid sensor" "... and is not refused"
exited 0 "... and the script runs to its end"
TEST_SENSOR=sc223a
run 128 48 "$lit" "osmem=48M" "bootargs=$lit" "osmem_default=48M"
has "insmod nvt_sen_sc223a.ko sen_cfg_path=/etc/sensors/sen_sc223a.cfg" "sc223a loads its own driver and cfg"
lacks "Invalid sensor" "... and is not refused"
exited 0 "... and the script runs to its end"
TEST_SENSOR=sc2336
run 128 48 "$lit" "osmem=48M" "bootargs=$lit" "osmem_default=48M"
has "insmod nvt_sen_sc2336.ko sen_cfg_path=/etc/sensors/sen_sc2336.cfg" "sc2336 loads its own driver and cfg"
lacks "Invalid sensor" "... and is not refused"
exited 0 "... and the script runs to its end"
TEST_SENSOR=sc5336
run 128 48 "$lit" "osmem=48M" "bootargs=$lit" "osmem_default=48M"
has "insmod nvt_sen_sc5336p.ko sen_cfg_path=/etc/sensors/sen_sc5336p.cfg" "sc5336 (as ipcinfo names 0xce50) loads the SC5336P driver and cfg"
lacks "Invalid sensor" "... and is not refused"
exited 0 "... and the script runs to its end"
TEST_SENSOR=
run 128 48 "$lit" "osmem=48M" "bootargs=$lit" "osmem_default=48M"
has "insmod nvt_sen_sc501ai.ko sen_cfg_path=/etc/sensors/sen_sc501ai.cfg" "sc501ai is unchanged"
if grep '^insmod ' "$work/calls" | grep -A99 'nvt_isp.ko' | grep -q 'open_openipc_frame_ts.ko'; then
	ok "the frame timestamps load after the ISP"
else
	bad "the frame timestamps load after the ISP"
fi

echo "=== the 48M default on 128 MB boards ==="

run 128 32 "$lit" "osmem=32M" "bootargs=$lit"
has "fw_setenv --script" "osmem=32M on 128 MB: one batch write"
has "batch osmem 48M" "... osmem goes to 48M"
has "batch bootargs earlyprintk console=ttyS0,115200 mem=48M panic=20" "... and mem= with it, the rest of bootargs untouched"
has "batch osmem_default 48M" "... marked done"
exited 0 "... and the script runs to its end"
lacks "fw_setenv osmem" "... osmem is never written on its own, apart from mem="
loaded "... and this boot still loads HDAL at 32M"

run 128 32 "$lit" "bootargs=$lit"
has "batch osmem 48M" "osmem unset (U-Boot's 32M default): moved too"

run 128 32 "$lit" "osmem=32M" "bootargs=$ph"
has "batch osmem 48M" "bootargs with the \${osmem} placeholder: osmem moves"
lacks "batch bootargs" "... and bootargs is left alone, the placeholder carries it"

run 128 48 "earlyprintk mem=48M panic=20" "osmem=48M" "osmem_default=48M" "bootargs=earlyprintk mem=48M panic=20"
lacks "fw_setenv" "the boot after: nothing written"
loaded "... and HDAL loads at 48M"

run 128 32 "$lit" "osmem=32M" "osmem_default=48M" "bootargs=$lit"
lacks "fw_setenv" "an owner who set 32M again after the move keeps it"
exited 0 "... and the script runs to its end"

run 128 54 "earlyprintk mem=54M" "osmem=54M" "bootargs=earlyprintk mem=54M"
lacks "fw_setenv" "an osmem of the owner's own (54M): left alone"

run 64 32 "$lit" "osmem=32M" "bootargs=$lit"
lacks "fw_setenv" "a 64 MB board: left alone"
exited 0 "... and the script runs to its end"
loaded "... and loads HDAL"

run 128 32 "earlyprintk mem=32M" "osmem=32M" "bootargs=earlyprintk mem=40M panic=20"
lacks "fw_setenv" "saved bootargs already disagreeing (mem=40M): not touched"
exited 0 "... and the script runs to its end"

run 128 32 "$lit" "osmem=32M" "bootargs=earlyprintk mem=32M panic=20 mem=40M"
lacks "fw_setenv" "two mem= in saved bootargs: not touched, not half-moved"

echo "=== detection: the sensor pads are routed before the first ipcinfo ==="

# pads SENSOR I2C [driver]: a pinmux node whose summary holds these values,
# and an IMX415 config (SIE MCLK, I2C id 0) whose driver is there or not
pads() {
	rm -rf "$work/pinmux" "$work/sensors" "$work"/nvt_sen_*.ko
	mkdir -p "$work/pinmux" "$work/sensors"
	printf 'sensor{pinmux=<%s>;};\nmipi_lvds{pinmux=<0x301>;};\ni2c{pinmux=<%s>;};\n' "$1" "$2" \
		>"$work/pinmux/pinmux_summary"
	printf 'id_0_mclk = 0\nid_0_i2c_id = 0\nid_0_rst_pin = 0xFFFFFFFF\n' >"$work/sensors/sen_imx415.cfg"
	[ -z "${3:-}" ] || : >"$work/nvt_sen_imx415.ko"
	PINMUX=$work/pinmux
}
after() {
	got=$(cat "$work/pinmux/pinmux_set" 2>/dev/null || echo "(never written)")
	if [ "$got" = "$1" ]; then ok "$2"; else bad "$2 -- pinmux_set holds '$got', want '$1'"; fi
}
boot='earlyprintk mem=48M panic=20'

pads 0x0 0x0 driver
run 128 48 "$boot" "osmem=48M" "osmem_default=48M" "bootargs=$boot"
has "ipcinfo after: i2c 0x1" "pads off (the N8S): the first ipcinfo runs with I2C_1 routed"
has "fw_setenv sensor imx415" "... finds the sensor and stores it"
after "sensor 0x0" "... and the pads go back as found"
exited 0 "... and the script runs to its end"
# Before the vendor modules: after them, the fallback left an IMX415 stuck
# with no frames until power was cut (#1889).
first_probe=$(grep -n '^ipcinfo after' "$work/calls" | head -1 | cut -d: -f1)
first_insmod=$(grep -n '^insmod ' "$work/calls" | head -1 | cut -d: -f1)
if [ -n "$first_probe" ] && [ -n "$first_insmod" ] && [ "$first_probe" -lt "$first_insmod" ]; then
	ok "... and detection runs before the vendor modules load"
else
	bad "... and detection runs before the vendor modules load -- probe at line ${first_probe:-none}, first insmod at ${first_insmod:-none}"
fi
has "insmod nvt_sen_imx415.ko sen_cfg_path=/etc/sensors/sen_imx415.cfg" "... and loads the driver it found"

LATE=1
pads 0x0 0x0 driver
run 128 48 "$boot" "osmem=48M" "osmem_default=48M" "bootargs=$boot"
has "fw_setenv sensor imx415" "a sensor that answers only with the modules loaded: still found"
has "insmod nvt_sen_imx415.ko sen_cfg_path=/etc/sensors/sen_imx415.cfg" "... and its driver loaded"
after "sensor 0x0" "... and the pads go back as found after that probe too"
LATE=

pads 0x220 0x1 driver
run 128 48 "$boot" "osmem=48M" "osmem_default=48M" "bootargs=$boot"
after "(never written)" "pads already routed: nothing written"

pads 0x0 0x0
run 128 48 "$boot" "osmem=48M" "osmem_default=48M" "bootargs=$boot"
after "(never written)" "no driver for the config: its pads are not touched"
lacks "fw_setenv sensor" "... and a miss is not stored"

echo "=== detection: the fallback, a sensor held in reset ==="

# gpio65 already exported as a low input, as on the N8S at boot; the sensor
# answers only while it is high
held() {
	pads 0x220 0x1 driver
	printf 'id_0_mclk = 0\nid_0_i2c_id = 0\nid_0_rst_pin = 0x41\n' >"$work/sensors/sen_imx415.cfg"
	rm -rf "$work/gpio"
	mkdir -p "$work/gpio/gpio65"
	echo in >"$work/gpio/gpio65/direction"
	echo 0 >"$work/gpio/gpio65/value"
	GPIO=$work/gpio
	# The N8S at boot, with the source's other bits and the divider's other
	# bytes (other clocks) set. $1: the gate register, $2: the source.
	rm -rf "$work/regs"
	mkdir -p "$work/regs"
	echo "${1:-0x00010002}" >"$work/regs/0xf0020070"
	echo "${2:-0x00c00000}" >"$work/regs/0xf0020018"
	echo 0x01010101 >"$work/regs/0xf0020030"
	REGS=$work/regs
}
reg_is() {
	got=$(cat "$work/regs/$1")
	if [ "$got" = "$2" ]; then ok "$3"; else bad "$3 -- $1 holds $got, want $2"; fi
}
# writes WANT MESSAGE: the register writes, in order
writes() {
	got=$(sed -n 's/^devmem 0xf00200//p' "$work/calls" | tr '\n' ';')
	if [ "$got" = "$1" ]; then ok "$2"; else bad "$2 -- wrote '$got', want '$1'"; fi
}

held
run 128 48 "$boot" "osmem=48M" "osmem_default=48M" "bootargs=$boot"
has "fw_setenv sensor imx415" "found with its reset released"
# At the boot-time 240 MHz an IMX415 still powered from a warm reboot sent no
# frames until power was cut; at 24 MHz it streamed (#1889).
writes "18 0x00c00000;30 0x01010113;70 0x00010006;" "... its clock set to 24 MHz before the gate opens, and both left for its driver"
if [ "$(cat "$work/gpio/gpio65/direction") $(cat "$work/gpio/gpio65/value")" = "in 0" ]; then
	ok "... and gpio65 goes back to a low input"
else
	bad "... and gpio65 goes back to a low input -- $(cat "$work/gpio/gpio65/direction") $(cat "$work/gpio/gpio65/value")"
fi

held
DEAD=1
run 128 48 "$boot" "osmem=48M" "osmem_default=48M" "bootargs=$boot"
writes "18 0x00c00000;30 0x01010113;70 0x00010006;70 0x00010002;18 0x00c00000;30 0x01010101;" "nothing answers: the gate closes, then the boot-time rate goes back"
lacks "fw_setenv sensor" "... and nothing is stored"
exited 0 "... and the script runs to its end"

held 0x00010002 0x00c00100
run 128 48 "$boot" "osmem=48M" "osmem_default=48M" "bootargs=$boot"
reg_is 0xf0020018 0x00c00100 "nothing answers, the clock on another source: that source goes back"
DEAD=

held 0x00010002 0x00c00100
run 128 48 "$boot" "osmem=48M" "osmem_default=48M" "bootargs=$boot"
reg_is 0xf0020018 0x00c00000 "found with the clock on another source: 480 MHz is selected"

held 0x00010006 0x04c00101
run 128 48 "$boot" "osmem=48M" "osmem_default=48M" "bootargs=$boot"
has "fw_setenv sensor imx415" "the clock already running: the sensor is found"
writes "70 0x00010006;" "... and its source and rate are left alone"
GPIO=
REGS=
PINMUX=

rm -rf "$work/dt"
echo "=== the mem= / osmem guard ==="

run 128 32 "earlyprintk mem=54M panic=20" "osmem=32M" "bootargs=earlyprintk mem=54M panic=20"
has "fw_setenv bootargs earlyprintk mem=32M panic=20" "mem=54M past a 32M layout: bootargs brought back to the layout"
lacks "insmod hdal/kwrap.ko" "... and HDAL is not loaded over the kernel's memory"
lacks "fw_setenv --script" "... and the 48M move waits for a consistent boot"
exited 1 "... and the script stops there"

run 128 32 "earlyprintk panic=20 mem=54M" "osmem=32M" "bootargs=earlyprintk panic=20 mem=54M"
has "fw_setenv bootargs earlyprintk panic=20 mem=32M" "... mem= as the last argument too"

if [ "$fail" -ne 0 ]; then
	echo "$fail check(s) failed"
	exit 1
fi
echo "all load_novatek checks passed"
