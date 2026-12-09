#!/bin/bash
# automount.sh's card_check decides, before a card is mounted, whether to hand
# it to fsck.fat or fsck.exfat: only when the kernel left it marked dirty, only
# with a checker the image carries, for a filesystem the kernel can mount, on a
# device nothing has mounted, when the check fits in RAM -- and only after a
# read-only pass under a time limit finished and found damage. It ships in
# general/overlay/, so it reaches every camera with a card slot, and a wrong
# yes runs a repair tool that writes. #3140, #3158.
#
# Real filesystem images, real checkers (the runner's dosfstools and
# exfatprogs, the versions Buildroot pins), and the function run under busybox
# ash with busybox's own od, dd, awk, tail and timeout, as on the camera. The
# script is copied with its /proc, /sys and /dev paths rewritten into a sandbox,
# as test_automount.sh does, so what runs is the shipped file. SRC= points it
# at another copy, the comment-stripped form that ships.
#
# Needs busybox, mkfs.vfat, fsck.fat, mtools, mkfs.exfat and fsck.exfat.
set -u

src=${SRC:-$(dirname "$0")/../../general/overlay/lib/mdev/automount.sh}
[ -f "${src}" ] || { echo "missing ${src}" >&2; exit 1; }
for tool in busybox flock mkfs.vfat fsck.fat mcopy mshowfat mkfs.exfat fsck.exfat; do
	command -v "${tool}" >/dev/null || { echo "missing ${tool}" >&2; exit 1; }
done
export MTOOLS_SKIP_CHECK=1

t=$(mktemp -d)
trap 'rm -rf "${t}"' EXIT

# The utilities the function reads the boot sector with are busybox's, as on
# the camera, ahead of the runner's own.
mkdir -p "${t}/bb"
for applet in od dd awk tail head grep find cat timeout sed tr sleep; do
	ln -s "$(command -v busybox)" "${t}/bb/${applet}"
done
# The firmware's busybox has flock (CONFIG_FLOCK); Ubuntu's does not, and
# util-linux's takes `flock FD` the same way.
ln -s "$(command -v flock)" "${t}/bb/flock"

# The checkers the image would carry, or not, or misbehaving.
mkdir -p "${t}/with" "${t}/without" "${t}/hang" "${t}/oom" "${t}/chatty"
ln -s "$(command -v fsck.fat)" "${t}/with/fsck.fat"
ln -s "$(command -v fsck.exfat)" "${t}/with/fsck.exfat"
printf '#!/bin/sh\nexec sleep 30\n' > "${t}/hang/fsck.fat"
printf '#!/bin/sh\nkill -9 $$\n' > "${t}/oom/fsck.fat"
# A repair that reports far more than the function keeps, then succeeds.
cat > "${t}/chatty/fsck.fat" <<'EOF'
#!/bin/sh
case " $* " in *" -n "*) exit 1 ;; esac
i=0; while [ $i -lt 20000 ]; do echo "fixed cluster $i"; i=$((i + 1)); done
echo "last line"
exit 1
EOF
chmod +x "${t}"/hang/* "${t}"/oom/* "${t}"/chatty/*

# What syslog would get. A function, because busybox ash runs its own logger
# applet ahead of anything on PATH.
cat > "${t}/logger.sh" <<EOF
logger() {
	tag=
	while [ \$# -gt 0 ]; do
		case "\$1" in
			-t) tag=\$2; shift 2 ;;
			-p) shift 2 ;;
			-s) shift ;;
			*) break ;;
		esac
	done
	if [ \$# -gt 0 ]; then echo "\${tag}: \$*" >> "${t}/log"; else sed "s/^/\${tag}: /" >> "${t}/log"; fi
}
EOF

# The sandbox: /dev, /sys/class/block, mountinfo, filesystems, modules.
mkdir -p "${t}/dev" "${t}/sys/block" "${t}/modules"
sed -e "s#^meminfo=/proc/meminfo\$#meminfo=${t}/meminfo#" \
    -e "s#^minfree=/proc/sys/vm/min_free_kbytes\$#minfree=${t}/min_free_kbytes#" \
    -e "s#^mountinfo=/proc/self/mountinfo\$#mountinfo=${t}/mountinfo#" \
    -e "s#^filesystems=/proc/filesystems\$#filesystems=${t}/filesystems#" \
    -e "s#^moddir=/lib/modules\$#moddir=${t}/modules#" \
    -e "s#^devdir=/dev\$#devdir=${t}/dev#" \
    -e "s#^logsock=/dev/log\$#logsock=\${LOGSOCK:-${t}/log.sock}#" \
    -e "s#^kmsg=/dev/kmsg\$#kmsg=${t}/kmsg#" \
    -e "s#^sysblock=/sys/block\$#sysblock=${t}/sys/block#" \
    -e "s#^check_secs=60\$#check_secs=\${CHECK_SECS:-60}#" \
    "${src}" > "${t}/automount.sh"
for v in meminfo minfree mountinfo filesystems moddir devdir sysblock kmsg; do
	grep -q "^${v}=${t}/" "${t}/automount.sh" || { echo "FAIL: ${v} rewrite missed" >&2; exit 1; }
done
grep -q '^check_secs=\${CHECK_SECS' "${t}/automount.sh" || { echo "FAIL: check_secs rewrite missed" >&2; exit 1; }
grep -q '^logsock=\${LOGSOCK' "${t}/automount.sh" || { echo "FAIL: logsock rewrite missed" >&2; exit 1; }
# syslogd's socket, for note() to find; the logger function stands in for it.
python3 -c "import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])" "${t}/log.sock"

meminfo() { printf 'MemTotal: 48000 kB\nMemFree: 9000 kB\nMemAvailable: %s kB\n' "$1" > "${t}/meminfo"; }
printf 'nodev\tproc\n\tvfat\n\texfat\n' > "${t}/filesystems"
printf '1024\n' > "${t}/min_free_kbytes"
: > "${t}/mountinfo"

# A device as the kernel numbers it, so in_use can look for it in mountinfo.
devno=0
blockdev() {
	devno=$((devno + 1))
	mkdir -p "${t}/sys/class/block/$1"
	printf '179:%s\n' "${devno}" > "${t}/sys/class/block/$1/dev"
}

fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (got '$2', want '$3')"; fails=$((fails + 1)); fi; }
# ACTION matches nothing in the dispatch, so sourcing only defines functions.
# No sbin on PATH: the host's own fsck.fat must not stand in for a missing one.
run() {
	: > "${t}/log"
	env -i ACTION=selftest CHECK_SECS="${CHECK_SECS:-60}" LOGSOCK="${LOGSOCK:-${t}/log.sock}" PATH="${t}/bb:$2:/usr/bin:/bin" busybox ash -c \
		". ${t}/automount.sh; . ${t}/logger.sh; card_check $1" \
		</dev/null >/dev/null 2>&1
}
logged() { grep -q "$1" "${t}/log" && echo yes || echo no; }
byte() { od -An -tu1 -j "$2" -N 1 "$1" | tr -d ' '; }
setbyte() { printf "\\x$(printf %02x "$3")" | dd of="$1" bs=1 seek="$2" conv=notrunc 2>/dev/null; }
fsck_n() { "$1" -n "$2" >/dev/null 2>&1; echo $?; }

# --- FAT32: four hours of clips, then what a power cut leaves ----------------

img=${t}/dev/card0
blockdev card0
truncate -s 8G "${img}"
mkfs.vfat -F 32 -s 64 "${img}" >/dev/null
mkdir -p "${t}/day/2026-12-06"
for m in $(seq 0 239); do
	head -c 40000 /dev/urandom > "${t}/day/2026-12-06/$(printf '%02d-%02d' $((m / 60)) $((m % 60))).mp4"
done
mcopy -s -i "${img}" "${t}/day/2026-12-06" ::/
cp --sparse=always "${img}" "${t}/pristine"

meminfo 30000
run card0 "${t}/with"
check "clean FAT32 is not checked"             "$(logged 'checking it')" no

# The boot sector still marked dirty, the clip being written when the power
# went with a directory entry whose chain never reached the FAT, and a chain
# allocated to nothing -- in both FATs, so they agree.
damage() {
	setbyte "$1" 65 1
	rsvd=$(od -An -tu2 -j 14 -N 2 "$1" | tr -d ' ')
	fatsz=$(od -An -tu4 -j 36 -N 4 "$1" | tr -d ' ')
	first=$(mshowfat -i "$1" ::/2026-12-06/03-59.mp4 | sed -n 's/.*<\([0-9]*\)[->].*/\1/p')
	[ -n "${first}" ] || { echo "FAIL: no cluster for the clip" >&2; exit 1; }
	for f in 0 1; do
		off=$(( rsvd * 512 + f * fatsz * 512 ))
		printf '\0\0\0\0' | dd of="$1" bs=1 seek=$(( off + first * 4 )) conv=notrunc 2>/dev/null
		printf '\xff\xff\xff\x0f' | dd of="$1" bs=1 seek=$(( off + 100000 * 4 )) conv=notrunc 2>/dev/null
	done
}
damage "${img}"
check "the damage is real"                     "$(fsck_n fsck.fat "${img}")" 1

meminfo 2000
run card0 "${t}/with"
check "low RAM: not checked"                   "$(logged 'checking it with')" no
check "low RAM: says why"                      "$(logged 'needs ~')" yes
check "low RAM: names exFAT"                   "$(logged 'exFAT on the same card')" yes
check "low RAM: card untouched"                "$(byte "${img}" 65)" 1

meminfo 30000
run card0 "${t}/without"
check "no fsck.fat in the image: says so"      "$(logged 'no fsck.fat')" yes
check "no fsck.fat: card untouched"            "$(byte "${img}" 65)" 1

# Mounted under some other name: /dev/root, a bind, a second mount.
printf '22 1 179:1 / /mnt/elsewhere rw - vfat /dev/root rw\n' > "${t}/mountinfo"
run card0 "${t}/with"
check "mounted under another name: not checked" "$(logged 'already in use')" yes
check "mounted: card untouched"                "$(byte "${img}" 65)" 1
: > "${t}/mountinfo"

# No device number to look for is not taken as "not mounted".
mv "${t}/sys/class/block/card0/dev" "${t}/devno"
run card0 "${t}/with"
check "no device number: treated as in use"    "$(logged 'already in use')" yes
mv "${t}/devno" "${t}/sys/class/block/card0/dev"

# A read-only pass that does not finish is killed, and nothing is written.
CHECK_SECS=1 run card0 "${t}/hang"
check "hung check: stopped, mounted unchecked" "$(logged 'stopped (143) within 1s')" yes
check "hung check: card untouched"             "$(byte "${img}" 65)" 1

# Nor is anything written after a read-only pass the OOM killer took.
run card0 "${t}/oom"
check "killed check: mounted unchecked"        "$(logged 'stopped (137)')" yes
check "killed check: card untouched"           "$(byte "${img}" 65)" 1

run card0 "${t}/with"
check "dirty FAT32 is checked"                 "$(logged 'checking it with fsck.fat')" yes
check "and reported repaired"                  "$(logged ': repaired')" yes
check "dirty mark cleared"                     "$(byte "${img}" 65)" 0
check "nothing left to repair"                 "$(fsck_n fsck.fat "${img}")" 0

# Before syslogd is up -- a card in the slot at power-on, checked from the
# kernel's own hotplug event -- the verdict goes to the kernel's ring.
setbyte "${img}" 65 1
: > "${t}/kmsg"
LOGSOCK=${t}/nosuchsocket run card0 "${t}/with"
check "no syslog yet: verdict in the kernel ring" "$(grep -c 'automount: .*: no errors\|automount: .*: repaired' "${t}/kmsg")" 1
check "no syslog yet: nothing sent to logger"  "$([ -s "${t}/log" ] && echo yes || echo no)" no

run card0 "${t}/with"
check "clean again: not checked again"         "$(logged 'checking it')" no

# A repair that reports 20000 fixes: the verdict still comes through, and only
# the tail reaches syslog.
setbyte "${img}" 65 1
run card0 "${t}/chatty"
check "chatty repair: verdict kept"            "$(logged ': repaired')" yes
check "chatty repair: tail logged"             "$(logged 'fsck.fat: last line')" yes
check "chatty repair: only the tail"           "$(grep -c '^fsck.fat:' "${t}/log")" 5

# --- the memory estimate on kernels without MemAvailable (3.x) ---------------

cp --sparse=always "${t}/pristine" "${img}"
damage "${img}"
# Cached is mostly tmpfs here: what Free plus Cached would have let through.
printf 'MemTotal: 48000 kB\nMemFree: 3000 kB\nCached: 30000 kB\nActive(file): 1000 kB\nInactive(file): 1000 kB\nSReclaimable: 500 kB\n' > "${t}/meminfo"
run card0 "${t}/with"
check "3.x, cache is tmpfs: not checked"       "$(logged 'needs ~')" yes
printf 'MemTotal: 48000 kB\nMemFree: 20000 kB\nCached: 9000 kB\nActive(file): 3000 kB\nInactive(file): 4000 kB\nSReclaimable: 800 kB\n' > "${t}/meminfo"
run card0 "${t}/with"
check "3.x, room enough: checked"              "$(logged ': repaired')" yes
cp --sparse=always "${t}/pristine" "${img}"
damage "${img}"
printf 'MemTotal: 48000 kB\nMemFree: 20000 kB\n' > "${t}/meminfo"
run card0 "${t}/with"
check "no way to tell free memory: unchecked"  "$(logged 'cannot be told')" yes
check "...card untouched"                      "$(byte "${img}" 65)" 1

# FAT16 keeps the mark at 37, not 65.
f16=${t}/dev/card16
blockdev card16
truncate -s 256M "${f16}"
mkfs.vfat -F 16 "${f16}" >/dev/null
setbyte "${f16}" 37 1
meminfo 30000
run card16 "${t}/with"
check "dirty FAT16 is checked"                 "$(logged 'checking it with fsck.fat')" yes
check "FAT16 dirty mark cleared"               "$(byte "${f16}" 37)" 0

# --- exFAT -------------------------------------------------------------------

ex=${t}/dev/cardx
blockdev cardx
truncate -s 32G "${ex}"
mkfs.exfat "${ex}" >/dev/null 2>&1
run cardx "${t}/with"
check "clean exFAT is not checked"             "$(logged 'checking it')" no

setbyte "${ex}" 106 $(( $(byte "${ex}" 106) | 2 ))
meminfo 2000
run cardx "${t}/with"
check "exFAT 32G needs ~2.4 MB: not in 2 MB"   "$(logged 'needs ~')" yes
check "exFAT low RAM: no exFAT advice"         "$(logged 'exFAT on the same card')" no

# The DVR images ship exfatprogs without an exFAT driver.
meminfo 3000
printf 'nodev\tproc\n\tvfat\n' > "${t}/filesystems"
run cardx "${t}/with"
check "no exFAT in the kernel: left untouched" "$(logged 'cannot mount exfat')" yes
check "...VolumeDirty still set"               "$(( $(byte "${ex}" 106) & 2 ))" 2
# A driver the image loads as a module counts.
mkdir -p "${t}/modules/4.9.37/extra"; : > "${t}/modules/4.9.37/extra/exfat.ko"
run cardx "${t}/with"
check "exFAT as a module: checked"             "$(logged 'checking it with fsck.exfat')" yes
check "exFAT verdict logged"                   "$(logged ': no errors')" yes
printf 'nodev\tproc\n\tvfat\n\texfat\n' > "${t}/filesystems"

# --- one add or remove at a time per device ---------------------------------

# Two holders of the same device's lock run one after the other, never
# interleaved, as the kernel's hotplug event and mdev -s would otherwise.
locked() {
	env -i ACTION=selftest PATH="${t}/bb:/usr/bin:/bin" busybox ash -c \
		". ${t}/automount.sh; lock_device $1 || echo nolock >> ${t}/seq; echo start >> ${t}/seq; sleep 1; echo end >> ${t}/seq; echo alive >> ${t}/seq" \
		</dev/null >/dev/null 2>&1
}
: > "${t}/seq"
locked card0 & locked card0 & wait
check "concurrent events on one device serialise" "$(tr '\n' ' ' < "${t}/seq")" "start end alive start end alive "
: > "${t}/seq"
locked gone
check "a node already gone: no lock, shell survives" "$(tr '\n' ' ' < "${t}/seq")" "nolock start end alive "

# --- not FAT: never handed to a repair tool ----------------------------------

blockdev junk
dd if=/dev/urandom of="${t}/dev/junk" bs=1M count=1 2>/dev/null
printf '\x55\xaa' | dd of="${t}/dev/junk" bs=1 seek=510 conv=notrunc 2>/dev/null
setbyte "${t}/dev/junk" 65 1
run junk "${t}/with"
check "random sector with 55AA is left alone"  "$([ -s "${t}/log" ] && echo yes || echo no)" no

run nosuchdevice "${t}/with"
check "a device that cannot be read is left alone" "$([ -s "${t}/log" ] && echo yes || echo no)" no

if [ "${fails}" -ne 0 ]; then
	echo "${fails} card_check check(s) failed"
	exit 1
fi
echo "all card_check checks passed"
