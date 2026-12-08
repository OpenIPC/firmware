#!/bin/bash
# automount.sh's card_check decides, before a card is mounted, whether to hand
# it to fsck.fat or fsck.exfat: only when the kernel left it marked dirty, only
# with a checker the image carries, only when the check fits in RAM, and never
# for a sector that merely looks like FAT. It ships in general/overlay/, so it
# reaches every camera with a card slot, and a wrong yes runs a repair tool that
# writes. #3140.
#
# Real filesystem images, real checkers (the runner's dosfstools and
# exfatprogs, the versions Buildroot pins), and the function run under busybox
# ash. The script is copied with its meminfo path rewritten, as
# test_automount.sh rewrites destdir and sysblock, so what runs is the shipped
# file. SRC= points it at another copy, the comment-stripped form that ships.
#
# Needs busybox, mkfs.vfat, fsck.fat, mtools, mkfs.exfat and fsck.exfat.
set -u

src=${SRC:-$(dirname "$0")/../../general/overlay/lib/mdev/automount.sh}
[ -f "${src}" ] || { echo "missing ${src}" >&2; exit 1; }
for tool in busybox mkfs.vfat fsck.fat mcopy mshowfat mkfs.exfat fsck.exfat; do
	command -v "${tool}" >/dev/null || { echo "missing ${tool}" >&2; exit 1; }
done
export MTOOLS_SKIP_CHECK=1

t=$(mktemp -d)
trap 'rm -rf "${t}"' EXIT

# The checkers the image would carry, or not.
mkdir -p "${t}/with" "${t}/without"
ln -s "$(command -v fsck.fat)" "${t}/with/fsck.fat"
ln -s "$(command -v fsck.exfat)" "${t}/with/fsck.exfat"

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

sed -e "s#^meminfo=/proc/meminfo\$#meminfo=${t}/meminfo#" "${src}" > "${t}/automount.sh"
grep -q "^meminfo=${t}/meminfo\$" "${t}/automount.sh" || { echo "FAIL: meminfo rewrite missed" >&2; exit 1; }
meminfo() { printf 'MemTotal: 48000 kB\nMemFree: 9000 kB\nMemAvailable: %s kB\n' "$1" > "${t}/meminfo"; }

fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (got '$2', want '$3')"; fails=$((fails + 1)); fi; }
# ACTION matches nothing in the dispatch, so sourcing only defines functions.
run() {
	: > "${t}/log"
	# No sbin: the host's own fsck.fat must not stand in for a missing one.
	env -i ACTION=selftest PATH="$2:/usr/bin:/bin" busybox ash -c \
		". ${t}/automount.sh; . ${t}/logger.sh; card_check $1" \
		</dev/null >/dev/null 2>&1
}
logged() { grep -q "$1" "${t}/log" && echo yes || echo no; }
byte() { od -An -tu1 -j "$2" -N 1 "$1" | tr -d ' '; }
setbyte() { printf "\\x$(printf %02x "$3")" | dd of="$1" bs=1 seek="$2" conv=notrunc 2>/dev/null; }
fsck_n() { "$1" -n "$2" >/dev/null 2>&1; echo $?; }

# --- FAT32: four hours of clips, then what a power cut leaves ----------------

img=${t}/card.vfat
truncate -s 8G "${img}"
mkfs.vfat -F 32 -s 64 "${img}" >/dev/null
mkdir -p "${t}/day/2026-12-06"
for m in $(seq 0 239); do
	head -c 40000 /dev/urandom > "${t}/day/2026-12-06/$(printf '%02d-%02d' $((m / 60)) $((m % 60))).mp4"
done
mcopy -s -i "${img}" "${t}/day/2026-12-06" ::/

meminfo 30000
run "${img}" "${t}/with"
check "clean FAT32 is not checked"             "$(logged 'checking it')" no

# The boot sector still marked dirty, the clip being written when the power
# went with a directory entry whose chain never reached the FAT, and a chain
# allocated to nothing -- in both FATs, so they agree.
setbyte "${img}" 65 1
rsvd=$(od -An -tu2 -j 14 -N 2 "${img}" | tr -d ' ')
fatsz=$(od -An -tu4 -j 36 -N 4 "${img}" | tr -d ' ')
first=$(mshowfat -i "${img}" ::/2026-12-06/03-59.mp4 | sed -n 's/.*<\([0-9]*\)[->].*/\1/p')
[ -n "${first}" ] || { echo "FAIL: no cluster for the clip" >&2; exit 1; }
for f in 0 1; do
	off=$(( rsvd * 512 + f * fatsz * 512 ))
	printf '\0\0\0\0' | dd of="${img}" bs=1 seek=$(( off + first * 4 )) conv=notrunc 2>/dev/null
	printf '\xff\xff\xff\x0f' | dd of="${img}" bs=1 seek=$(( off + 100000 * 4 )) conv=notrunc 2>/dev/null
done
check "the damage is real"                     "$(fsck_n fsck.fat "${img}")" 1

meminfo 2000
run "${img}" "${t}/with"
check "low RAM: not checked"                   "$(logged 'checking it with')" no
check "low RAM: says why"                      "$(logged 'needs ~')" yes
check "low RAM: names exFAT"                   "$(logged 'exFAT on the same card')" yes
check "low RAM: card untouched"                "$(byte "${img}" 65)" 1

meminfo 30000
run "${img}" "${t}/without"
check "no fsck.fat in the image: says so"      "$(logged 'no fsck.fat')" yes
check "no fsck.fat: card untouched"            "$(byte "${img}" 65)" 1

run "${img}" "${t}/with"
check "dirty FAT32 is checked"                 "$(logged 'checking it with fsck.fat')" yes
check "and reported repaired"                  "$(logged ': repaired')" yes
check "dirty mark cleared"                     "$(byte "${img}" 65)" 0
check "nothing left to repair"                 "$(fsck_n fsck.fat "${img}")" 0

run "${img}" "${t}/with"
check "clean again: not checked again"         "$(logged 'checking it')" no

# FAT16 keeps the mark at 37, not 65.
f16=${t}/card16.vfat
truncate -s 256M "${f16}"
mkfs.vfat -F 16 "${f16}" >/dev/null
setbyte "${f16}" 37 1
run "${f16}" "${t}/with"
check "dirty FAT16 is checked"                 "$(logged 'checking it with fsck.fat')" yes
check "FAT16 dirty mark cleared"               "$(byte "${f16}" 37)" 0

# --- exFAT -------------------------------------------------------------------

ex=${t}/card.exfat
truncate -s 32G "${ex}"
mkfs.exfat "${ex}" >/dev/null 2>&1
run "${ex}" "${t}/with"
check "clean exFAT is not checked"             "$(logged 'checking it')" no

setbyte "${ex}" 106 $(( $(byte "${ex}" 106) | 2 ))
meminfo 2000
run "${ex}" "${t}/with"
check "exFAT 32G needs ~2.4 MB: not in 2 MB"   "$(logged 'needs ~')" yes
check "exFAT low RAM: no exFAT advice"         "$(logged 'exFAT on the same card')" no
meminfo 3000
run "${ex}" "${t}/with"
check "exFAT 32G fits in 3 MB: checked"        "$(logged 'checking it with fsck.exfat')" yes
check "exFAT verdict logged"                   "$(logged ': no errors')" yes
check "VolumeDirty cleared"                    "$(( $(byte "${ex}" 106) & 2 ))" 0

# --- not FAT: never handed to a repair tool ----------------------------------

dd if=/dev/urandom of="${t}/junk" bs=1M count=1 2>/dev/null
printf '\x55\xaa' | dd of="${t}/junk" bs=1 seek=510 conv=notrunc 2>/dev/null
setbyte "${t}/junk" 65 1
run "${t}/junk" "${t}/with"
check "random sector with 55AA is left alone"  "$([ -s "${t}/log" ] && echo yes || echo no)" no

run "${t}/nosuchdevice" "${t}/with"
check "a device that cannot be read is left alone" "$([ -s "${t}/log" ] && echo yes || echo no)" no

if [ "${fails}" -ne 0 ]; then
	echo "${fails} card_check check(s) failed"
	exit 1
fi
echo "all card_check checks passed"
