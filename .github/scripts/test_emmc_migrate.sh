#!/bin/bash
# Tests for the SSH-driven emmc-migrate tool: stage 1 rewrites only the GPT tail
# (preserving userdata and all roles), stage 2 formats overlay/data, carries
# settings into the overlay upper layer and writes/verifies the inactive A/B
# slot before switching.
set -euo pipefail

SRC=${SRC:-general/overlay/usr/sbin/emmc-migrate}
[ -x "$SRC" ] || { echo "FAIL cannot find executable $SRC — run from repo root"; exit 1; }
command -v python3 >/dev/null || { echo "FAIL python3 required for GPT fixture"; exit 1; }

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=$((fail + 1)); }

mkdir -p "$T/sys" "$T/dev" "$T/bin" "$T/work" "$T/pkg" "$T/etc/network/interfaces.d" "$T/root/emmc-migrate" "$T/root"

# Stock 11-partition RV1109-like GPT on a sparse 4096 MiB image.
python3 - "$T/dev/mmcblk0" <<'PY'
import struct, sys, uuid, zlib
path = sys.argv[1]
SECTOR = 512
MIB = 1024 * 1024
LINUX_FS = uuid.UUID("0fc63daf-8483-4772-8e79-3d69d8477de4").bytes_le
def crc(b): return zlib.crc32(b) & 0xffffffff
def entry(name, first, last):
    nm = name.encode("utf-16-le")[:72].ljust(72, b"\0")
    return LINUX_FS + uuid.uuid4().bytes_le + struct.pack("<QQQ", first, last, 0) + nm
def header(cur, bak, first, last, guid, elba, ecrc):
    h = bytearray(b"EFI PART" + struct.pack("<IIIIQQQQ16sQIII", 0x10000, 92, 0, 0,
        cur, bak, first, last, guid, elba, 128, 128, ecrc))
    struct.pack_into("<I", h, 16, crc(bytes(h)))
    return bytes(h)
size_mib = 4096
with open(path, "wb") as f: f.truncate(size_mib * MIB)
entries = []
for name, lba, mib in [
    ("uboot_a", 0x4000, 4), ("uboot_b", 0x6000, 4), ("misc", 0x8000, 1),
    ("boot_a", 0x8800, 16), ("boot_b", 0x10800, 16),
    ("system_a", 0x18800, 736), ("system_b", 0x188800, 736),
    ("param", 0x2f8800, 64),
]:
    sec = mib * MIB // SECTOR
    entries.append(entry(name, lba, lba + sec - 1))
cur = 0x2f8800 + 64 * MIB // SECTOR
for name, mib in (("var", 12), ("update", 1024), ("userdata", 1280)):
    sec = mib * MIB // SECTOR
    entries.append(entry(name, cur, cur + sec - 1)); cur += sec
total = size_mib * MIB // SECTOR
eb = bytearray(128 * 128)
for i, e in enumerate(entries): eb[i*128:(i+1)*128] = e
ecrc = crc(bytes(eb)); guid = uuid.uuid4().bytes_le
with open(path, "r+b") as f:
    mbr = bytearray(SECTOR); mbr[510:512] = b"\x55\xaa"
    struct.pack_into("<B3sB3sII", mbr, 446, 0, b"\x00\x02\x00", 0xee, b"\xff\xff\xff", 1, total-1)
    f.seek(0); f.write(mbr)
    f.seek(SECTOR); f.write(header(1, total-1, 34, total-34, guid, 2, ecrc))
    f.seek(2*SECTOR); f.write(eb)
    f.seek((total-33)*SECTOR); f.write(eb)
    f.seek((total-1)*SECTOR); f.write(header(total-1, 1, 34, total-34, guid, total-33, ecrc))
PY

# Fake sysfs before migration.
mk_sys() { # num partname
    mkdir -p "$T/sys/mmcblk0p$1"
    printf 'DEVNAME=mmcblk0p%s\nPARTNAME=%s\n' "$1" "$2" > "$T/sys/mmcblk0p$1/uevent"
}
mk_sys 3 misc; mk_sys 4 boot_a; mk_sys 5 boot_b; mk_sys 6 system_a; mk_sys 7 system_b
mk_sys 8 param; mk_sys 9 var; mk_sys 10 update; mk_sys 11 userdata
# Fake partition devices; stage1 only checks mount paths, stage2 writes them.
for n in 3 4 5 6 7 8 9 10 11; do : > "$T/dev/mmcblk0p$n"; echo 2048 > "$T/sys/mmcblk0p$n/size"; done
printf 'console=ttyFIQ0 root=PARTUUID=x androidboot.slot_suffix=_a\n' > "$T/cmdline"
: > "$T/mounts"
printf 'wlan settings\n' > "$T/etc/wlan.conf"
printf 'custom eth0\n' > "$T/etc/network/interfaces.d/eth0"
printf 'custom stop\n' > "$T/etc/rc.local.stop"
printf 'key material\n' > "$T/root/dropbear_key"
printf 'tool copy\n' > "$T/root/emmc-migrate/emmc-migrate"

# Valid package fixture.
dd if=/dev/zero of="$T/pkg/boot.img.rv1109" bs=1024 count=64 2>/dev/null
printf '414e44524f494421' | xxd -r -p | dd of="$T/pkg/boot.img.rv1109" bs=1 conv=notrunc 2>/dev/null
# Android boot v0: kernel_size=32768 LE, page_size=2048 LE, non-empty payload.
printf '\x00\x80\x00\x00' | dd of="$T/pkg/boot.img.rv1109" bs=1 seek=8 conv=notrunc 2>/dev/null
printf '\x00\x08\x00\x00' | dd of="$T/pkg/boot.img.rv1109" bs=1 seek=36 conv=notrunc 2>/dev/null
printf '0000a0e1' | xxd -r -p | dd of="$T/pkg/boot.img.rv1109" bs=1 seek=2048 conv=notrunc 2>/dev/null
dd if=/dev/zero of="$T/pkg/rootfs.ext4.rv1109" bs=1024 count=128 2>/dev/null
printf '\x53\xef' | dd of="$T/pkg/rootfs.ext4.rv1109" bs=1 seek=1080 conv=notrunc 2>/dev/null
cat > "$T/pkg/emmc.manifest" <<'EOF'
FORMAT=1
BOOT_TYPE=android
ROOTFS_TYPE=ext4
BOOT_IMAGE=boot.img.rv1109
ROOTFS_IMAGE=rootfs.ext4.rv1109
EOF
(cd "$T/pkg" && md5sum emmc.manifest > emmc.manifest.md5sum &&
    md5sum boot.img.rv1109 > boot.img.rv1109.md5sum &&
    md5sum rootfs.ext4.rv1109 > rootfs.ext4.rv1109.md5sum &&
    tar cf - . | gzip > "$T/archive.tgz")

cat > "$T/bin/show-slot" <<'EOF'
#!/bin/sh
if [ "$1" = show ]; then
    echo "slot_a priority=15 tries=0 successful=1"
    echo "slot_b priority=14 tries=0 successful=1"
    exit 0
fi
exit 0
EOF
chmod +x "$T/bin/show-slot"
env_common() {
    env EMMC_DEV="$T/dev/mmcblk0" SYS_BLOCK="$T/sys" DEV_ROOT="$T/dev" \
        CMDLINE_FILE="$T/cmdline" MOUNTS_FILE="$T/mounts" ETC_DIR="$T/etc" \
        ROOT_DIR="$T/root" EMMC_MIGRATE_WORK="$T/work" TMPDIR="$T" \
        PATH="$T/bin:$PATH" "$@"
}

# Dry run must not touch GPT.
cp "$T/dev/mmcblk0" "$T/gpt.before"
out=$(env_common sh "$SRC" --archive "$T/archive.tgz" --slot-misc "$T/bin/show-slot" 2>&1) || true
if printf '%s' "$out" | grep -q 'dry run' && cmp -s "$T/dev/mmcblk0" "$T/gpt.before"; then
    ok "emmc-migrate: dry run leaves GPT untouched"
else
    bad "emmc-migrate dry run: out='$out'"
fi
out=$(env_common sh "$SRC" --overlay-mib 0 --archive "$T/archive.tgz" --slot-misc "$T/bin/show-slot" --yes 2>&1) || true
if printf '%s' "$out" | grep -q 'overlay size must be greater than 0' &&
    cmp -s "$T/dev/mmcblk0" "$T/gpt.before"; then
    ok "emmc-migrate: a zero overlay size is refused before GPT writes"
else
    bad "emmc-migrate zero overlay: out='$out'"
fi

# A mounted removed partition aborts before writing GPT.
printf '%s/dev/mmcblk0p10 %s/update ext4 rw 0 0\n' "$T" "$T" > "$T/mounts"
if ! env_common sh "$SRC" --archive "$T/archive.tgz" --slot-misc "$T/bin/show-slot" --yes >/dev/null 2>&1; then
    cmp -s "$T/dev/mmcblk0" "$T/gpt.before" &&
        ok "emmc-migrate: mounted var/update partition refuses migration" ||
        bad "emmc-migrate changed GPT despite refusal"
else
    bad "emmc-migrate accepted a mounted update partition"
fi
: > "$T/mounts"

# Stage 1: rewrite GPT tail, preserve userdata and package on persistent work.
env_common sh "$SRC" --archive "$T/archive.tgz" --slot-misc "$T/bin/show-slot" --yes >/dev/null
python3 - "$T/dev/mmcblk0" <<'PY'
import os, struct, sys
path = sys.argv[1]
with open(path, "rb") as f:
    f.seek(2 * 512); raw = f.read(128 * 128)
entries = []
for i in range(128):
    b = raw[i*128:(i+1)*128]
    if b[:16] == b"\0" * 16: continue
    first, last = struct.unpack_from("<QQ", b, 32)
    name = b[56:128].decode("utf-16-le").split("\0", 1)[0]
    entries.append((i, name, first, last))
names = [e[1] for e in entries]
assert "overlay" in names and "data" in names and "userdata" in names
assert "var" not in names and "update" not in names
by = {e[1]: e for e in entries}
assert (by["overlay"][3] - by["overlay"][2] + 1) * 512 // 1048576 == 256
assert by["data"][3] == by["userdata"][2] - 1
assert by["userdata"][0] == 10 and by["overlay"][0] == 8 and by["data"][0] == 9
assert (by["system_a"][3] - by["system_a"][2] + 1) * 512 // 1048576 == 736
total = os.path.getsize(path) // 512
with open(path, "rb") as f:
    f.seek((total - 1) * 512)
    assert f.read(8) == b"EFI PART"
PY
[ -f "$T/work/fw.tgz" ] && [ -f "$T/work/pkg/emmc.manifest" ] &&
    ok "emmc-migrate stage 1: GPT tail migrated, userdata kept, package persisted" ||
    bad "emmc-migrate stage 1 did not persist package"

# After reboot the kernel exposes the new labels in the same GPT slots as
# stock var/update; simulate them (p9 overlay, p10 data, p11 userdata kept).
rm -rf "$T/sys/mmcblk0p9" "$T/sys/mmcblk0p10" "$T/sys/mmcblk0p11"
mk_sys 9 overlay; mk_sys 10 data; mk_sys 11 userdata
for n in 9 10 11; do : > "$T/dev/mmcblk0p$n"; echo 2048 > "$T/sys/mmcblk0p$n/size"; done
# p5/p6 are boot_b/system_b targets; make enough room for fixture images.
echo 32768 > "$T/sys/mmcblk0p5/size"
echo 1507328 > "$T/sys/mmcblk0p6/size"
: > "$T/dev/mmcblk0p5"; : > "$T/dev/mmcblk0p6"

# Stage 2 stubs.
cat > "$T/bin/mkfs.ext4" <<'EOF'
#!/bin/sh
echo "mkfs.ext4 $*" >> "$STUB_LOG"
exit 0
EOF
cat > "$T/bin/mount" <<'EOF'
#!/bin/bash
echo "mount $*" >> "$STUB_LOG"
target="${@: -1}"
rmdir "$target" 2>/dev/null || rm -rf "$target"
ln -s "$STUB_OVERLAY_FS" "$target"
exit 0
EOF
cat > "$T/bin/umount" <<'EOF'
#!/bin/sh
echo "umount $*" >> "$STUB_LOG"
exit 0
EOF
cat > "$T/bin/sync" <<'EOF'
#!/bin/sh
exit 0
EOF
cat > "$T/bin/reboot" <<'EOF'
#!/bin/sh
echo reboot >> "$STUB_LOG"
exit 0
EOF
cat > "$T/bin/slot-misc" <<'EOF'
#!/bin/sh
echo "slot-misc $*" >> "$STUB_LOG"
if [ "$1" = show ]; then
    if [ -n "${STUB_SLOT_UNSUCCESSFUL:-}" ]; then
        echo "slot_a priority=15 tries=7 successful=0"
        echo "slot_b priority=14 tries=0 successful=1"
    else
        echo "slot_a priority=15 tries=0 successful=1"
        echo "slot_b priority=14 tries=0 successful=1"
    fi
fi
exit 0
EOF
chmod +x "$T/bin/"*
STUB_LOG="$T/STUB_LOG"
: > "$STUB_LOG"
mkdir -p "$T/overlayfs"

# Stage 2 refuses to format a mounted overlay/data partition.
printf '%s/dev/mmcblk0p9 %s/overlay-mnt ext4 rw 0 0\n' "$T" "$T" > "$T/mounts"
out=$(env_common STUB_LOG="$STUB_LOG" STUB_OVERLAY_FS="$T/overlayfs" \
    sh "$SRC" --slot-misc "$T/bin/slot-misc" --yes 2>&1) || true
if printf '%s' "$out" | grep -q 'is mounted; unmount it' &&
    ! grep -q '^mkfs\.ext4' "$STUB_LOG" &&
    [ ! -s "$T/dev/mmcblk0p5" ] && [ ! -s "$T/dev/mmcblk0p7" ]; then
    ok "emmc-migrate stage 2: mounted overlay partition refuses to format"
else
    bad "emmc-migrate mounted overlay: out='$out' log='$(cat "$STUB_LOG")'"
fi
: > "$T/mounts"

# Stage 2 also refuses a mounted inactive boot/system target.
: > "$STUB_LOG"
printf '%s/dev/mmcblk0p5 %s/boot-mnt ext4 rw 0 0\n' "$T" "$T" > "$T/mounts"
out=$(env_common STUB_LOG="$STUB_LOG" STUB_OVERLAY_FS="$T/overlayfs" \
    sh "$SRC" --slot-misc "$T/bin/slot-misc" --yes 2>&1) || true
if printf '%s' "$out" | grep -q 'is mounted; unmount it before writing the inactive slot' &&
    ! grep -q '^mkfs\.ext4' "$STUB_LOG" &&
    ! grep -q 'slot-misc invalidate-other' "$STUB_LOG" &&
    [ ! -s "$T/dev/mmcblk0p5" ] && [ ! -s "$T/dev/mmcblk0p7" ]; then
    ok "emmc-migrate stage 2: mounted inactive slot target refuses to write"
else
    bad "emmc-migrate mounted inactive target: out='$out' log='$(cat "$STUB_LOG")'"
fi
: > "$T/mounts"

# Contradictory slot suffix and root partition names must refuse before stage 2.
printf 'console=ttyFIQ0 root=/dev/mmcblk0p7 androidboot.slot_suffix=_a\n' > "$T/cmdline"
out=$(env_common STUB_LOG="$STUB_LOG" STUB_OVERLAY_FS="$T/overlayfs" \
    sh "$SRC" --slot-misc "$T/bin/slot-misc" --yes 2>&1) || true
if printf '%s' "$out" | grep -q 'boot arguments disagree' &&
    ! grep -q '^mkfs\.ext4' "$STUB_LOG" &&
    [ ! -s "$T/dev/mmcblk0p5" ] && [ ! -s "$T/dev/mmcblk0p7" ]; then
    ok "emmc-migrate: contradictory slot suffix/root partition is refused"
else
    bad "emmc-migrate contradiction: out='$out' log='$(cat "$STUB_LOG")'"
fi
printf 'console=ttyFIQ0 root=PARTUUID=x androidboot.slot_suffix=_a\n' > "$T/cmdline"

: > "$STUB_LOG"
out=$(env_common STUB_LOG="$STUB_LOG" STUB_OVERLAY_FS="$T/overlayfs" \
    STUB_SLOT_UNSUCCESSFUL=1 sh "$SRC" --slot-misc "$T/bin/slot-misc" --yes 2>&1) || true
if printf '%s' "$out" | grep -q 'not marked successful=1' &&
    ! grep -q '^mkfs\.ext4' "$STUB_LOG" &&
    ! grep -q 'slot-misc invalidate-other' "$STUB_LOG" &&
    [ ! -s "$T/dev/mmcblk0p5" ] && [ ! -s "$T/dev/mmcblk0p7" ]; then
    ok "emmc-migrate stage 2: unconfirmed running slot refuses before formatting"
else
    bad "emmc-migrate unconfirmed slot: out='$out' log='$(cat "$STUB_LOG")'"
fi

env_common STUB_LOG="$STUB_LOG" STUB_OVERLAY_FS="$T/overlayfs" \
    sh "$SRC" --slot-misc "$T/bin/slot-misc" --yes >/dev/null
if [ -f "$T/overlayfs/.openipc-overlay" ] &&
    [ "$(cat "$T/overlayfs/root/etc/wlan.conf" 2>/dev/null)" = "wlan settings" ] &&
    [ "$(cat "$T/overlayfs/root/etc/network/interfaces.d/eth0" 2>/dev/null)" = "custom eth0" ] &&
    [ "$(cat "$T/overlayfs/root/etc/rc.local.stop" 2>/dev/null)" = "custom stop" ] &&
    [ "$(cat "$T/overlayfs/root/root/dropbear_key" 2>/dev/null)" = "key material" ] &&
    [ ! -e "$T/overlayfs/root/root/emmc-migrate" ] &&
    grep -q 'mkfs.ext4 -F -L openipc-overlay' "$STUB_LOG" &&
    grep -q 'mkfs.ext4 -F -L openipc-data' "$STUB_LOG"; then
    ok "emmc-migrate stage 2: formats overlay/data and copies whitelisted settings into overlay upper"
else
    bad "emmc-migrate stage 2 overlay copy failed: log='$(cat "$STUB_LOG")' files='$(find "$T/overlayfs" -type f 2>/dev/null)'"
fi
inv=$(grep -n '^slot-misc invalidate-other$' "$STUB_LOG" | cut -d: -f1)
oth=$(grep -n '^slot-misc other$' "$STUB_LOG" | cut -d: -f1)
if cmp -s "$T/dev/mmcblk0p5" "$T/pkg/boot.img.rv1109" &&
    cmp -s "$T/dev/mmcblk0p7" "$T/pkg/rootfs.ext4.rv1109" &&
    [ ! -s "$T/dev/mmcblk0p6" ] &&
    [ -n "$inv" ] && [ -n "$oth" ] && [ "$inv" -lt "$oth" ]; then
    ok "emmc-migrate stage 2: invalidates slot record, writes/verifies inactive slot B, switches slot"
else
    bad "emmc-migrate stage 2 inactive-slot write/switch failed: p5=$(stat -c %s "$T/dev/mmcblk0p5") p6=$(stat -c %s "$T/dev/mmcblk0p6") p7=$(stat -c %s "$T/dev/mmcblk0p7") log='$(cat "$STUB_LOG")'"
fi

echo
[ "$fail" -eq 0 ] && echo "All emmc-migrate checks passed." || echo "$fail check(s) failed."
exit "$fail"
