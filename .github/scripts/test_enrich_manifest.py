#!/usr/bin/env python3
"""Tests for enrich_manifest.py: which release assets the manifest indexes.

  python3 .github/scripts/test_enrich_manifest.py

The asset grammar here must stay in step with push_build.py's
FIRMWARE_ASSET_RE: push_build publishes every storage the tree produces, and
an asset the manifest does not index is one on-device sysupgrade can never
resolve -- the eMMC packages shipped for months before this regex learned
"emmc" (openipc.rv1109-emmc-ultimate.tgz was on `latest`, absent from
manifest.flat).
"""
from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import enrich_manifest  # noqa: E402


class ParseAsset(unittest.TestCase):
    def test_every_storage_push_build_publishes_is_indexed(self):
        # One indexable package per storage push_build.FIRMWARE_ASSET_RE
        # accepts. The platform key is <soc>_<variant> -- the BUILD_PLATFORM
        # rootfs_script.sh stamps from the same defconfig symbols -- so an
        # eMMC board asks for the emmc row under the platform its image
        # carries, and its nor/nand siblings stay in their own rows.
        for storage in ("nor", "nand", "emmc", "sd"):
            with self.subTest(storage=storage):
                self.assertEqual(
                    enrich_manifest.parse_asset(f"openipc.rv1109-{storage}-ultimate.tgz"),
                    ("rv1109_ultimate", storage))

    def test_emmc_package_of_a_lite_weekly_board(self):
        # rk35xx ships eMMC packages on the lite variant (weekly boards);
        # same keying rule.
        self.assertEqual(
            enrich_manifest.parse_asset("openipc.rk3568-emmc-lite.tgz"),
            ("rk3568_lite", "emmc"))

    def test_split_nor_is_its_own_flash_key(self):
        self.assertEqual(
            enrich_manifest.parse_asset("openipc.hi3516cv6xx-nor-ultimate-split.tgz"),
            ("hi3516cv6xx_ultimate", "nor_split"))

    def test_split_suffix_is_nor_only(self):
        # A -split package of another storage would collide with the plain
        # one under the same flash key; the builder never makes one.
        self.assertIsNone(
            enrich_manifest.parse_asset("openipc.ax630c-sd-ultimate-split.tgz"))
        self.assertIsNone(
            enrich_manifest.parse_asset("openipc.rv1109-emmc-ultimate-split.tgz"))

    def test_what_the_index_ignores(self):
        # A builder per-device package, a checksum sidecar, an unknown
        # variant, a U-Boot bundle: none of these is a firmware package.
        for name in ("gk7205v210_4in1-nor.tgz",
                     "openipc.gk7205v200-nor-lite.tgz.md5sum",
                     "openipc.hi3516ev200-nor-unknown.tgz",
                     "uboot.nor.bin"):
            with self.subTest(name=name):
                self.assertIsNone(enrich_manifest.parse_asset(name))


if __name__ == "__main__":
    unittest.main()
