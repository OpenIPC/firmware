#!/bin/sh
# opennovatek's load_novatek (NA51103: nt98331, nt98332;
# NA51068: nt9832x): the order it loads and unloads in, and its status.
#
# Runs each real script under busybox sh, as S70vendor does on the camera,
# from a wrapper that defines insmod, rmmod and logger as shell functions and
# points PROC_MODULES, DUMPLOG and DRAM_INFO at files standing in for
# /proc/modules, /proc/videograph/dumplog and /proc/nvt_drv_sys/dram_info
# (appended to: the script writes one command at a time). insmod fails
# for the modules named in FAIL (ENODEV) and in BAD (a bad parameter), and
# rmmod for those in BUSY.
# SCRIPT_DIR runs the suite against other copies of the scripts (the
# comment-stripped ones that ship).

set -eu

if ! command -v busybox >/dev/null 2>&1; then
	echo "FAIL busybox is needed: it is the shell the camera runs"
	exit 1
fi

dir=${SCRIPT_DIR:-$(pwd)/general/package/opennovatek/files}
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=$((fail + 1)); }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cat >"$work/wrapper" <<'EOF'
insmod() {
	m=$(basename "$1" .ko)
	echo "insmod $m" >>"$CALLS"
	case " ${FAIL:-} " in *" ${m#open_} "*)
		echo "insmod: can't insert '$1': No such device" >&2; return 1 ;;
	esac
	case " ${BAD:-} " in *" ${m#open_} "*)
		echo "insmod: can't insert '$1': Invalid argument" >&2; return 1 ;;
	esac
	echo "$(echo "$m" | tr - _) 16384 0 - Live 0x0" >>"$PROC_MODULES"
}
rmmod() {
	echo "rmmod $1" >>"$CALLS"
	case " ${BUSY:-} " in *" ${1#open_} "*)
		echo "rmmod: can't unload module '$1': Resource temporarily unavailable" >&2; return 1 ;;
	esac
	grep -v "^$(echo "$1" | tr - _) " "$PROC_MODULES" >"$PROC_MODULES.new" || :
	mv "$PROC_MODULES.new" "$PROC_MODULES"
}
logger() { echo "logger $*" >>"$CALLS"; }
. "$SCRIPT" "$@"
EOF

# run SCRIPT ARGS...: rc in $rc, calls in $CALLS
run() {
	s=$1; shift
	set +e
	SCRIPT=$s CALLS=$CALLS PROC_MODULES=$PROC_MODULES DUMPLOG=$work/dumplog DRAM_INFO=$work/dram_info \
		busybox sh "$work/wrapper" "$@" >/dev/null 2>&1
	rc=$?
	set -e
}

for f in "$dir"/*/load_novatek; do
	board=$(basename "$(dirname "$f")")
	list=$(sed -n '/^MODULES="/,/^"/p' "$f" | sed '1d;$d' | awk 'NF {print $1}')
	want=$(echo "$list" | sed 's/^?//' | tr '\n' ' ')
	optional=$(echo "$list" | sed -n 's/^?//p' | tr '\n' ' ')
	first=$(echo "$list" | sed -n '1{s/^?//;p;}')
	CALLS=$work/calls PROC_MODULES=$work/modules
	export FAIL= BAD= BUSY=

	: >"$CALLS"; : >"$PROC_MODULES"; rm -f "$work/dumplog" "$work/dram_info"
	run "$f" -i
	got=$(sed -n 's/^insmod open_//p' "$CALLS" | tr '\n' ' ')
	if [ $rc -eq 0 ] && [ "$got" = "$want" ] && [ "$(wc -l <"$PROC_MODULES")" -eq "$(echo "$list" | wc -l)" ] &&
		[ "$(cat "$work/dumplog" 2>/dev/null)" = /var ]; then
		ok "$board: -i loads every module in the list's order, sets the HDAL log to /var, status 0"
	else
		bad "$board: -i rc=$rc, loaded '$got', wanted '$want'"
	fi

	# NA51103: the displays' DDR read priority once ddr_arb is in
	if [ "$board" = nt98332 ]; then
		if [ "$(tr '\n' ';' <"$work/dram_info" 2>/dev/null)" = "w pri 55 1 0;w pri 56 1 0;" ]; then
			ok "$board: -i sets the displays' DDR read priority"
		else
			bad "$board: dram_info got '$(tr '\n' ';' <"$work/dram_info" 2>/dev/null)'"
		fi
	fi

	# NA51068: the display's and the CPU's DDR priorities once ddr_arb is in
	if [ "$board" = nt9832x ]; then
		if [ "$(tr '\n' ';' <"$work/dram_info" 2>/dev/null)" = "w pri 5 0;w pri 1 0;w dynamic_pri 1 2;" ]; then
			ok "$board: -i sets the CPU's and the display's DDR priorities"
		else
			bad "$board: dram_info got '$(tr '\n' ';' <"$work/dram_info" 2>/dev/null)'"
		fi
	fi

	: >"$CALLS"
	run "$f" -i
	if [ $rc -eq 0 ] && ! grep -q '^insmod' "$CALLS"; then
		ok "$board: -i again leaves the loaded modules alone"
	else
		bad "$board: a second -i rc=$rc, $(grep -c '^insmod' "$CALLS") insmods"
	fi

	: >"$CALLS"
	run "$f" -r
	got=$(sed -n 's/^rmmod open_//p' "$CALLS" | tr '\n' ' ')
	rev=$(echo "$want" | tr ' ' '\n' | sed '/^$/d' | sed '1!G;h;$!d' | tr '\n' ' ')
	if [ $rc -eq 0 ] && [ "$got" = "$rev" ] && [ ! -s "$PROC_MODULES" ]; then
		ok "$board: -r unloads them all in reverse order, status 0"
	else
		bad "$board: -r rc=$rc, unloaded '$got', wanted '$rev'"
	fi

	# A module that must load and does not: the rest are still tried,
	# it is logged as an error with insmod's own message, and the status
	# is 1.
	: >"$CALLS"; : >"$PROC_MODULES"
	FAIL=$first
	run "$f" -i
	n=$(grep -c '^insmod' "$CALLS")
	if [ $rc -eq 1 ] && [ "$n" -eq "$(echo "$list" | wc -l)" ] &&
		grep -q "logger -s -p daemon.err -t novatek insmod open_$first failed: insmod: can't insert .*: No such device" "$CALLS"; then
		ok "$board: a required module that fails: logged, the rest loaded, status 1"
	else
		bad "$board: open_$first failing: rc=$rc, $n insmods"
	fi

	# An optional one (?: a chip the board may not fit): noted, status 0.
	if [ -n "$optional" ]; then
		: >"$CALLS"; : >"$PROC_MODULES"
		FAIL=$optional
		run "$f" -i
		if [ $rc -eq 0 ] && ! grep -q 'daemon.err' "$CALLS" &&
			[ "$(grep -c 'daemon.info' "$CALLS")" -eq "$(echo $optional | wc -w)" ]; then
			ok "$board: an optional module ($optional) that finds no chip: noted, status 0"
		else
			bad "$board: optional $optional failing: rc=$rc, $(grep logger "$CALLS" | tr '\n' ';')"
		fi
		# Any other failure of an optional module is one.
		: >"$CALLS"; : >"$PROC_MODULES"
		FAIL=
		BAD=$optional
		run "$f" -i
		if [ $rc -eq 1 ] && grep -q 'daemon.err' "$CALLS" && ! grep -q 'daemon.info' "$CALLS"; then
			ok "$board: an optional module that fails otherwise ($optional): an error, status 1"
		else
			bad "$board: optional $optional with a bad parameter: rc=$rc, $(grep logger "$CALLS" | tr '\n' ';')"
		fi
		BAD=
	fi

	# A module still in use: the others are unloaded, the status is 1.
	FAIL=
	: >"$CALLS"; : >"$PROC_MODULES"
	run "$f" -i
	: >"$CALLS"
	BUSY=$first
	run "$f" -r
	if [ $rc -eq 1 ] && [ "$(wc -l <"$PROC_MODULES")" -eq 1 ] &&
		grep -q "^open_$(echo "$first" | tr - _) " "$PROC_MODULES" &&
		grep -q "daemon.err -t novatek rmmod open_$first failed: rmmod: can't unload" "$CALLS"; then
		ok "$board: -r with a busy module: the rest unloaded, status 1"
	else
		bad "$board: -r with $first busy: rc=$rc, left $(wc -l <"$PROC_MODULES")"
	fi
done

if [ "$fail" -eq 0 ]; then
	echo "all load_novatek (opennovatek) checks passed"
else
	echo "$fail check(s) failed"
	exit 1
fi
