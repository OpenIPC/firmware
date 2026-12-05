#!/usr/bin/env python3
"""Pack boot.img + rootfs.ext2 into the vendor .FLS container.

Header/entry format verified against the HeroSpeed 25.1.29.4 package and the
Main flasher: platform[8], sensor[8], total u32, count u32, then 256-byte
entries (name[32], +0x80 size, +0x84 offset, +0x8c code 0x12345).  The stock
U-Boot is not included and is left untouched on both slots.
"""
import argparse
import struct

CODE = 0x00012345


def build(entries, platform, sensor):
    total = 0x18 + len(entries) * 0x100 + sum(len(d) for _, d in entries)
    out = bytearray(
        struct.pack(
            "<8s8sII",
            platform.encode().ljust(8, b"\0"),
            sensor.encode().ljust(8, b"\0"),
            total,
            len(entries),
        )
    )
    offset = 0x18 + len(entries) * 0x100
    for name, data in entries:
        entry = bytearray(0x100)
        nb = name.encode()
        entry[: len(nb)] = nb
        struct.pack_into("<II", entry, 0x80, len(data), offset)
        struct.pack_into("<I", entry, 0x8C, CODE)
        out += entry
        offset += len(data)
    for _, data in entries:
        out += data
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--boot", required=True)
    ap.add_argument("--system", required=True)
    ap.add_argument("--output", required=True)
    ap.add_argument("--platform", default="RV1109")
    ap.add_argument("--sensor", default="IMX335")
    ap.add_argument("--uboot", help="optional stock uboot image (4 MiB)")
    args = ap.parse_args()

    entries = []
    if args.uboot:
        entries.append(("uboot", open(args.uboot, "rb").read()))
    entries.append(("boot", open(args.boot, "rb").read()))
    entries.append(("system", open(args.system, "rb").read()))
    with open(args.output, "wb") as f:
        f.write(build(entries, args.platform, args.sensor))


if __name__ == "__main__":
    main()
