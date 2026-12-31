#!/usr/bin/env python3
"""Tests for the OpenIPC eMMC GPT layout tool."""
from __future__ import annotations

import importlib.util
import os
import sys
import tempfile
import unittest
import uuid
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("emmc_layout", HERE / "emmc-layout.py")
el = importlib.util.module_from_spec(spec)
sys.modules["emmc_layout"] = el
assert spec.loader
spec.loader.exec_module(el)

MIB = 1024 * 1024
SECTOR = 512


class LayoutTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.path = os.path.join(self.tmp.name, "emmc.img")

    def tearDown(self):
        self.tmp.cleanup()

    def _stock_image(self, size_mib=4096):
        with open(self.path, "wb") as f:
            f.truncate(size_mib * MIB)
        entries = []
        # Stock RV1109-like GPT through partition 8.
        starts = [
            ("uboot_a", 0x4000, 4),
            ("uboot_b", 0x6000, 4),
            ("misc", 0x8000, 1),
            ("boot_a", 0x8800, 16),
            ("boot_b", 0x10800, 16),
            ("system_a", 0x18800, 736),
            ("system_b", 0x188800, 736),
            ("param", 0x2F8800, 64),
        ]
        for name, lba, mib in starts:
            sectors = mib * MIB // SECTOR
            entries.append(el.Entry(el.LINUX_FS.bytes_le,
                                    uuid.uuid4().bytes_le,
                                    lba, lba + sectors - 1, 0, name))
        total = size_mib * MIB // SECTOR
        cursor = 0x2F8800 + 64 * MIB // SECTOR
        for name, mib in (("var", 12), ("update", 1024), ("userdata", 2048)):
            sectors = mib * MIB // SECTOR
            entries.append(el.Entry(el.LINUX_FS.bytes_le,
                                    uuid.uuid4().bytes_le,
                                    cursor, cursor + sectors - 1, 0, name))
            cursor += sectors
        el.write_gpt(self.path, entries, uuid.uuid4().bytes_le, total)
        return entries

    def test_migrate_replaces_vendor_scratch_and_preserves_userdata(self):
        old = self._stock_image()
        g, _, total, _ = el.read_gpt(self.path)
        new = el.plan_migrate(g, total, overlay_mib=256)
        el.write_gpt(self.path, new, g.disk_guid, total)
        g2, _, _, _ = el.read_gpt(self.path)
        by_name = {e.name: e for e in g2.entries}
        self.assertNotIn("var", by_name)
        self.assertNotIn("update", by_name)
        self.assertIn("userdata", by_name)
        self.assertIn("overlay", by_name)
        self.assertIn("data", by_name)
        # Every preserved partition (including userdata) is byte-for-byte unchanged.
        for a in old:
            if a.name in ("var", "update"):
                continue
            self.assertEqual(el.entry_pack(a), el.entry_pack(by_name[a.name]))
        self.assertEqual(by_name["overlay"].sectors * SECTOR // MIB, 256)
        self.assertEqual(by_name["data"].last_lba, by_name["userdata"].first_lba - 1)
        self.assertGreater(by_name["data"].sectors * SECTOR // MIB, 64)
        # backup header exists too
        with open(self.path, "rb") as f:
            f.seek((total - 1) * SECTOR)
            self.assertEqual(f.read(8), b"EFI PART")

    def test_create_standard_layout(self):
        total_mib = 4096
        with open(self.path, "wb") as f:
            f.truncate(total_mib * MIB)
        args = ["create", "--device", self.path, "--apply",
                "--size-mib", str(total_mib)]
        self.assertEqual(el.main(args), 0)
        g, _, total, _ = el.read_gpt(self.path)
        self.assertEqual([e.name for e in g.entries],
                         ["uboot_a", "uboot_b", "misc", "boot_a", "boot_b",
                          "system_a", "system_b", "factory", "overlay", "data"])
        names = [e.name for e in g.entries]
        self.assertEqual(names.count("overlay"), 1)
        self.assertEqual(g.entries[-1].last_lba,
                         total - 2 - el._align_up(el.NUM_ENTRIES * el.ENTRY_SIZE, SECTOR) // SECTOR)
        for a, b in zip(g.entries, g.entries[1:]):
            self.assertLess(a.last_lba, b.first_lba)

    def test_create_too_small_is_refused(self):
        with self.assertRaises(ValueError):
            el.plan_create(512)

    def test_migrate_without_removable_labels_is_refused(self):
        self._stock_image()
        g, _, total, _ = el.read_gpt(self.path)
        with self.assertRaises(ValueError):
            el.plan_migrate(g, total, overlay_mib=256, remove_labels=("nothing",))


if __name__ == "__main__":
    unittest.main()
