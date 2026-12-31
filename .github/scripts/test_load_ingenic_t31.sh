#!/bin/bash
# The 64 MB memory split of the T31's load_ingenic: which splits it replaces,
# which it leaves to their owner, and what a failed write leaves behind.
set -u

here=$(cd "$(dirname "$0")/../.." && pwd)
script=${SCRIPT_UNDER_TEST:-$here/general/package/ingenic-osdrv-t31/files/script/load_ingenic}
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
fails=0

# Everything up to the first module load: the functions alone.
sed '/^lsmod | grep "sinfo"/,$d' "$script" |
	grep -v 'overcommit_memory\|^KMOD_PATH\|^SOC=\|^vendor=' |
	sed '/^if \[ ! -f \/usr\/sbin\/sensor_cli/,/^fi/d' >"$work/functions"
grep -q '^check_vb()' "$work/functions" && grep -q '^check_probe()' "$work/functions" ||
	{ echo "FAIL: functions not found in $script"; exit 1; }

# run <osmem> <rmem> <totalmem> <blkCnt> <sensor> <command>
run() {
	printf 'osmem=%s\nrmem=%s\ntotalmem=%s\n' "$1" "$2" "$3" >"$work/env"
	printf '%s' "$4" >"$work/blkcnt"
	: >"$work/reboots"
	(
		cd "$work" || exit
		fw_printenv() { sed -n "s/^$2=//p" env; }
		fw_setenv() {
			[ -z "${ENV_FAILS:-}" ] && [ "$1" = -s ] || return 1
			while read -r k v; do sed -i "s|^$k=.*|$k=$v|" env; done <"$2"
		}
		cli() {
			case $1 in
			-g) cat blkcnt ;;
			-s) [ -z "${CLI_FAILS:-}" ] && printf '%s' "$3" >blkcnt ;;
			esac
		}
		logger() { :; }
		sync() { :; }
		reboot() { echo "$*" >>reboots; }
		vendor=ingenic
		. ./functions
		SENSOR=$5
		eval "$6"
	) >/dev/null 2>&1
	got="$(sed -n 's/^osmem=//p' "$work/env") $(sed -n 's/^rmem=//p' "$work/env") blk=$(cat "$work/blkcnt") $(cat "$work/reboots")"
}

is() {
	if [ "$got" = "$2" ]; then echo "ok   $1"; else
		echo "FAIL $1: got [$got], want [$2]"
		fails=$((fails + 1))
	fi
}

NEW="36M 28M@0x2400000"
for s in jxq03 jxq03p; do
	run 40M 24M@0x2800000 64M "" $s check_vb; is "$s, current bootloader" "$NEW blk=1 -f"
	run 39M 25M@0x2700000 64M 1 $s check_vb; is "$s, this script's old split" "$NEW blk=1 -f"
	run 40M 40M 64M "" $s check_vb; is "$s, old bootloader" "$NEW blk=1 -f"
	run 36M 28M@0x2400000 64M 1 $s check_vb; is "$s, already moved" "$NEW blk=1 "
done
run 39M 25M@0x2700000 64M 2 jxq03 check_vb; is "an owner's blkCnt stays" "$NEW blk=2 -f"
run 32M 24M@0x2800000 64M "" jxq03 check_vb; is "an owner's osmem stays" "32M 24M@0x2800000 blk= "
run 38M 26M@0x2600000 64M "" jxq03 check_vb; is "an owner's split stays" "38M 26M@0x2600000 blk= "
run 40M 24M@0x2800000 128M "" jxq03 check_vb; is "128 MB is left alone" "40M 24M@0x2800000 blk= "
run 40M 24M@0x2800000 64M "" gc2053 check_vb; is "another sensor is left alone" "40M 24M@0x2800000 blk= "
run 40M 40M 64M "" gc2053 check_vb; is "another sensor, old bootloader" "39M 25M@0x2700000 blk=1 -f"
run 40M 40M 64M "" "" 'false; check_probe x'; is "a failed probe keeps the general split" "39M 25M@0x2700000 blk=1 -f"
run 40M 40M 64M "" "" 'true; check_probe x'; is "a good probe does nothing yet" "40M 40M blk= "
ENV_FAILS=1 run 40M 24M@0x2800000 64M "" jxq03 check_vb; is "no restart without the environment" "40M 24M@0x2800000 blk=1 "
CLI_FAILS=1 run 40M 24M@0x2800000 64M "" jxq03 check_vb; is "a config error is tried again" "40M 24M@0x2800000 blk= "

[ "$fails" -eq 0 ] || { echo "$fails failed"; exit 1; }
echo "all passed"
