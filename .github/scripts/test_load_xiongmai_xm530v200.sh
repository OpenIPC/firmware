#!/bin/sh
# load_xiongmai (XM530V200): the memory split it moves once.
#
# The vendor bootloader gives Linux 63 of 128 MB, which leaves two 1080p lenses
# no media memory for object detection (OpenIPC/majestic#467); the script moves
# that to 48M once (set_default_osmem). It writes the environment of a camera
# nobody is watching, so the cases that must NOT write are tested too.
#
# Runs the real function under busybox sh, the camera's shell, with
# fw_printenv, fw_setenv and logger as shell functions.

set -eu

if ! command -v busybox >/dev/null 2>&1; then
	echo "FAIL busybox is needed: it is the shell the camera runs"
	exit 1
fi

script=${SCRIPT_DIR:-$(pwd)/general/package/xiongmai-osdrv-xm530v200/files/xm530v200}/load_xiongmai
fail=0
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cat >"$work/wrapper" <<'EOF'
logger() { :; }
fw_printenv() { [ "$1" = -n ] && shift; sed -n "s/^$1=//p" "$ENV_FILE" | grep . || return 1; }
fw_setenv() { [ "$1" = --script ] && cat "$2" >>"$CALLS"; }
EOF
sed -n '/^set_default_osmem() {/,/^}/p' "$script" >"$work/func"
[ -s "$work/func" ] || { echo "FAIL no set_default_osmem in $script"; exit 1; }

# run NAME MEM_ALL WANT ENV...: WANT is what is written, lines joined by |
run() {
	name=$1 all=$2 want=$3
	shift 3
	printf '%s\n' "$@" >"$work/env"
	: >"$work/calls"
	{ cat "$work/wrapper" "$work/func"; echo set_default_osmem; } >"$work/run"
	MEM_ALL=$all ENV_FILE=$work/env CALLS=$work/calls busybox sh "$work/run" ||
		{ echo "FAIL $name: exit status"; fail=$((fail + 1)); }
	got=$(paste -sd'|' "$work/calls")
	if [ "$got" = "$want" ]; then
		echo "ok   $name"
	else
		echo "FAIL $name: wrote '$got', wanted '$want'"
		fail=$((fail + 1))
	fi
}

rest='console=ttyAMA0,115200 panic=20 root=/dev/mtdblock3 mtdparts=xm_sfc:256k(boot),64k(env),-(firmware)'
done48="osmem_default 48M|bootargs mem=48M $rest|osmem 48M"

run "the vendor's 63M" 128 "$done48" osmem=63M "bootargs=mem=63M $rest"
run "63M with no osmem" 128 "$done48" "bootargs=mem=63M $rest"
run "64M" 128 "$done48" osmem=64M "bootargs=mem=64M $rest"
run "the \${osmem} placeholder: osmem alone" 128 "osmem_default 48M|osmem 48M" \
	osmem=63M "bootargs=mem=\${osmem} $rest"
run "OpenIPC U-Boot's 48M: left alone" 128 "" osmem=48M "bootargs=mem=\${osmem} $rest"
run "moved before, and the owner went back to 63M" 128 "" osmem=63M osmem_default=48M "bootargs=mem=63M $rest"
run "the owner's own 52M" 128 "" osmem=63M "bootargs=mem=52M $rest"
run "two mem=" 128 "" "bootargs=mem=63M $rest mem=40M"
run "no bootargs" 128 "" osmem=63M
run "a 64 MB board" 64 "" osmem=34M "bootargs=mem=34M $rest"
run "a 64 MB board at 63M" 64 "" osmem=63M "bootargs=mem=63M $rest"
run "a tab before mem=" 128 "" osmem=63M "bootargs=$(printf 'quiet\tmem=63M') $rest"
run "a line break in bootargs" 128 "" osmem=63M "bootargs=mem=63M $rest" "bootargs=second line"

calls=$(grep -c '^	set_default_osmem$' "$script")
[ "$calls" = 2 ] && echo "ok   called by -i and by -a" ||
	{ echo "FAIL set_default_osmem is called $calls times, wanted 2"; fail=$((fail + 1)); }

[ "$fail" = 0 ] || { echo "$fail failed"; exit 1; }
