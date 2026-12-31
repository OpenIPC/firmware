#!/usr/bin/env python3
"""OpenIPC eMMC partition layout tool.

The layout contract used by OpenIPC/eMMC is GPT PARTNAME labels, independent
of the SoC:

  boot_a / boot_b        boot images (Android boot, FIT or uImage)
  system_a / system_b    rootfs images (ext4)
  misc                   slot metadata for the platform slot backend
  overlay                ext4 OpenIPC settings overlay (overlayfs upper)
  data                   recordings and user data
  factory / param        MAC, serial and calibration data (preserved)

Two operations are supported:

* migrate --device DEV --keep N
    Keep the first N existing GPT partitions byte-for-byte (the stock
    bootloader/boot/system/factory partitions) and replace everything after
    them with `overlay` and `data`. This is the safe path for an existing
    Rockchip RV1109/RV1126 eMMC layout (keep 8: uboot_a, uboot_b, misc,
    boot_a, boot_b, system_a, system_b, param).

* create --device DEV --size-mib N
    Create a complete standard OpenIPC eMMC A/B layout on a blank device or
    image: uboot_a, uboot_b, misc, boot_a, boot_b, system_a, system_b,
    factory, overlay, data.

Without --apply the planned table is only printed. With --apply the primary
and backup GPT are written and CRCs computed. The tool is deliberately
host-side: repartitioning is an explicit provisioning/migration step, never
something sysupgrade does on a live camera.
"""
from __future__ import annotations

import argparse
import os
import stat
import struct
import sys
import uuid
import zlib
from dataclasses import dataclass
from typing import Iterable

SECTOR = 512
NUM_ENTRIES = 128
ENTRY_SIZE = 128
HEADER_SIZE = 92
LINUX_FS = uuid.UUID("0fc63daf-8483-4772-8e79-3d69d8477de4")
MIB = 1024 * 1024


@dataclass
class Entry:
    type_guid: bytes
    unique_guid: bytes
    first_lba: int
    last_lba: int
    attrs: int
    name: str

    @property
    def sectors(self) -> int:
        return self.last_lba - self.first_lba + 1


def _crc(data: bytes) -> int:
    return zlib.crc32(data) & 0xFFFFFFFF


def _align_up(value: int, align: int) -> int:
    return ((value + align - 1) // align) * align


def _align_down(value: int, align: int) -> int:
    return (value // align) * align


def _guid_le(value: uuid.UUID | bytes) -> bytes:
    if isinstance(value, bytes):
        value = uuid.UUID(bytes_le=value)
    return value.bytes_le


def entry_pack(e: Entry) -> bytes:
    name = e.name.encode("utf-16-le")[:72].ljust(72, b"\0")
    return (
        e.type_guid
        + e.unique_guid
        + struct.pack("<QQQ", e.first_lba, e.last_lba, e.attrs)
        + name
    )


def entry_unpack(raw: bytes) -> Entry | None:
    if len(raw) < 128 or raw[:16] == b"\0" * 16:
        return None
    f_lba, l_lba, attrs = struct.unpack_from("<QQQ", raw, 32)
    name = raw[56:128].decode("utf-16-le", errors="replace").split("\0", 1)[0]
    return Entry(raw[:16], raw[16:32], f_lba, l_lba, attrs, name)


def entry_new(name: str, first: int, last: int) -> Entry:
    return Entry(LINUX_FS.bytes_le, uuid.uuid4().bytes_le, first, last, 0, name)


def header_pack(current: int, backup: int, first_usable: int, last_usable: int,
                disk_guid: bytes, entries_lba: int, entries_crc: int) -> bytes:
    h = bytearray(
        b"EFI PART"
        + struct.pack(
            "<IIIIQQQQ16sQIII",
            0x00010000,
            HEADER_SIZE,
            0,
            0,
            current,
            backup,
            first_usable,
            last_usable,
            disk_guid,
            entries_lba,
            NUM_ENTRIES,
            ENTRY_SIZE,
            entries_crc,
        )
    )
    struct.pack_into("<I", h, 16, _crc(bytes(h)))
    assert len(h) == HEADER_SIZE
    return bytes(h)


@dataclass
class Gpt:
    disk_guid: bytes
    entries: list[Entry]
    first_usable: int
    last_usable: int
    total_sectors: int


def parse_gpt(blob: bytes) -> Gpt:
    if len(blob) < 2 * SECTOR:
        raise ValueError("image/device is too small for GPT")
    lba1 = blob[SECTOR:SECTOR * 2]
    if lba1[:8] != b"EFI PART":
        raise ValueError("no GPT header at LBA 1")
    (_rev, hsize, _crc0, _res, _cur, _bak, first, last, disk_guid,
     entries_lba, num, esize, _ecrc) = struct.unpack_from("<IIIIQQQQ16sQIII", lba1, 8)
    if hsize < HEADER_SIZE or esize != ENTRY_SIZE:
        raise ValueError("unsupported GPT header/entry size")
    raw = blob[entries_lba * SECTOR:entries_lba * SECTOR + num * esize]
    entries = []
    for i in range(num):
        e = entry_unpack(raw[i * esize:(i + 1) * esize])
        if e is not None:
            entries.append(e)
    if not entries:
        return Gpt(disk_guid, [], first, last, 0)
    return Gpt(disk_guid, entries, first, last, 0)


def _read_image(path: str, sector_size: int = SECTOR) -> tuple[bytes, int, bool]:
    st = os.stat(path)
    is_block = stat.S_ISBLK(st.st_mode)
    if is_block:
        with open(path, "rb") as f:
            size = os.lseek(f.fileno(), 0, os.SEEK_END)
        sectors = size // sector_size
    else:
        sectors = st.st_size // sector_size
    head = 34 * sector_size
    with open(path, "rb") as f:
        first = f.read(head)
    return first, sectors, is_block


def read_gpt(path: str) -> tuple[Gpt, bytes, int, bool]:
    blob, sectors, is_block = _read_image(path)
    g = parse_gpt(blob)
    g.total_sectors = sectors
    return g, blob[:SECTOR], sectors, is_block


def plan_migrate(g: Gpt, total: int, overlay_mib: int,
                 remove_labels: Iterable[str] = ("var", "update"),
                 sector_size: int = SECTOR) -> list[Entry]:
    remove = set(remove_labels)
    kept: list[Entry] = []
    removed: list[Entry] = []
    for e in g.entries:
        (removed if e.name in remove else kept).append(e)
    if not removed:
        raise ValueError(
            f"no removable partitions matching {','.join(sorted(remove))}; "
            "pass --remove-labels")
    for a in kept:
        for b in kept:
            if a is not b and a.first_lba <= b.last_lba and b.first_lba <= a.last_lba:
                raise ValueError(f"kept partitions overlap: {a.name} / {b.name}")
    entry_sectors = _align_up(NUM_ENTRIES * ENTRY_SIZE, sector_size) // sector_size
    first_usable = 2 + entry_sectors
    last_usable = total - 2 - entry_sectors
    align = MIB // sector_size
    # Find the largest aligned free gap in the space left by removed partitions.
    cursor = first_usable
    best = (0, 0, -1)  # length, start, end
    for e in sorted(kept, key=lambda x: x.first_lba):
        if e.first_lba > cursor:
            s = _align_up(cursor, align)
            end = e.first_lba - 1
            if end >= s and end - s + 1 > best[0]:
                best = (end - s + 1, s, end)
        if e.last_lba + 1 > cursor:
            cursor = e.last_lba + 1
    if last_usable >= cursor:
        s = _align_up(cursor, align)
        end = last_usable
        if end >= s and end - s + 1 > best[0]:
            best = (end - s + 1, s, end)
    overlay_sectors = overlay_mib * MIB // sector_size
    min_data = 64 * MIB // sector_size
    if best[0] < overlay_sectors + min_data:
        raise ValueError(
            f"no free gap large enough for overlay ({overlay_mib} MiB) + data (>=64 MiB); "
            f"largest gap is {best[0] * sector_size // MIB} MiB")
    start, end = best[1], best[2]
    overlay = entry_new("overlay", start, start + overlay_sectors - 1)
    data = entry_new("data", overlay.last_lba + 1, end)
    # Reuse the removable entries' exact GPT slots so surviving partitions keep
    # their kernel partition numbers (stock userdata stays p11).
    out: list[Entry] = []
    repl = [overlay, data]
    inserted = 0
    for e in g.entries:
        if e.name in remove:
            if inserted < len(repl):
                out.append(repl[inserted])
                inserted += 1
            # extra removed entries are dropped; stock layouts have exactly two
            continue
        out.append(e)
    return out


def plan_create(size_mib: int, sector_size: int = SECTOR,
                boot_mib: int = 32, system_mib: int = 512,
                overlay_mib: int = 256, factory_mib: int = 64) -> list[Entry]:
    if sector_size != SECTOR:
        raise ValueError("create supports 512-byte sectors")
    total = size_mib * MIB // sector_size
    entry_sectors = _align_up(NUM_ENTRIES * ENTRY_SIZE, sector_size) // sector_size
    first_usable = 2 + entry_sectors
    last_usable = total - 2 - entry_sectors
    align = MIB // sector_size
    cursor = _align_up(first_usable, align)
    fixed = [
        ("uboot_a", 4),
        ("uboot_b", 4),
        ("misc", 1),
        ("boot_a", boot_mib),
        ("boot_b", boot_mib),
        ("system_a", system_mib),
        ("system_b", system_mib),
        ("factory", factory_mib),
        ("overlay", overlay_mib),
    ]
    entries: list[Entry] = []
    for name, mib in fixed:
        if mib <= 0:
            raise ValueError(f"partition {name} must have positive size")
        count = mib * MIB // sector_size
        last = cursor + count - 1
        if last > last_usable:
            raise ValueError(f"device of {size_mib} MiB is too small for standard layout")
        entries.append(entry_new(name, cursor, last))
        cursor = _align_up(last + 1, align)
    min_data = 64 * MIB // sector_size
    if last_usable - cursor + 1 < min_data:
        raise ValueError(f"device of {size_mib} MiB leaves less than 64 MiB for data")
    entries.append(entry_new("data", cursor, last_usable))
    return entries


def write_gpt(path: str, entries: Iterable[Entry], disk_guid: bytes,
              total_sectors: int, sector_size: int = SECTOR,
              protective_mbr: bytes | None = None) -> None:
    entry_bytes = bytearray(NUM_ENTRIES * ENTRY_SIZE)
    for i, e in enumerate(entries):
        entry_bytes[i * ENTRY_SIZE:(i + 1) * ENTRY_SIZE] = entry_pack(e)
    entries_crc = _crc(bytes(entry_bytes))
    entry_sectors = _align_up(len(entry_bytes), sector_size) // sector_size
    first_usable = 2 + entry_sectors
    last_usable = total_sectors - 2 - entry_sectors
    primary_entries_lba = 2
    backup_entries_lba = total_sectors - 1 - entry_sectors
    backup_header_lba = total_sectors - 1
    primary = header_pack(1, backup_header_lba, first_usable, last_usable,
                          disk_guid, primary_entries_lba, entries_crc)
    backup = header_pack(backup_header_lba, 1, first_usable, last_usable,
                         disk_guid, backup_entries_lba, entries_crc)
    if protective_mbr is None or len(protective_mbr) != sector_size:
        protective_mbr = bytearray(sector_size)
        # Protective MBR: one 0xEE partition covering min(total-1, 0xffffffff).
        protective_mbr[510:512] = b"\x55\xaa"
        struct.pack_into("<B3sB3sII", protective_mbr, 446,
                         0, b"\x00\x02\x00", 0xEE, b"\xff\xff\xff",
                         1, min(total_sectors - 1, 0xFFFFFFFF))
    if not os.path.exists(path):
        with open(path, "wb") as nf:
            nf.truncate(total_sectors * sector_size)
            nf.flush()
            os.fsync(nf.fileno())
    st = os.stat(path)
    is_block = stat.S_ISBLK(st.st_mode)
    if not is_block and st.st_size < total_sectors * sector_size:
        os.truncate(path, total_sectors * sector_size)
    with open(path, "r+b") as f:
        f.seek(0)
        f.write(protective_mbr[:sector_size])
        f.seek(sector_size)
        f.write(primary + b"\0" * (sector_size - len(primary)))
        f.seek(primary_entries_lba * sector_size)
        f.write(entry_bytes)
        # backup entries + header at the end
        if is_block:
            f.seek(backup_entries_lba * sector_size)
        else:
            f.seek(backup_entries_lba * sector_size)
        f.write(entry_bytes)
        f.seek(backup_header_lba * sector_size)
        f.write(backup + b"\0" * (sector_size - len(backup)))
        f.flush()
        os.fsync(f.fileno())


def print_table(entries: Iterable[Entry], total_sectors: int) -> None:
    print(f"{'#':>2}  {'name':<12} {'start':>12} {'end':>12} {'size':>10}")
    for i, e in enumerate(entries, 1):
        print(f"{i:>2}  {e.name:<12} {e.first_lba:>12} {e.last_lba:>12} "
              f"{e.sectors * SECTOR // MIB:>8} MiB")
    print(f"total: {total_sectors * SECTOR // MIB} MiB")


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("mode", choices=("migrate", "create"))
    ap.add_argument("--device", required=True, help="block device or image file")
    ap.add_argument("--apply", action="store_true", help="write GPT changes")
    ap.add_argument("--remove-labels", default="var,update",
                    help="migrate: comma-separated labels to replace")
    ap.add_argument("--overlay-mib", type=int, default=256)
    ap.add_argument("--size-mib", type=int, help="create: total device size")
    ap.add_argument("--boot-mib", type=int, default=32)
    ap.add_argument("--system-mib", type=int, default=512)
    ap.add_argument("--factory-mib", type=int, default=64)
    args = ap.parse_args(argv)

    if args.mode == "migrate":
        g, mbr, total, _ = read_gpt(args.device)
        remove_labels = [x.strip() for x in args.remove_labels.split(",") if x.strip()]
        entries = plan_migrate(g, total, args.overlay_mib, remove_labels)
        disk_guid = g.disk_guid
        total_sectors = total
    else:
        if args.size_mib:
            total_sectors = args.size_mib * MIB // SECTOR
        else:
            st = os.stat(args.device)
            if stat.S_ISBLK(st.st_mode):
                with open(args.device, "rb") as f:
                    total_sectors = os.lseek(f.fileno(), 0, os.SEEK_END) // SECTOR
            else:
                total_sectors = st.st_size // SECTOR
        entries = plan_create(total_sectors * SECTOR // MIB,
                              boot_mib=args.boot_mib,
                              system_mib=args.system_mib,
                              overlay_mib=args.overlay_mib,
                              factory_mib=args.factory_mib)
        disk_guid = uuid.uuid4().bytes_le
        mbr = None
    print_table(entries, total_sectors)
    if not args.apply:
        print("dry run; pass --apply to write the GPT")
        return 0
    if args.mode == "migrate":
        _, mbr_raw, _, _ = read_gpt(args.device)
        mbr = mbr_raw
    write_gpt(args.device, entries, disk_guid, total_sectors,
              protective_mbr=mbr)
    print("GPT written")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
