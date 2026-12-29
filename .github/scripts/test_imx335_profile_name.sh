#!/bin/sh
# load_hisilicon (hi3516ev200 family) and load_goke (gk7205v200 family): a
# majestic.yaml that names the IMX335 profile by its name from before #2482.
#
# Runs the real scripts the way S70vendor does at boot, under busybox sh and
# sed as on the camera, as installed and with the comments stripped as shipped.

set -eu

if ! command -v busybox >/dev/null 2>&1; then
	echo "FAIL busybox is needed: it is the shell and sed the camera runs"
	exit 1
fi

fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=$((fail + 1)); }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cat >"$work/wrapper" <<'EOW'
modprobe() { echo "modprobe $*" >>"$CALLS"; }
rmmod() { echo "rmmod $*" >>"$CALLS"; }
fw_setenv() { :; }
fw_printenv() { return 1; }
ipcinfo() { echo "$CHIP"; }
logger() { :; }
sed() { busybox sed "$@"; }
grep() { busybox grep "$@"; }
set -- "$ACTION" -sensor imx335
. "$SCRIPT"
EOW
mkdir -p "$work/params"
echo 128 >"$work/params/dram"
echo 32 >"$work/params/osmem"
echo cma >"$work/params/allocator"
echo anonymous,0,0x42000000,96M >"$work/params/mmz"
echo mem=128M >"$work/cmdline"

old=/etc/sensors/imx335_i2c_4M.ini
new=/etc/sensors/4M_imx335_i2c.ini

# boot FILES CONFIG_LINE [ACTION]: the yaml after a boot
boot() {
	rm -rf "$work/sensors"
	mkdir "$work/sensors"
	for f in $1; do : >"$work/sensors/$f"; done
	rm -f "$work/yaml"
	[ -z "$2" ] || printf 'system:\n  webPort: 80\nisp:\n%s\nvideo0:\n  fps: 20\n' "$2" >"$work/yaml"
	cp "$work/yaml" "$work/before" 2>/dev/null || : >"$work/before"
	: >"$work/calls"
	(cd "$work" && SCRIPT="$script" CALLS="$work/calls" CHIP="$chip" ACTION="${3:--i}" \
		LOAD_HISILICON_MEM="$work/params" LOAD_HISILICON_CMDLINE="$work/cmdline" \
		LOAD_HISILICON_SENSORS="$work/sensors" LOAD_HISILICON_MAJESTIC="$work/yaml" \
		LOAD_GOKE_MEM="$work/params" LOAD_GOKE_CMDLINE="$work/cmdline" \
		LOAD_GOKE_SENSORS="$work/sensors" LOAD_GOKE_MAJESTIC="$work/yaml" \
		busybox sh "$work/wrapper" >"$work/out" 2>&1) || true
	# The script's status says nothing here, but it (un)loads osal only after
	# the profile step: without that, "untouched" would prove nothing.
	ran=yes
	case "${3:--i}" in
		-r) grep -qE '^(rmmod|modprobe -r) .*osal' "$work/calls" || ran=no ;;
		*) grep -q '^modprobe open_osal' "$work/calls" || ran=no ;;
	esac
}

# reached NAME: whether the script got past the profile step
reached() {
	[ "$ran" = yes ] && return 0
	bad "$1 -- the script stopped early: $(tail -n 3 "$work/out" | tr '\n' ';')"
	return 1
}

changed_to() {
	reached "$2" || return 0
	printf 'system:\n  webPort: 80\nisp:\n%s\nvideo0:\n  fps: 20\n' "$1" >"$work/want"
	if cmp -s "$work/want" "$work/yaml"; then ok "$2"; else bad "$2 -- got: $(tr '\n' ';' <"$work/yaml")"; fi
}

untouched() {
	reached "$1" || return 0
	if cmp -s "$work/before" "$work/yaml"; then ok "$1"; else bad "$1 -- got: $(tr '\n' ';' <"$work/yaml")"; fi
}

check() {
	script=$1 chip=$2
	echo "=== $3 ==="
	mb128="4M_imx335_i2c.ini imx335_i2c_5M.ini 5M_imx335.ini"
	mb64="imx335_i2c_4M.ini 5M_imx335.ini"
	boot "$mb128" "  sensorConfig: $old"
	changed_to "  sensorConfig: $new" "128 MB, old name: the renamed file, nothing else changed"
	boot "$mb128" "  sensorConfig: \"$old\""
	changed_to "  sensorConfig: \"$new\"" "128 MB, old name in quotes"
	boot "$mb128" "  sensorConfig: $new"
	untouched "128 MB, new name: untouched"
	boot "$mb128" "  sensorConfig: /etc/sensors/5M_imx335.ini"
	untouched "128 MB, another profile: untouched"
	boot "$mb128" "  sensorConfig: /mnt/mmcblk0p1/imx335_i2c_4M.ini"
	untouched "128 MB, the same name in another directory: untouched"
	boot "$mb128" "  antiFlicker: disabled"
	untouched "128 MB, no sensorConfig: untouched"
	boot "$mb64" "  sensorConfig: $old"
	untouched "64 MB, where the old file is still there: untouched"
	boot "imx307_i2c_2l_1080p.ini" "  sensorConfig: $old"
	untouched "an image without the renamed file: untouched"
	boot "$mb128" "  sensorConfig: $old" -r
	untouched "unloading the modules: untouched"
	boot "$mb128" ""
	reached "no majestic.yaml" || return 0
	if [ -e "$work/yaml" ]; then bad "no majestic.yaml: one was made"; else ok "no majestic.yaml: none is made"; fi
}

for pair in hisilicon-osdrv-hi3516ev200/files/script/load_hisilicon:hi3516ev300 \
	goke-osdrv-gk7205v200/files/script/load_goke:gk7205v300; do
	src=$(pwd)/general/package/${pair%:*}
	check "$src" "${pair#*:}" "${pair%%/*}"
	awk -f general/scripts/strip-shell-comments.awk "$src" >"$work/stripped"
	check "$work/stripped" "${pair#*:}" "${pair%%/*}, stripped as shipped"
done

echo
if [ "$fail" -eq 0 ]; then
	echo "All IMX335 profile name checks passed."
else
	echo "$fail check(s) failed."
	exit 1
fi
