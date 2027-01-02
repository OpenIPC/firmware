#!/bin/bash
# Regression tests for init's decision to erase rootfs_data.
#
# init formats rootfs_data when jffs2 will not mount it, or mounts it and
# complains about blocks that hold no jffs2. That is right for a partition
# that is not ours -- a vendor's leftovers on a camera just converted -- and
# was wrong for our own overlay: a kernel built without an option the overlay
# was written with refuses the whole filesystem (an xattr node is
# JFFS2_FEATURE_INCOMPAT), and the format then took every setting and the root
# password. Measured on an XM510 moved from a kernel with jffs2 xattrs to one
# without.
#
# overlay_is_ours() is what now tells the two apart, from names jffs2 keeps
# uncompressed in its directory entries. Part 1 runs the real function against
# synthetic partitions; part 2 pins that the format is still gated on it.
#
# Part 3 runs the settings carry-over a split-NOR upgrade leaves behind.
#
# Pure shell, no root, no QEMU.

set -u

# Overridable so the suite can be pointed at the comment-stripped build output.
SRC=${SRC:-general/overlay/init}
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=$((fail + 1)); }

[ -f "$SRC" ] || { echo "FAIL cannot find $SRC — run me from the repo root"; exit 1; }

SB=$(mktemp -d)
trap 'rm -rf "$SB"' EXIT

# The function alone, out of the script: init itself runs as PID 1 and mounts
# things at the top level, so it cannot be sourced.
{ grep '^OVERLAY_MARK=' "$SRC"; sed -n '/^overlay_is_ours() {/,/^}/p' "$SRC"; } > "$SB/fn.sh"
[ -s "$SB/fn.sh" ] || { echo "FAIL overlay_is_ours() not found in $SRC"; exit 1; }
# shellcheck disable=SC1091
. "$SB/fn.sh"

# A partition of erased flash (0xff) with $1 written at an offset, the way a
# jffs2 directory-entry node carries a name: binary header bytes, then the
# name, then more binary.
partition() {
	local f=$SB/$2
	head -c 65536 /dev/zero | tr '\000' '\377' > "$f"
	if [ -n "$1" ]; then
		printf '\x85\x19\x01\xe0\x00\x00\x00\x40\x12\x34%s\x00\x00\x56' "$1" |
			dd of="$f" bs=1 seek=4096 conv=notrunc 2>/dev/null
	fi
	echo "$f"
}

expect() {
	local want=$1 f=$2 desc=$3
	if overlay_is_ours "$f"; then got=ours; else got=not-ours; fi
	[ "$want" = "$got" ] && ok "$desc" || bad "$desc -- want $want, got $got"
}

# ---------------------------------------------------------------------------
# Part 1: the decision
expect ours     "$(partition .openipc-overlay mark)"  "an overlay init has marked is ours, before any setting is in it"
expect ours     "$(partition eula-accepted claim)"    "a claimed camera's overlay is ours"
expect ours     "$(partition majestic.yaml cfg)"      "an overlay holding a saved majestic setting is ours"
expect ours     "$(partition fake-hwclock.data hw)"   "an overlay fake-hwclock has saved to is ours"
expect not-ours "$(partition dropbear_ed25519_host_key db)" "dropbear's keys alone are not ours: vendor firmware ships dropbear too"
expect not-ours "$(partition '' blank)"               "erased flash is not ours (and formatting it costs nothing)"
expect not-ours "$(partition 'Config/SensorType.bat' vendor)" "a vendor's leftovers are not ours"
expect not-ours "$SB/does-not-exist"                  "an unreadable partition is not ours: the format decides, as before"

# ---------------------------------------------------------------------------
# Part 2: drift. The format must stay behind the check, and the branch that
# keeps an unreadable overlay must fall back to RAM rather than give up.
body=$(sed -n '/Magic bitmask/,/^elif \$is_nfs_root/p' "$SRC")
if echo "$body" | awk '/overlay_is_ours/ && !g {g=NR} /erase_overlay|flash_eraseall/ && !e {e=NR} END {exit !(g && e && g < e)}'; then
	ok "the overlay is erased only after overlay_is_ours"
else
	bad "the overlay erase is no longer gated on overlay_is_ours in $SRC"
fi
if grep -q '> "/overlay/$OVERLAY_MARK"' "$SRC"; then
	ok "init marks the overlay as ours once it is mounted"
else
	bad "init no longer writes \$OVERLAY_MARK into a mounted overlay in $SRC"
fi
if echo "$body" | grep -q 'mount -t tmpfs tmpfs /overlay'; then
	ok "an overlay this kernel cannot mount falls back to tmpfs"
else
	bad "no tmpfs fallback for an unmountable overlay in $SRC"
fi

# ---------------------------------------------------------------------------
# Part 3: settings carried over by a split-NOR sysupgrade. The blob sits where
# rootfs_data now starts: "OPENIPC-OVL1", a 12-digit decimal length, a gzipped
# tar. The function runs for real; mount, umount and flash_eraseall are stubs
# that log, and /overlay and /mnt are moved into the sandbox.
sed -n '/^erase_overlay() {/,/^}/p; /^overlay_carry_in() {/,/^}/p; /^carry_report() {/,/^}/p' "$SRC" |
	sed -e "s| /overlay| $SB/ovl|g; s|/overlay/|$SB/ovl/|g; s| /mnt| $SB/mnt|g" > "$SB/carry.sh"
[ -s "$SB/carry.sh" ] || { echo "FAIL overlay_carry_in() not found in $SRC"; exit 1; }
mount() {
	echo "mount $*" >> "$SB/log"
	[ "$2" = tmpfs ] && [ -n "${TMPFS_FAILS:-}" ] && return 1
	mkdir -p "${!#}"
}
umount() { echo "umount $*" >> "$SB/log"; }
flash_eraseall() { echo "flash_eraseall $*" >> "$SB/log"; rm -rf "$SB/mnt"; }
sync() { :; }
# shellcheck disable=SC1091
. "$SB/carry.sh"
# blob <file> <tgz or empty>: the blob at the start of a 192 KiB partition of
# old data, so a length read wrong reads that.
blob() {
	head -c 196608 /dev/zero | tr '\000' '\132' > "$1"
	{ printf 'OPENIPC-OVL1%012d' "$(stat -c %s "${2:-/dev/null}" 2>/dev/null || echo 0)"
	  [ -n "${2:-}" ] && cat "$2"; } | dd of="$1" conv=notrunc 2>/dev/null
}
carry() {
	rm -rf "$SB/mnt" "$SB/ovl" "$SB/log"; : > "$SB/log"
	OUT=$(overlay_carry_in "$1" "$SB/blk" 2>&1); RC=$?
}

mkdir -p "$SB/settings/etc"; echo kept > "$SB/settings/etc/marker"
# Past one erase block, so the length decides how much of the partition is read.
head -c 70000 /dev/urandom > "$SB/settings/etc/big"
tar -C "$SB/settings" -czf "$SB/settings.tgz" .
blob "$SB/part" "$SB/settings.tgz"
carry "$SB/part"
if [ "$(cat "$SB/mnt/etc/marker" 2>/dev/null)" = kept ] && cmp -s "$SB/mnt/etc/big" "$SB/settings/etc/big" &&
	grep -q "flash_eraseall $SB/part" "$SB/log" && echo "$OUT" | grep -q "Settings restored"; then
	ok "a carried-over blob is restored into a freshly erased rootfs_data"
else
	bad "carry-over restore, out='$OUT' log='$(cat "$SB/log")'"
fi
e=$(grep -n flash_eraseall "$SB/log" | cut -d: -f1); m=$(grep -n "mount -t jffs2" "$SB/log" | cut -d: -f1)
[ -n "$e" ] && [ -n "$m" ] && [ "$e" -lt "$m" ] \
	&& ok "...the erase comes before the jffs2 mount" \
	|| bad "carry-over must erase before it mounts, log='$(cat "$SB/log")'"
# No cleanmarkers: they would be spaced by the erase size the MTD reports
# before the mount, which infinity6c's jffs2 changes from 4 KiB to 64 KiB at
# mount, and it then writes its nodes over them (#2758).
! grep -q -- "flash_eraseall -j" "$SB/log" \
	&& ok "...and leaves the cleanmarkers to jffs2" \
	|| bad "carry-over erase writes cleanmarkers, log='$(cat "$SB/log")'"

blob "$SB/part" ""
carry "$SB/part"
if grep -q "flash_eraseall $SB/part" "$SB/log" && ! grep -q "jffs2" "$SB/log" &&
	echo "$OUT" | grep -q "Clearing settings"; then
	ok "a blob of length 0 (sysupgrade -n) erases and restores nothing"
else
	bad "length-0 blob, out='$OUT' log='$(cat "$SB/log")'"
fi

# A damaged archive: reported, and nothing erased -- the usual mount decides.
blob "$SB/part" "$SB/settings.tgz"
printf 'XXXX' | dd of="$SB/part" bs=1 seek=40 conv=notrunc 2>/dev/null
carry "$SB/part"
if [ "$RC" -eq 0 ] && ! grep -q flash_eraseall "$SB/log" && echo "$OUT" | grep -q "damaged"; then
	ok "a damaged carry-over is reported and nothing is erased"
else
	bad "damaged carry-over, rc=$RC out='$OUT' log='$(cat "$SB/log")'"
fi

# A length past what the partition holds: kept for the next boot (rc 1).
blob "$SB/part" "$SB/settings.tgz"
printf 'OPENIPC-OVL1%012d' 999999 | dd of="$SB/part" conv=notrunc 2>/dev/null
carry "$SB/part"
if [ "$RC" -eq 1 ] && ! grep -q flash_eraseall "$SB/log"; then
	ok "a short read keeps the blob for the next boot, nothing erased"
else
	bad "short read, rc=$RC out='$OUT' log='$(cat "$SB/log")'"
fi

# No RAM for the archive: kept for the next boot too.
blob "$SB/part" "$SB/settings.tgz"
TMPFS_FAILS=1 carry "$SB/part"
if [ "$RC" -eq 1 ] && ! grep -q flash_eraseall "$SB/log"; then
	ok "no tmpfs: the blob is kept for the next boot, nothing erased"
else
	bad "tmpfs failure, rc=$RC out='$OUT' log='$(cat "$SB/log")'"
fi

head -c 196608 /dev/zero | tr '\000' '\377' > "$SB/part"
carry "$SB/part"
[ ! -s "$SB/log" ] && [ -z "$OUT" ] \
	&& ok "no blob: rootfs_data is left to the usual mount" \
	|| bad "without a blob nothing may be touched, log='$(cat "$SB/log")'"

# Drift: the carry-over runs only where the alias guard allows, and a blob it
# kept sends init to a RAM overlay rather than the jffs2 path that formats.
call=$(sed -n '/aliased=false/,/elif ! mount -t jffs2/p' "$SRC")
if echo "$call" | grep -q 'flash_aliased' && echo "$call" | grep -q '! \$aliased' &&
	echo "$call" | awk '/flash_aliased/ && !a {a=NR} /overlay_carry_in/ && !c {c=NR} END {exit !(a && c && a < c)}'; then
	ok "the carry-over runs after the alias check, and only on flash that is not aliased"
else
	bad "overlay_carry_in must come after flash_aliased and be skipped on aliased flash in $SRC"
fi
if echo "$call" | grep -q 'carried" = 1' && echo "$call" | grep -q 'mount -t tmpfs tmpfs /overlay'; then
	ok "a kept blob boots on a RAM overlay"
else
	bad "a carry-over kept for the next boot must not reach the jffs2 mount in $SRC"
fi

# ---------------------------------------------------------------------------
# Part 4: flash_aliased() on a kernel without partition offsets in sysfs (3.x).
#
# The partitions' positions then come from their order. A 16 MB layout on an
# 8 MB chip that wraps past its end: the block at 8 MB reads as block 0, so the
# answer is "aliased". The split layout lists "firmware" before the kernel,
# rootfs and rootfs_data it holds; taken as one more partition in a row it
# pushed them all past the chip, and the check never looked at 8 MB.
sed -n '/^flash_aliased() {/,/^}/p' "$SRC" |
	sed -e "s|/proc/mtd|$SB/proc/mtd|g" -e "s|/sys/class/mtd|$SB/sys/class/mtd|g" \
		-e "s|if=/dev/|if=$SB/dev/|g" > "$SB/alias.sh"
[ -s "$SB/alias.sh" ] || bad "flash_aliased() not found in $SRC"
# shellcheck disable=SC1091
. "$SB/alias.sh"

# mtd_layout "name:offset:size"...: /proc/mtd and one file per partition, the
# chip's 8 MB repeated across the 16 MB, block 0 marked.
mtd_layout() {
	local i=0 spec name off size
	rm -rf "$SB/proc" "$SB/dev" "$SB/sys"; mkdir -p "$SB/proc" "$SB/dev" "$SB/sys/class/mtd"
	head -c 65536 /dev/zero | tr '\000' 'B' > "$SB/block0"
	printf 'dev:    size   erasesize  name\n' > "$SB/proc/mtd"
	for spec in "$@"; do
		name=${spec%%:*}; spec=${spec#*:}; off=$((${spec%%:*})); size=$((${spec#*:}))
		printf 'mtd%d: %08x 00010000 "%s"\n' "$i" "$size" "$name" >> "$SB/proc/mtd"
		truncate -s "$size" "$SB/dev/mtd$i"
		# the chip's block 0 wherever this partition covers 0 or 8 MB
		for at in 0 $((0x800000)); do
			[ "$at" -ge "$off" ] && [ "$at" -lt $((off + size)) ] &&
				dd if="$SB/block0" of="$SB/dev/mtd$i" bs=65536 seek=$(((at - off) / 65536)) conv=notrunc 2>/dev/null
		done
		i=$((i + 1))
	done
}
M16=0x1000000
mtd_layout boot:0:0x40000 env:0x40000:0x10000 firmware:0x50000:$((M16 - 0x50000)) \
	kernel:0x50000:0x1e0000 rootfs:0x230000:0x280000 rootfs_data:0x4b0000:$((M16 - 0x4b0000))
if flash_aliased; then
	ok "split layout, no sysfs offsets: a 16 MB layout on a mirrored 8 MB chip is found aliased"
else
	bad "split layout without sysfs offsets: the mirror at 8 MB must be found"
fi
mtd_layout boot:0:0x40000 env:0x40000:0x10000 kernel:0x50000:0x200000 \
	rootfs:0x250000:0x500000 firmware:0x50000:0x700000 rootfs_data:0x750000:$((M16 - 0x750000))
if flash_aliased; then
	ok "fixed slots, no sysfs offsets: the same mirror is found past the firmware alias"
else
	bad "fixed slots without sysfs offsets: the mirror at 8 MB must be found"
fi
# Not mirrored: block 0 only at 0.
mtd_layout boot:0:0x40000 env:0x40000:0x10000 firmware:0x50000:$((M16 - 0x50000)) \
	kernel:0x50000:0x1e0000 rootfs:0x230000:0x280000 rootfs_data:0x4b0000:$((M16 - 0x4b0000))
# firmware (mtd2) and rootfs_data (mtd5) both reach 8 MB: neither mirrors
head -c $((M16 - 0x50000)) /dev/zero | tr '\000' '\377' > "$SB/dev/mtd2"
head -c $((M16 - 0x4b0000)) /dev/zero | tr '\000' '\377' > "$SB/dev/mtd5"
if ! flash_aliased; then
	ok "split layout, no sysfs offsets: a chip that does not wrap is not aliased"
else
	bad "split layout without sysfs offsets: an unwrapped chip must not be called aliased"
fi

# ---------------------------------------------------------------------------
# Part 5: flash_aliased() with Linux 6.12 recursive DT subpartitions.
# Subpartitions live beneath firmware (mtd2) in sysfs, so their /offset is
# relative to mtd2 (kernel starts at 0 within firmware, 0x50000 on flash).
mtd_nested_layout() {
	local i=0 spec name off size rel dev_dir
	rm -rf "$SB/proc" "$SB/dev" "$SB/sys"
	mkdir -p "$SB/proc" "$SB/dev" "$SB/sys/class/mtd" "$SB/sys/devices/mtd/mtd2"
	head -c 65536 /dev/zero | tr '\000' 'B' > "$SB/block0"
	printf 'dev:    size   erasesize  name\n' > "$SB/proc/mtd"
	for spec in "$@"; do
		name=${spec%%:*}; spec=${spec#*:}; off=$((${spec%%:*})); size=$((${spec#*:}))
		printf 'mtd%d: %08x 00010000 "%s"\n' "$i" "$size" "$name" >> "$SB/proc/mtd"
		truncate -s "$size" "$SB/dev/mtd$i"
		for at in 0 $((0x800000)); do
			[ "$at" -ge "$off" ] && [ "$at" -lt $((off + size)) ] &&
				dd if="$SB/block0" of="$SB/dev/mtd$i" bs=65536 seek=$(((at - off) / 65536)) conv=notrunc 2>/dev/null
		done
		if [ "$i" -ge 3 ]; then
			rel=$((off - 0x50000))
			dev_dir="$SB/sys/devices/mtd/mtd2/mtd$i"
		else
			rel=$off
			dev_dir="$SB/sys/devices/mtd/mtd$i"
		fi
		mkdir -p "$dev_dir"
		echo "$rel" > "$dev_dir/offset"
		ln -s "$dev_dir" "$SB/sys/class/mtd/mtd$i"
		i=$((i + 1))
	done
}
mtd_nested_layout boot:0:0x40000 env:0x40000:0x10000 firmware:0x50000:$((M16 - 0x50000)) \
	kernel:0x50000:0x1e0000 rootfs:0x230000:0x280000 rootfs_data:0x4b0000:$((M16 - 0x4b0000))
# Give child mtd3 (kernel, sysfs offset=0) non-block0 bytes so mis-picking it as
# head_dev would break the block-0 comparison against the mirror in mtd2.
printf 'KRNL' | dd of="$SB/dev/mtd3" bs=1 conv=notrunc 2>/dev/null
if flash_aliased; then
	ok "nested DT subpartitions: parent ../offset walked, head_dev stays at mtd0, mirror detected"
else
	bad "nested DT subpartitions: aliased 8 MB mirror not detected"
fi
head -c $((M16 - 0x50000)) /dev/zero | tr '\000' '\377' > "$SB/dev/mtd2"
head -c $((M16 - 0x4b0000)) /dev/zero | tr '\000' '\377' > "$SB/dev/mtd5"
if ! flash_aliased; then
	ok "nested DT subpartitions: unwrapped flash is not called aliased"
else
	bad "nested DT subpartitions: unwrapped flash must not be called aliased"
fi

# ---------------------------------------------------------------------------
# Part 6: settings where the other kind of overlayfs keeps them. The 3.x
# vendor kernels use /overlay itself, mainline /overlay/root and /overlay/work.
# The functions run for real in the sandbox. A device node takes root, so a
# FIFO stands for one here; "console" is one that is no deletion mark.
L=$SB/lay
mark_rdev() { case "$1" in *console) echo 5,1 ;; *) echo 0,0 ;; esac; }
sed -n '/^overlay_work_is_kernels() {/,/^mount -t proc /p' "$SRC" | sed '$d' |
	sed -e "s|/overlay|$L|g" -e "s|/mnt|$SB/mnt|g" -e 's|type=c$|type=p|' \
		-e "s/ls -ln \"\$e\" | awk '{ print \$5 \$6 }'/mark_rdev \"\$e\"/" > "$SB/lay.sh"
grep -q 'mark_rdev "$e"' "$SB/lay.sh" && grep -q 'type=p' "$SB/lay.sh" || bad "part 6 did not find its functions"
# shellcheck disable=SC1091
. "$SB/lay.sh"

# Every change to the filesystem counts as one step, and after step $CUT none
# happens any more: the state a power cut there leaves, or a flash that is full.
CUT=999
step() { echo >> "$SB/steps"; [ "$(wc -l < "$SB/steps")" -le "$CUT" ]; }
mv() { step && command mv "$@"; }
rm() { step && command rm "$@"; }
ln() { step && command ln "$@"; }
mkdir() { step && command mkdir "$@"; }
rmdir() { step && command rmdir "$@"; }
mknod() { step && mkfifo "$1"; }
mount() { [ "$2" = tmpfs ] && return 0; command rm -rf "$L.flash"; command mv "$L" "$L.flash"; command mv "$SB/mnt" "$L"; command mkdir "$SB/mnt"; }
umount() { :; }
carry_report() { REPORT=$1; }
run_cut() { CUT=$1; : > "$SB/steps"; shift; "$@" > /dev/null 2>&1; local rc=$?; CUT=999; : > "$SB/steps"; return $rc; }

fresh_lay() { command rm -rf "$L" "$L.flash" "$SB/mnt"; command mkdir -p "$L" "$SB/mnt"; : > "$L/$OVERLAY_MARK"; }
fill() {
	command mkdir -p "$1/etc" "$1/root" "$1/usr/bin" "$1/work/work" "$1/dev"
	echo pw > "$1/etc/shadow"; echo hist > "$1/root/.ash_history"; echo mine > "$1/work/notes"
	echo tool > "$1/usr/bin/tool"; echo hidden > "$1/.hidden"; command ln -s nowhere "$1/dangling"
	mkfifo "$1/dev/console"
}
old_lay() { fresh_lay; fill "$L"; command ln -s "(overlay-whiteout)" "$L/etc/gone"; command ln -s "(overlay-whiteout)" "$L/usr/a b"; }
new_lay() {
	fresh_lay; command mkdir -p "$L/root" "$L/work"; command mkdir -m 0 "$L/work/work"
	fill "$L/root"; mkfifo "$L/root/etc/gone" "$L/root/usr/a b"
}
filled() {
	[ "$(cat "$1/etc/shadow" 2>&1)" = pw ] && [ -f "$1/root/.ash_history" ] && [ -f "$1/usr/bin/tool" ] &&
		[ "$(cat "$1/work/notes" 2>&1)" = mine ] && [ -f "$1/.hidden" ] && [ -L "$1/dangling" ] && [ -p "$1/dev/console" ]
}
no_rest() { [ -z "$(find "$L" ! -readable -prune -o \( -name '.upper.*' -o -name .whiteout -o -name .work.new -o -name '*.aside' \) -print 2>/dev/null)" ] && [ -f "$L/$OVERLAY_MARK" ]; }
is_new() {
	filled "$L/root" && no_rest && overlay_work_is_kernels && [ ! -e "$L/etc" ] && [ ! -e "$L/.hidden" ] &&
		[ -p "$L/root/etc/gone" ] && [ -p "$L/root/usr/a b" ]
}
is_old() {
	filled "$L" && no_rest && ! overlay_work_is_kernels && [ ! -e "$L/root/etc" ] &&
		[ "$(readlink "$L/etc/gone")" = "(overlay-whiteout)" ] && [ "$(readlink "$L/usr/a b")" = "(overlay-whiteout)" ]
}
check() { if "$1"; then ok "$2"; else bad "$2"; find "$L"; fi; }

old_lay; run_cut 999 overlay_to_subdirs; check is_new "a 3.x overlay moves to where mainline keeps it, its own /work and /root included"
run_cut 999 overlay_to_subdirs; check is_new "a mainline overlay is left alone by mainline"
new_lay; run_cut 999 overlay_from_subdirs; check is_old "a mainline overlay moves back for a 3.x kernel"
run_cut 999 overlay_from_subdirs; check is_old "a 3.x overlay with a /work is left alone by 3.x"

# Cut each move at every step, then boot either kernel.
every_cut() { # <layout> <move> <next move> <result> <what>
	local n=0 wrong=
	while :; do
		"$1"; run_cut "$n" "$2" && break
		run_cut 999 "$3" && "$4" || wrong="$wrong $n"
		n=$((n + 1))
		[ "$n" -lt 200 ] || { wrong="$wrong endless"; break; }
	done
	if [ -z "$wrong" ] && [ "$n" -gt 10 ]; then ok "$5, $n places"; else bad "$5: wrong after step$wrong of $n"; fi
}
every_cut old_lay overlay_to_subdirs overlay_to_subdirs is_new "a move to mainline's layout, cut short, is finished"
every_cut old_lay overlay_to_subdirs overlay_from_subdirs is_old "a move to mainline's layout, cut short, is taken back by 3.x"
every_cut new_lay overlay_from_subdirs overlay_from_subdirs is_old "a move to 3.x's layout, cut short, is finished"
every_cut new_lay overlay_from_subdirs overlay_to_subdirs is_new "a move to 3.x's layout, cut short, is taken back by mainline"

# A move that fails says so, the camera gets its password from RAM, and the
# flash still has everything for the next boot.
every_failure() { # <layout> <move> <kind> <where etc is> <result> <what>
	local n=0 wrong=
	while :; do
		"$1"; run_cut "$n" "$2" && break
		REPORT=; overlay_in_ram "$3" > /dev/null 2>&1
		[ "$(cat "$L$4/etc/shadow" 2>&1)" = pw ] && [ -f "$L$4/root/.ash_history" ] && [ -n "$REPORT" ] || wrong="$wrong $n"
		command rm -rf "$L"; command mv "$L.flash" "$L"
		run_cut 999 "$2" && "$5" || wrong="$wrong $n(next)"
		n=$((n + 1))
		[ "$n" -lt 200 ] || break
	done
	if [ -z "$wrong" ] && [ "$n" -gt 10 ]; then ok "$6, $n places"; else bad "$6: wrong after step$wrong of $n"; fi
}
every_failure old_lay overlay_to_subdirs subdirs /root is_new "mainline: a move that fails leaves a camera with its password"
every_failure new_lay overlay_from_subdirs top "" is_old "3.x: a move that fails leaves a camera with its password"
if [ "$(grep -c 'if ! overlay_from_subdirs && ! overlay_in_ram top; then' "$SRC")" = 1 ] &&
	[ "$(grep -c 'if ! overlay_to_subdirs && ! overlay_in_ram subdirs; then' "$SRC")" = 1 ]; then
	ok "init looks at what the move returned"
else
	bad "init has to fall back to RAM when a move fails"
fi

fresh_lay; run_cut 999 overlay_to_subdirs
if [ "$(ls -A "$L")" = "$OVERLAY_MARK" ]; then ok "an empty overlay is left alone"; else bad "an empty overlay was changed"; fi
fresh_lay; echo x > "$L/.hidden"; run_cut 999 overlay_to_subdirs
[ -f "$L/root/.hidden" ] && ok "a hidden file alone is moved" || bad "a hidden file alone was left behind"
fresh_lay; command ln -s nowhere "$L/link"; run_cut 999 overlay_to_subdirs
[ -L "$L/root/link" ] && ok "a link to nowhere alone is moved" || bad "a link to nowhere alone was left behind"
# Mainline cut short while it made its work directory anew: work is empty.
new_lay; command rmdir "$L/work/work"; run_cut 999 overlay_to_subdirs
[ -f "$L/root/etc/shadow" ] && [ ! -e "$L/root/root/etc" ] && ok "a mainline overlay with an empty work is left alone" ||
	bad "a mainline overlay with an empty work was moved"
# A 3.x kernel that could not move them has been writing at the top since.
new_lay; command mkdir "$L/etc"; echo newer > "$L/etc/shadow"; run_cut 999 overlay_from_subdirs
[ "$(cat "$L/etc/shadow")" = newer ] && [ -d "$L/root/etc" ] && ok "settings a 3.x kernel already uses are left alone" ||
	bad "settings a 3.x kernel already uses were replaced"
# A cut in the middle of a jffs2 rename leaves both names of a file.
old_lay; command mkdir "$L/.upper.new"; command ln "$L/.hidden" "$L/.upper.new/.hidden"; run_cut 999 overlay_to_subdirs
check is_new "a file with both its names after a cut is moved once"
unset -f mv rm ln mkdir rmdir mknod mount umount

echo
[ "$fail" -eq 0 ] && echo "All init overlay checks passed." || echo "$fail check(s) failed."
exit "$fail"
