#!/usr/bin/env python3
"""Pick the build matrix for a CI run from the set of files a PR touches.

Nearly every change here lands in one SoC family, but the matrix was a fixed
list of 96 boards, so a one-line fix to a load_hisilicon script that reaches
three cameras also rebuilt SigmaStar, Ingenic, Rockchip and Xiongmai. That is
~2000 runner-minutes to re-prove what the last nightly already proved.

The rule is deliberately one-directional: a path has to be *recognised* as
belonging to one SoC before it can narrow anything. Shared code, the overlay
(its shell scripts aside, see overlay_script()), the build system and anything
this script has never heard of all widen back out to the full matrix. Getting the classification wrong therefore costs runner
time, never coverage.

The path -> board mapping is derived from the tree rather than written down,
because Buildroot already encodes it: a defconfig lists the BR2_PACKAGE_*
symbols it enables, Config.in adds `select` edges, and the .mk files add
_DEPENDENCIES edges. Both edge kinds are load-bearing --- no defconfig sets
BR2_PACKAGE_SIGMASTAR_OSDRV_SENSORS (the infinity6* Config.in files select it)
and nothing selects uclibc-compat (hisilicon-osdrv-hi3516cv100.mk depends on
it), so dropping either kind would resolve a real package to zero boards.

Usage:
    ci-matrix.py               # read GitHub Actions env; append to $GITHUB_OUTPUT
                               # when it is set, otherwise print the same lines
    ci-matrix.py --stdin       # read a file list on stdin, print the decision
    ci-matrix.py --self-test   # check this file still agrees with the tree
"""

import argparse
import ast
import collections
import datetime
import glob
import json
import lzma
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

# The build matrix. This is the single copy --- .github/workflows/build.yml
# reads it from here rather than carrying its own list, so adding a board is
# one edit. Every entry must have a br-ext-chip-*/configs/<board>_defconfig;
# --self-test enforces that.
ALL_BOARDS = [
    # MStar [I3]
    # One 3.18 kernel and musl toolchain for the family. These generic images
    # have booted only in qemu-bench, each on its own machine with the
    # OpenIPC/u-boot bootloader for it; the vendor stack streams on an MSC316DC
    # camera (Imou LOOC 2) in OpenIPC/builder's msc316dc_lite_imou-looc2, built
    # from this family. As for the AK3918AV100 parts, they are published so
    # that owners of these cameras can be the first to run them.
    "msc313e_lite", "msc316dc_lite", "msc316dm_lite",
    # Sigmastar [I2M]: ultimate, below
    # Sigmastar [I6]
    "ssc325_lite", "ssc325de_lite",
    # Sigmastar [I6B]
    "ssc333_lite", "ssc335_lite", "ssc335de_lite", "ssc337_lite", "ssc337de_lite",
    # Sigmastar [I6C]
    "ssc377_lite", "ssc377d_lite", "ssc377de_lite", "ssc377qe_lite",
    "ssc378de_lite", "ssc378qe_lite",
    # Sigmastar [M6]
    "ssc359g_lite",
    # Sigmastar [I6E]: ultimate only, below
    # Ingenic
    "t10_lite", "t20_lite", "t21_lite", "t30_lite", "t23_lite", "t31_lite", "t40_lite",
    "t41_lite",
    # Hisilicon [HI3516AV100]
    "hi3516av100_lite", "hi3516av100_neo", "hi3516dv100_lite",
    # Hisilicon [HI3516CV100]
    "hi3516cv100_lite", "hi3516cv100_neo", "hi3518cv100_lite", "hi3518ev100_lite",
    # Hisilicon [HI3516CV200]
    "hi3516cv200_lite", "hi3516cv200_neo", "hi3518ev200_lite",
    "hi3518ev201_lite",
    # Hisilicon [HI3516CV300]
    "hi3516cv300_lite", "hi3516cv300_neo", "hi3516ev100_lite",
    # Hisilicon [HI3516CV500]
    "hi3516av300_ultimate", "hi3516av300_neo", "hi3516cv500_ultimate", "hi3516dv300_ultimate",
    # Hisilicon [HI3516CV6XX]
    "hi3516cv6xx_lite", "hi3516cv6xx_ultimate",
    # Hisilicon [HI3519DV500]
    "hi3519dv500_ultimate",
    # Hisilicon [HI3516EV200]
    "hi3516dv200_lite", "hi3516ev200_lite", "hi3516ev300_lite", "hi3518ev300_lite",
    "hi3516ev300_neo",
    # Hisilicon [HI3519V101]
    "hi3516av200_lite", "hi3516av200_neo", "hi3519v101_lite",
    # Hisilicon [HI3521A]
    "hi3520dv300_ultimate", "hi3521a_ultimate", "hi3531a_ultimate",
    # Hisilicon [misc]
    "hi3520dv200_lite", "hi3520dv200_neo", "hi3521v100_lite", "hi3535_lite",
    "hi3536cv100_lite", "hi3536dv100_ultimate",
    "hi3536v100_ultimate",
    # Hisilicon [HI3521DV100]
    "hi3520dv400_lite", "hi3521dv100_lite",
    # Goke [GK710X]
    "gk7102_lite", "gk7102s_lite", "gk7102ca_lite",
    # Goke [GK7205V200]
    # gk7205v210 is firmware-identical to gk7205v200 --- built once and served
    # via gk7205v200's BR2_OPENIPC_SOC_ALIASES (manifest @alias).
    "gk7202v300_lite", "gk7205v200_lite", "gk7205v300_lite", "gk7605v100_lite",
    # Goke [GK7205V500]
    # gk7205v510 is firmware-identical to gk7205v500 --- built once and served
    # via gk7205v500's BR2_OPENIPC_SOC_ALIASES (manifest @alias).
    "gk7201v200_lite", "gk7201v300_lite", "gk7205v500_lite",
    # Goke [GK7206V100]
    # gk7206v10/v10b/v11/v11at/v12a are firmware-identical to gk7206v11a ---
    # served via gk7206v100's BR2_OPENIPC_SOC_ALIASES (manifest @alias).
    "gk7206v100_lite",
    # Ambarella
    "s3l_ultimate",
    # Allwinner
    "v851s_lite",
    # Anyka [AK3918EV300]
    # One 4.4.302 kernel and toolchain for every AK39 part. ak3918av130_lite's
    # ISP, encoder, Ethernet and SD drivers are the AnyCloud39AV130 SDK's
    # prebuilt modules, matched to that kernel by vermagic and a struct-layout
    # probe. On a Yoton WS03 (#2962) the I2C, ION, RTC, eFuse, PCM, SD, UIO and
    # USB host modules have run; ak_isp and the encoder modules have not (see
    # anyka-osdrv-ak3918av130.mk).
    "ak3910_lite", "ak3918_lite", "ak3918ev200_lite", "ak3918ev200_ultimate", "ak3918ev300_lite",
    "ak3916ev300_lite", "ak3918ev330_lite", "ak3918ev331_lite",
    "ak3918av130_lite",
    # Anyka [AK3918AV100]
    # The AnyCloud39AV100 SDK's own 4.4.282 kernel (OpenIPC/linux#208) and its
    # prebuilt modules. They have booted only in qemu-bench; the image is
    # published so that owners of these cameras can be the first to run it,
    # which an unbuilt board can never get.
    "ak3918av100_lite", "ak3918av100x_lite", "ak3918ev300l_lite",
    # Fullhan
    "fh8833v100_lite", "fh8852v100_lite", "fh8856v100_lite",
    "fh8852v200_lite", "fh8852v210_lite", "fh8856v200_lite", "fh8856v210_lite",
    "fh8858v200_lite", "fh8858v210_lite",
    # FH865x share the fullhan-fh8852v200 kernel and toolchain
    "fh8626v100_lite", "fh8652_lite", "fh8656_lite", "fh8658_lite",
    # Grainmedia
    "gm8135_lite", "gm8136_lite",
    # gm8126_lite (the GM8126 on a mainline kernel) is in WEEKLY_BOARDS
    # Novatek
    "nt98562_lite", "nt98566_lite", "nt98321_lite", "nt98323_lite",
    "nt98331_lite", "nt98332_lite",
    # Rockchip
    "rv1103_ultimate", "rv1106_ultimate", "rv1109_ultimate", "rv1109_emmc_ultimate", "rv1126_ultimate",
    # rk3588_lite and rk3568_lite (Orange Pi 5 Plus, NanoPi R5C) are in
    # WEEKLY_BOARDS
    # Xiongmai
    # xm550 is firmware-identical to xm530 --- built once and served via
    # xm530's BR2_OPENIPC_SOC_ALIASES (manifest @alias).
    "xm510_lite", "xm530_lite",
    # The V200 series: the xm530 family's kernel, built per chip.
    "xm530v200_lite", "xm533_lite", "xm535d1_lite", "xm535d2_lite", "xm535w1_lite",
    "xm232_lite",
    # DVRs: XM8520D, XM8521DV200. NVRs: XM8536D, XM8536E.
    "xm8520d_lite", "xm8521dv200_lite", "xm8536d_lite", "xm8536e_lite",
    # Ultimate
    "ssc333_ultimate", "ssc335_ultimate", "ssc335de_ultimate", "ssc337_ultimate",
    "ssc337de_ultimate", "ssr621q_ultimate", "ssc30kd_ultimate", "ssc30kq_ultimate", "ssc338q_ultimate", "ssc377d_ultimate",
    "ssc378de_ultimate",
    "t20_ultimate", "t21_ultimate", "t31_ultimate", "t40_ultimate", "t41_ultimate",
    "hi3516av100_ultimate", "hi3516dv100_ultimate", "hi3518ev200_ultimate",
    "hi3516cv300_ultimate", "hi3516ev200_ultimate", "hi3516ev300_ultimate",
    "nt98566_ultimate",
    "hi3518ev300_ultimate", "hi3516av200_ultimate",
    "gk7202v300_ultimate", "gk7205v200_ultimate", "gk7205v300_ultimate",
    "gk7205v500_ultimate",
]

# Defconfigs that exist and are deliberately NOT built, each with the reason.
#
# ALL_BOARDS is hand-maintained, and --self-test used to check it in one
# direction only: every name here must have a defconfig. Nothing checked the
# reverse, so a defconfig added to a family that was already in the matrix ---
# gk7205v500_ultimate and gk7205v510_lite, say, both landed after their family
# --- was simply never built, and nothing said so. UNBUILT_FAMILIES catches a
# whole family falling out; it cannot see one board inside a family that builds.
#
# So the contract is now total: every defconfig is either built, or in a family
# named in UNBUILT_FAMILIES, or named here with a reason. Silence is no longer
# an option, which is the actual fix --- the list below is just today's answer.
UNBUILT_BOARDS = {
    # Firmware-identical to a board that IS built, and served from it via
    # BR2_OPENIPC_SOC_ALIASES (manifest @alias). Building them would ship two
    # bit-identical images under different names. These two were already
    # explained in prose beside ALL_BOARDS; now they are checked.
    "gk7205v210_lite": "alias of gk7205v200_lite",
    "xm550_lite": "alias of xm530_lite",
    "gm8138_lite": "GM8138S: majestic has no build for the GM8139 gmlib (API 0x34) yet",

    # Variants outside the lite/ultimate/neo set the matrix is built around.
    # Per the firmware-vs-builder split, the extra variants are OpenIPC/builder's
    # to publish, and this repo builds the standard ones.
    "gk7205v200_original": "variant 'original', not a standard matrix variant",
    "hi3516ev300_dev": "variant 'dev', not a standard matrix variant",
    "hi3516ev300_glibc": "variant 'glibc', not a standard matrix variant",
    "t31glibc_lite": "glibc toolchain variant of t31_lite",

    # Not firmware images at all: no BR2_OPENIPC_VARIANT, so nothing the repack
    # step or the manifest knows how to name.
    "hi3519dv500_toolchain": "toolchain config, produces no firmware image",
    # Axera's toolchain configs publish toolchain.axera-ax620{e,u} (#2852) for
    # the ax620e_lite, ax630c_lite and ax620u_lite boards, which are in
    # WEEKLY_BOARDS.
    "ax620e_toolchain": "toolchain config, produces no firmware image",
    "ax620u_toolchain": "toolchain config, produces no firmware image",
    # T41 publishes its toolchain ahead of its boards (#2877), whose build
    # needs toolchain.ingenic-t41 to exist.
    "t41_toolchain": "toolchain config, produces no firmware image",
    # Publishes toolchain.rockchip-rk35xx for rk3588_lite and rk3568_lite.
    "rk35xx_toolchain": "toolchain config, produces no firmware image",
    "s2l22m_lite": "no variant set; Ambarella S2L has no board directory",
    "s2l33m_lite": "no variant set; Ambarella S2L has no board directory",

}

# Workflows that cannot change what a firmware image contains. Matched on the
# whole filename, never as a prefix: a workflow this list has never heard of is
# unknown, and unknown widens. Skipping the matrix for something that does feed
# the build is the one direction this must never fail in.
NO_BUILD_WORKFLOWS = {
    "build-one.yml", "cleanup.yml", "gcc-compat.yml", "image.yml",
    "issue-labeler.yml", "lint.yml", "manifest.yml", "pr-merged.yml",
    "qodo-gate.yml", "shell-tests.yml", "stale-approvals.yml", "toolchain-asan.yml",
    "toolchain-aarch64.yml", "toolchain.yml", "uboot.yml", "vendor-abi.yml",
}

# Same for .github/scripts/.
#
# Every file in .github/scripts/ and .github/workflows/ has to be named in one
# of these lists or in WIDEN_ON_PURPOSE; --self-test enforces it. Before that,
# a new off-device test was "unknown" and widened: test_check_mac.sh,
# test_strip_shell_comments.sh, test_automount.sh, test_excludes_report.sh,
# toolchain-asan.yml and vendor-abi.yml cost ~6000 runner-minutes of full
# matrices between them in six weeks, proving nothing about an image.
NO_BUILD_SCRIPTS = {
    "build-summary.py", "enrich_manifest.py", "lint-issue-forms.py",
    "test_ca_bundle_lite.sh", "test_network_failover.sh",
    "lint-workflow-shell.py", "push_build.py", "soc_aliases.py",
    "test_automount.sh", "test_automount_card_check.sh", "test_check_mac.sh", "test_excludes_report.sh",
    "test_load_hisilicon.sh", "test_load_goke.sh", "test_load_goke_gk710x.sh", "test_load_novatek.sh", "test_load_opennovatek.sh", "test_load_fullhan.sh", "test_load_fullhan_v100.sh", "test_load_fullhan_fh865x.sh", "test_load_hisilicon_layout.sh", "test_push_build.py", "test_shell_parse.sh",
    "test_strip_shell_comments.sh", "test_sysupgrade.sh", "test_crashlog.sh", "test_failsafe_log.sh", "test_majestic_supervise.sh",
    "test_bootcount_clear.sh",
    "test_vigil_supervise.sh",
    "test_init_overlay.sh",
    "test_wlanap.sh",
    # build-one.yml's request parser and its test: dispatch and shell-tests
    # only, never part of a board build.
    "build_request.sh", "test_build_request.sh",
}

# CI plumbing: it decides how the build runs but cannot change a byte of what
# ends up on a camera, so what needs proving is that the steps still work, not
# that every image still comes out the same. These get SMOKE_BOARDS.
#
# ci-matrix.py is deliberately NOT here: a smoke set alone would never build a
# board the edit adds to ALL_BOARDS. classify() gives it the smoke set plus
# every board the base revision did not build, and the full matrix when the
# base cannot be read. It edited 26 runs into full matrices in six weeks,
# ~12000 runner-minutes, most of them for comment or list changes.
SMOKE_WORKFLOWS = {"build.yml"}
SMOKE_SCRIPTS = {"check_target_modules.sh"}
SELECTOR = "ci-matrix.py"

# Files under .github/ that widen to the full matrix by design. Only the
# selector itself, which classify() narrows further when it can read the base.
WIDEN_ON_PURPOSE = {SELECTOR}

# One board per way the build can differ: every architecture, every toolchain
# tuple, every rootfs shape, every variant and every vendor directory appears at
# least once. --self-test enforces exactly that, so this list can be re-picked
# freely as long as the cover still holds -- which is the property that matters,
# not the particular boards.
#
# This is the one place coverage is deliberately traded for runner time: a
# build.yml edit that breaks only a board outside this set reaches master, and
# the nightly finds it within a day rather than the PR finding it in half an
# hour. Everything that can change what a board compiles still builds in full;
# an overlay shell script changes the image and not the build, see
# overlay_script().
SMOKE_BOARDS = [
    "hi3516ev200_lite",       # HiSilicon V4, the most-built family here
    "hi3516ev300_ultimate",   # ultimate, and squashfs beside UBI
    "hi3516av300_neo",        # the neo variant, and the gnueabi toolchain
    "hi3519dv500_ultimate",   # the only aarch64 board
    "gk7205v200_lite",        # Goke
    "ssc338q_ultimate",       # SigmaStar, and the SigmaStar NOR+NAND image
    "t31_lite",               # Ingenic, the only mips
    "rv1126_ultimate",        # Rockchip, and UBI with no squashfs
    "rv1109_emmc_ultimate",   # Rockchip eMMC, the nightly boards' only ext4 rootfs
                              # (Buildroot's EXT2 option; ax630c/rk3568/rk3588 are weekly)
    "gm8136_lite",            # GrainMedia, the only uclibc toolchain
    "nt98566_lite",           # Novatek
    "fh8852v200_lite",        # Fullhan
    "v851s_lite",             # Allwinner
    "ak3918ev330_lite",       # Anyka, the one 4.4 kernel's EV330 image
    "xm530_lite",             # Xiongmai
    "s3l_ultimate",           # Ambarella, and squashfs NOR with UBI NAND
]

# Boards the nightly builds once a week, on WEEKLY_DAY, rather than every night.
# They are part of the tree like any other built board, so --self-test holds
# them to the same contract, but they cost more than they are touched: the v83x
# pair compile their own gcc and musl before the firmware, and change rarely.
# The Axera boards are new and not yet run on a camera, so a weekly image is
# enough until they are (#2670); ax630c_lite (Sipeed MaixCAM2, an SD card
# image) has been booted only in QEMU. rk3588_lite and rk3568_lite (SD-card and
# eMMC images, about half an hour each) have run on no board yet.
#
# A pull request builds them only for a change nothing else covers: their own
# defconfigs, their board directory, or a package no nightly board builds. A
# change that widens to the full matrix, or reaches them through a package the
# nightly boards share, leaves them to the next weekly run. A hand dispatch and
# the ci:full label build them as well.
#
# The nightly uploads with --clobber into the rolling releases, so on the other
# six days their last images stay where flashers and sysupgrade find them. A
# nightly that skips because HEAD has not moved skips them too; they wait for the
# next WEEKLY_DAY with a new commit.
WEEKLY_BOARDS = ["v83x_lite", "v83x_ultimate", "ax620e_lite", "ax620u_lite",
                 "ax630c_lite", "rk3588_lite", "rk3568_lite",
                 "gm8126_lite"]
WEEKLY_DAY = 6  # datetime.weekday(): Sunday, UTC

# Board directories with no board in ALL_BOARDS. Their defconfigs exist but are
# not built, so a change there narrows to nothing --- which is correct, and is
# listed rather than inferred so that a family silently falling out of the
# matrix fails --self-test instead of quietly skipping CI.
UNBUILT_FAMILIES = {
    ("br-ext-chip-ti", "dm36x"),
}

# Packages no board in ALL_BOARDS builds: enabled only by the defconfigs the
# matrix leaves out, or by the variants that live in OpenIPC/builder. Frozen so
# that a package dropping off the matrix is a --self-test failure rather than a
# silent narrowing. This list is only ever read by --self-test: changes to these
# packages widen like any other path that reaches no board of its own, because
# their .mk and Config.in are included in every build regardless.
#
# jsonfilter is the odd one: it was on all 120 defconfigs until majestic-webui
# stopped calling it (OpenIPC/majestic-webui#177), which was the only thing on a
# standard camera that did. OpenIPC/builder then dropped it from the 95 devices
# that did not need it either (builder#128), so the ~97 downstream selectors this
# line used to cite are down to a handful. What holds it in the tree now is the
# FPV variants: wifibroadcast-ng selects it to parse `@.video0.size`, and
# builder's apfpv devices set it directly for their own S99msposd. Still a
# package that left the matrix, not one that left the tree.
#
# waybeam is unbuildable by construction here rather than merely unselected: it
# depends on !BR2_PACKAGE_MAJESTIC, and every defconfig in ALL_BOARDS on a
# family it supports (sigmastar Infinity6E, hi3516cv6xx) sets
# BR2_PACKAGE_MAJESTIC=y, because both drive the same sensor and encoder. No
# defconfig in this tree sets BR2_PACKAGE_WAYBEAM=y. Downstream it is selected:
# OpenIPC/builder's ssc338q_waybeam_generic (builder#185) is wfb-ng with waybeam
# in place of Majestic, and a hi3516cv6xx waybeam device is to follow the cv610
# arm (#2860). Those builds are builder's CI, not this matrix. An earlier version
# of this note claimed builder's FPV variants selected it while no image did,
# which sent a contributor debugging an FPV OSD fault (#2395) after a waybeam
# log file that no shipped image wrote -- so check builder before trusting
# either claim. A mainline defconfig with Majestic off would take it off this
# list.
#
# usb-dual-role is here for the ordinary reason: it needs a device tree that
# wires dwc3 as dual-role and a kernel built with CONFIG_USB_DWC3_DUAL_ROLE,
# which no defconfig in ALL_BOARDS has. OpenIPC/builder's gk7205v200_otg_generic
# selects it. A mainline dual-role defconfig would take it off this list.
#
# exfat-nofuse-openipc is the exFAT module for the 3.x kernels that
# exfat-openipc does not build on. Its only user is OpenIPC/builder's
# msc316dc_lite_imou-looc2 (infinity3, kernel 3.18); the mainline infinity3
# boards have no card slot driver selected, so it would be flash spent on
# nothing there.
#
# reset-button watches the pin named button= in /usr/share/openipc/gpio.conf,
# and that file is per-device: OpenIPC/builder ships it under devices/<board>/,
# and no mainline board has one, so there the init script finds no button and
# starts nothing. Its first user is a builder device profile for the Heimlink
# HM202 (SSC325); builder's per-device resetd scripts (t23 Jooan and LSC,
# Lenovo Snowman) do the same job, each from a copy of its own. A mainline
# board with a button in a gpio.conf would take it off this list.
#
# novatek-osdrv-nt9832x is the NT9832x SDK's prebuilt HDAL modules, which
# nt98321_lite and nt98323_lite loaded until opennovatek's open ones took
# their place; kept, unbuilt, to compare the two on a board.
#
# openipc-wifi-ap enables SoftAP onboarding for unclaimed Wi-Fi-only cameras
# and opt-in STA-loss fallback. Mainline defconfigs stay off by default so an
# unclaimed camera is not exposed over an open AP unless a per-device profile
# in OpenIPC/builder explicitly opts into it.
NOT_BUILT = {
    "adaptive-link", "aic8800-openipc",
    "aura-httpd", "baresip-openipc", "comgt", "exfat-nofuse-openipc", "f2fs-tools-openipc", "faceter-agent",
    "faceter-detector", "fdk-aac-openipc", "ffmpeg-openipc", "gdbserver-lite",
    "go2rtc", "grainmedia-osdrv-gm8138", "herald", "hisi-gpio", "i2c-telemetry",
    "jsonfilter", "libhv-openipc", "libre-openipc", "libsrt-openipc",
    "matter",
    "mavfwd", "mdnsd-openipc", "mini", "mqtt-bot", "msposd", "n3n-openipc", "nabto",
    "netblink", "node-exporter", "novatek-osdrv-nt9832x", "ntfy", "onvif-simple-server",
    "openipc-nfs-root", "openipc-wifi-ap",
    "osd-openipc", "reset-button", "rtl8188eus-openipc", "rtl8192eu-openipc",
    # rtl8733bu: ssc338q ultimate dropped it to fit the NPU models in 16M of
    # NOR, and no other board selects it; kept, unbuilt, as the USB Wi-Fi
    # drivers beside it are.
    "rtl8733bu-openipc", "rtl8811cu-openipc",
    "rtl8812au", "rtl8812au-openipc", "rtl88x2cu-openipc", "rtl88x2eu-openipc", "rtw-hostapd", "rubyfpv",
    "siproxd-openipc", "ssv615x-openipc", "ssv635x-openipc", "txw8301-openipc",
    "uqmi-openipc", "usb-dual-role", "vdec-openipc", "venc-openipc",
    "w1-ds18b20", "waybeam",
    "webface",
    "webrtc-audio-processing-openipc", "wifibroadcast-ng", "wq9001", "yaml-cli-multi",
}

# Directories under general/package/ that hold no Buildroot package: all-patches
# and all-patches-neo are BR2_GLOBAL_PATCH_DIR and apply to every build (a
# SoC-specific patch dropped in there once broke the whole matrix at once),
# busybox holds the busybox.config every defconfig points at, gcc is copied into
# Buildroot by `make toolchain`, and legacy nests another package tree. None has
# a Config.in, so the "no symbols -> widen" rule already covers them;
# --self-test pins that so a Config.in appearing in one is noticed.
# all-patches-nokernel is all-patches without linux/, as symlinks, for boards
# whose kernel is not an OpenIPC/linux tree (rk35xx: Rockchip's 6.1, where
# linux/0010's scripts/mkcompile_h hunk does not apply), and its own linux/
# with that kernel tarball's hash; --self-test keeps it in step with
# all-patches.
PACKAGE_NON_PACKAGES = {"all-patches", "all-patches-neo", "all-patches-nokernel",
                        "busybox", "gcc", "legacy"}

# LICENSE and README are anchored to a whole filename. Unanchored they would
# also match LICENSES/vendor.txt and READMEgenerator.c, dropping real code into
# the docs bucket and skipping CI for it entirely.
DOCS = re.compile(r"^(?:docs/|contrib/|(?:LICENSE|README)(?:\.[^/]*)?$)")
# Markdown is only documentation when it lives outside the tree that builds. A
# .md under general/ or br-ext-chip-* falls through to the rules below and is
# treated as whatever it sits next to; costing a few builds is the safe way to
# be wrong.
MARKDOWN = re.compile(r"^(?!general/|br-ext-chip-).*\.md$")
# Configuration for the code-review service, which reads these on the PR and
# never on a build host. Anchored to whole paths for the same reason LICENSE is.
REVIEW_CONFIG = re.compile(r"^(?:\.pr_agent\.toml|pr_compliance_checklist\.yaml)$")
# Repository metadata read by git and by editors, never by a build host: no
# recipe consults either, and .gitignore only decides what is offered to be
# committed in the first place. Anchored to whole paths for the same reason
# LICENSE is -- general/.gitignore, if one ever appears, is not this one.
REPO_META = re.compile(r"^(?:\.gitignore|\.editorconfig)$")
GITHUB_META = re.compile(r"^\.github/(?:CODEOWNERS|PULL_REQUEST_TEMPLATE\.md|ISSUE_TEMPLATE/)")
WORKFLOW = re.compile(r"^\.github/workflows/([^/]+)$")
GITHUB_SCRIPT = re.compile(r"^\.github/scripts/([^/]+)$")
DEFCONFIG = re.compile(r"^br-ext-chip-[^/]+/configs/(.+)_defconfig$")
BOARD_DIR = re.compile(r"^(br-ext-chip-[^/]+)/board/([^/]+)/")
# legacy/ nests a second package tree that external.mk and package/Config.in
# include like the first, and a matrix board can enable one of its packages
# (ssc337de_ultimate sets BR2_PACKAGE_SIGMASTAR_MOTORS), so a path there is
# that nested package, not "legacy". A file directly in legacy/ still matches
# as "legacy" and widens.
PACKAGE_DIR = re.compile(r"^general/package/(?:legacy/)?([^/]+)/")
# The package index: general/package/Config.in, which sources every package's
# Config.in. Adding or removing a package touches it, and nothing else in it
# changes what a board builds, so a diff that only adds or drops source lines
# narrows to the boards enabling those packages (see package_index_change).
PACKAGE_INDEX = "general/package/Config.in"
INDEX_SOURCE = re.compile(
    r'^source "\$BR2_EXTERNAL_GENERAL_PATH/package/(?:legacy/)?([^/"]+)/Config\.in"$')
PACKAGE_GLOBS = ("general/package/*/", "general/package/legacy/*/")

# Label that forces the full matrix on a PR, for when you do not trust the
# narrowing --- an opensdk bump behaving oddly, say.
FULL_LABEL = "ci:full"


# --------------------------------------------------------------------------
# The tree: which boards build which packages
# --------------------------------------------------------------------------

class Tree:
    """Buildroot's own package graph, read off the checkout.

    A board builds a package when the package's symbol is in the closure of the
    board's defconfig under Config.in `select` and .mk _DEPENDENCIES edges.
    """

    def __init__(self, root=REPO_ROOT):
        self.root = root
        self._read_packages()
        self._read_defconfigs()
        self._resolve()

    def _read_packages(self):
        self.symbols_of = {}      # package dir -> symbols it declares
        self.package_of = {}      # symbol -> package dir
        self.selects = collections.defaultdict(set)   # symbol -> symbols
        # Packages whose own symbol has a Kconfig default, so a board can build
        # them without naming them: linux-patcher is `default y if
        # BR2_LINUX_KERNEL` and hooks the kernel patch step of every board.
        # The graph below starts from what defconfigs write down and cannot
        # see these, so classify() widens on them rather than narrowing to
        # whichever boards happen to spell the symbol out.
        self.implicit = set()
        for path in sorted(p for pattern in PACKAGE_GLOBS
                           for p in glob.glob(f"{self.root}/{pattern}Config.in")):
            package = path.split(os.sep)[-2]
            current, owned = None, []
            main = "BR2_PACKAGE_" + re.sub(r"[^A-Z0-9]", "_", package.upper())
            with open(path) as handle:
                for line in handle:
                    declared = re.match(r"\s*(?:menu)?config\s+(BR2_\w+)", line)
                    if declared:
                        current = declared.group(1)
                        owned.append(current)
                        self.package_of[current] = package
                        continue
                    if re.match(r"\s*(?:---)?help", line):
                        current = None   # help text is prose, not attributes
                        continue
                    if current == main and re.match(r"\s*default\s+(?!n\b)", line):
                        self.implicit.add(package)
                    selected = re.match(r"\s*select\s+(BR2_\w+)", line)
                    if selected and current:
                        self.selects[current].add(selected.group(1))
            self.symbols_of[package] = owned

        # _DEPENDENCIES names a package directory, not a symbol, and the ones
        # that matter here are guarded: hisilicon-opensdk.mk depends on each
        # osdrv only `ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_...),y)`, purely to
        # order the install. Honouring that guard is what keeps an osdrv change
        # at its own family instead of all 43 HiSilicon boards. Any other
        # conditional is opaque to this parser, so the edge is taken
        # unconditionally --- over-approximating widens, which is the safe way.
        self.depends = collections.defaultdict(list)   # package -> [(guard|None, package)]
        for path in sorted(p for pattern in PACKAGE_GLOBS
                           for p in glob.glob(f"{self.root}/{pattern}*.mk")):
            package = path.split(os.sep)[-2]
            with open(path) as handle:
                body = re.sub(r"\\\n", " ", handle.read())
            guards = []
            for line in body.splitlines():
                line = line.strip()
                on_symbol = re.match(r"ifeq\s*\(\$\((BR2_\w+)\),y\)", line)
                if on_symbol:
                    guards.append(on_symbol.group(1))
                    continue
                if re.match(r"if(?:eq|neq|def|ndef)\b", line):
                    guards.append(None)
                    continue
                if line.startswith("endif"):
                    if guards:
                        guards.pop()
                    continue
                assignment = re.match(
                    r"(?:HOST_)?[A-Z0-9_]+_DEPENDENCIES\s*[+:]?=\s*(.*)$", line)
                if not assignment:
                    continue
                guard = guards[-1] if guards else None
                for name in assignment.group(1).split():
                    if name in self.symbols_of and name != package:
                        self.depends[package].append((guard, name))

    def _read_defconfigs(self):
        self.boards = {}
        for path in sorted(glob.glob(f"{self.root}/br-ext-chip-*/configs/*_defconfig")):
            name = os.path.basename(path)[: -len("_defconfig")]
            with open(path) as handle:
                body = handle.read()
            family = re.search(r'^BR2_OPENIPC_SOC_FAMILY="([^"]*)"', body, re.M)
            self.boards[name] = {
                "vendor_dir": path[len(self.root) + 1:].split(os.sep)[0],
                "family": family.group(1) if family else "",
                "symbols": set(re.findall(r"^(BR2_PACKAGE_[A-Z0-9_]+)=y", body, re.M)),
                "traits": self._traits(path, body),
            }

    def _traits(self, path, body):
        """What makes a board different to the build steps, not to a camera.

        SMOKE_BOARDS has to span all of these; --self-test checks that it does.
        """
        def string(option):
            found = re.search(rf'^{option}="([^"]*)"', body, re.M)
            return found.group(1) if found else "?"

        if re.search(r"^BR2_aarch64=y", body, re.M):
            architecture = "aarch64"
        elif re.search(r"^BR2_mips", body, re.M):
            architecture = "mips"
        else:
            architecture = "arm"
        # UBI vs squashfs decides which images `make repack` emits and so which
        # of build.yml's `find output/images -name openipc*no{r,and}*` fires;
        # EXT2 is the SD card package (openipc.<soc>-sd-<variant>.tgz).
        rootfs = ",".join(kind for kind in ("CPIO", "SQUASHFS", "UBI", "EXT2")
                          if re.search(rf"^BR2_TARGET_ROOTFS_{kind}=y", body, re.M))
        return {
            "vendor:" + path[len(self.root) + 1:].split(os.sep)[0][len("br-ext-chip-"):],
            "arch:" + architecture,
            "toolchain:" + string("BR2_TOOLCHAIN_EXTERNAL_CUSTOM_PREFIX"),
            "rootfs:" + rootfs,
            "variant:" + string("BR2_OPENIPC_VARIANT"),
        }

    def _closure(self, seed):
        symbols, packages, growing = set(seed), set(), True
        while growing:
            growing = False
            for symbol in list(symbols):
                for selected in self.selects.get(symbol, ()):
                    if selected not in symbols:
                        symbols.add(selected)
                        growing = True
                owner = self.package_of.get(symbol)
                if owner and owner not in packages:
                    packages.add(owner)
                    growing = True
            for package in list(packages):
                for guard, dependency in self.depends.get(package, ()):
                    if guard is not None and guard not in symbols:
                        continue
                    if dependency not in packages:
                        packages.add(dependency)
                        growing = True
                        for symbol in self.symbols_of.get(dependency, ()):
                            if symbol not in symbols:
                                symbols.add(symbol)
                                growing = True
        return packages

    def _resolve(self):
        self.nightly = [b for b in ALL_BOARDS if b in self.boards]
        self.weekly = [b for b in WEEKLY_BOARDS if b in self.boards]
        self.built = self.nightly + self.weekly
        self.smoke = [b for b in self.built if b in set(SMOKE_BOARDS)]
        for board in self.built:
            self.boards[board]["packages"] = self._closure(self.boards[board]["symbols"])

    def boards_for_package(self, package):
        return [b for b in self.built if package in self.boards[b]["packages"]]

    def pull_request_boards_for_package(self, package):
        """boards_for_package, less the weekly boards when a nightly board
        builds the package too: then the change is not theirs alone."""
        hits = self.boards_for_package(package)
        return [b for b in hits if b in self.nightly] or hits

    def boards_for_family(self, vendor_dir, family):
        return [b for b in self.built
                if self.boards[b]["vendor_dir"] == vendor_dir
                and self.boards[b]["family"] == family]


# --------------------------------------------------------------------------
# Classification
# --------------------------------------------------------------------------

# One step of firmware.bin's size, see overlay_script().
OVERLAY_SCRIPT_LIMIT = 64 * 1024


def overlay_script(path):
    """The packed size of a shell script the overlay ships, None for all else.

    The build only strips and packs such a file, the same way for every board,
    so 158 boards prove what the smoke set does. What the script does on a
    camera no build runs: that is shell-tests' work. Nor can an edit overflow
    an image the smoke set does not build: firmware.bin grows in 64 KB steps,
    and on 2026-12-22 the fullest of the nightly's 153 boards had one step free.
    classify() widens when the scripts a pull request touches pack to more than
    that together. They count whole, as shipped (comments stripped), so it is
    never less than what they add. The nightly still builds every board.

    A deleted script, a symlink and a file that is not a script all widen.
    """
    full = os.path.join(REPO_ROOT, path)
    if not path.startswith("general/overlay/") or os.path.islink(full) \
            or not os.path.isfile(full):
        return None
    with open(full, "rb") as handle:
        body = handle.read()
    if not re.match(rb"#!\s*/bin/sh\b", body):
        return None
    stripper = os.path.join(REPO_ROOT, "general/scripts/strip-shell-comments.awk")
    try:
        body = subprocess.run(["awk", "-f", stripper, full], check=True,
                              capture_output=True).stdout or body
    except (OSError, subprocess.CalledProcessError):
        pass  # rootfs_script.sh ships it unstripped then, too
    return len(lzma.compress(body))


def classify(tree, changed, labels=(), event="pull_request", draft=False,
             base_boards=None, index_packages=None, nightly=False, weekday=None):
    """Map a list of changed paths to {rows, needs_build, reason}.

    base_boards is ALL_BOARDS as the PR's base revision had it, or None when it
    could not be read; only an edit to this file consults it.

    index_packages is the set of packages whose source lines are the whole of
    the PR's change to PACKAGE_INDEX, or None when the change is anything more
    (or its diff could not be read); only an edit to PACKAGE_INDEX consults it.

    nightly is the dispatch's `nightly` input and weekday the UTC weekday of the
    run; together they decide whether WEEKLY_BOARDS are in a nightly.
    """
    if event != "pull_request":
        if not nightly:
            return _decision(list(tree.built), True, reason=f"{event} builds everything")
        if weekday == WEEKLY_DAY:
            return _decision(list(tree.built), True,
                             reason="nightly builds everything, weekly boards included")
        return _decision(list(tree.nightly), True,
                         reason="nightly builds everything but the weekly boards")
    if FULL_LABEL in labels:
        return _decision(list(tree.built), True, reason=f"{FULL_LABEL} label set")

    # On a pull request the full matrix is the nightly one: a change that
    # widens leaves the weekly boards to their weekly run. A weekly board this
    # pull request adds to the matrix is the exception: nothing has built it
    # yet, so it is built here rather than first on a Sunday.
    full = list(tree.nightly)
    if base_boards is not None and f".github/scripts/{SELECTOR}" in changed:
        full += [b for b in tree.weekly if b not in base_boards]

    if draft:
        return _decision([], False, reason="draft pull request")
    if not changed:
        return _decision(full, True, reason="no file list available")

    boards, smoked = set(), None
    packed = sum(overlay_script(path) or 0 for path in set(changed))
    if packed > OVERLAY_SCRIPT_LIMIT:
        return _decision(full, True, reason=f"overlay shell scripts of {packed} "
                         f"bytes packed could outgrow a board's flash")
    for path in changed:
        if DOCS.match(path) or MARKDOWN.match(path) or REVIEW_CONFIG.match(path) \
                or REPO_META.match(path):
            continue
        if GITHUB_META.match(path):
            continue
        workflow = WORKFLOW.match(path)
        if workflow:
            if workflow.group(1) in NO_BUILD_WORKFLOWS:
                continue
            if workflow.group(1) in SMOKE_WORKFLOWS:
                boards.update(tree.smoke)
                smoked = smoked or "CI plumbing"
                continue
            return _decision(full, True, reason=f"{path} affects every board")
        script = GITHUB_SCRIPT.match(path)
        if script:
            if script.group(1) in NO_BUILD_SCRIPTS:
                continue
            if script.group(1) == SELECTOR and base_boards is not None:
                # This file picks boards and changes no image. What an edit to
                # it can break is the build steps (smoke) and a board it newly
                # adds to the matrix, which nothing has ever built.
                boards.update(tree.smoke)
                boards.update(b for b in tree.built if b not in base_boards)
                smoked = smoked or "CI plumbing"
                continue
            if script.group(1) in SMOKE_SCRIPTS:
                boards.update(tree.smoke)
                smoked = smoked or "CI plumbing"
                continue
            return _decision(full, True, reason=f"{path} affects every board")

        defconfig = DEFCONFIG.match(path)
        if defconfig:
            # A defconfig outside ALL_BOARDS is never built, so it contributes
            # nothing --- the matrix, not the tree, decides what CI covers.
            if defconfig.group(1) in tree.built:
                boards.add(defconfig.group(1))
            continue

        board_dir = BOARD_DIR.match(path)
        if board_dir:
            hits = tree.boards_for_family(board_dir.group(1), board_dir.group(2))
            if hits:
                boards.update(hits)
                continue
            if (board_dir.group(1), board_dir.group(2)) in UNBUILT_FAMILIES:
                continue
            return _decision(full, True, reason=f"{path} is an unknown SoC family")

        if path == PACKAGE_INDEX and index_packages is not None:
            # Only source lines came or went. kconfig parses the index the same
            # way for every board, so the smoke set proves the parse; the boards
            # enabling a package that came or went prove the build. A package
            # boards enable by default reaches every board.
            if any(package in tree.implicit for package in index_packages):
                return _decision(full, True,
                                 reason=f"{path} sources a package boards enable by default")
            for package in index_packages:
                boards.update(tree.pull_request_boards_for_package(package))
            boards.update(tree.smoke)
            smoked = smoked or f"{path} source lines"
            continue

        package_dir = PACKAGE_DIR.match(path)
        if package_dir:
            if package_dir.group(1) in tree.implicit:
                return _decision(full, True,
                                 reason=f"{path} is a package boards enable by default")
            hits = tree.pull_request_boards_for_package(package_dir.group(1))
            if hits:
                boards.update(hits)
                continue
            # No board in the matrix enables this package -- but it cannot
            # narrow to zero, and NOT_BUILT deliberately does not shortcut that.
            # general/external.mk does
            #     include $(sort $(wildcard $(BR2_EXTERNAL)/package/*/*.mk))
            # and general/package/Config.in sources every Config.in, both
            # unconditionally, so a syntax error in a package nothing enables
            # still breaks make or kconfig for every board. That failure is the
            # same on every board, though -- the parse does not depend on the
            # defconfig -- so the smoke set proves it as well as 100 boards do.
            # The global patch dirs, busybox and gcc are not like this: they
            # change what every board compiles, so they still widen.
            if package_dir.group(1) not in PACKAGE_NON_PACKAGES:
                boards.update(tree.smoke)
                smoked = smoked or "a package no matrix board builds"
                continue
            return _decision(full, True, reason=f"{path} reaches no board of its own")

        if overlay_script(path) is not None:
            boards.update(tree.smoke)
            smoked = smoked or "overlay shell scripts"
            continue

        # The rest of the overlay, the Makefile, general/scripts, general/linux,
        # the Buildroot fragment, a vendor Config.in, this file --- or something
        # new. Widen.
        return _decision(full, True, reason=f"{path} affects every board")

    if not boards:
        return _decision([], False, reason="nothing that reaches a build")
    if not smoked:
        return _decision(sorted(boards), True, reason="narrowed to the affected boards")
    # Say so out loud. These runs are the one case where a green matrix does not
    # mean every board was proven, and a log line reading "narrowed to the
    # affected boards" would misrepresent that.
    if boards == set(tree.smoke):
        return _decision(sorted(boards), True,
                         reason=f"smoke set, not every board: {smoked} only")
    return _decision(sorted(boards), True,
                     reason=f"affected boards plus the smoke set for {smoked}")


def _decision(rows, needs_build, reason):
    return {
        # Actions rejects an empty include list outright, so an empty matrix is
        # expressed by skipping the whole job via needs_build instead.
        "matrix": {"include": [{"platform": b} for b in rows] or [{"platform": "none"}]},
        "needs_build": needs_build,
        "rows": rows,
        "reason": reason,
    }


def package_index_change(patch):
    """The packages a diff of PACKAGE_INDEX adds or drops, or None.

    None unless every added and removed line is a package source line: any
    other edit to the index (a menu, an if, a comment) widens as before.
    """
    if not patch:
        return None
    packages = set()
    for line in patch.splitlines():
        if line.startswith(("+++", "---")):
            continue
        if not line.startswith(("+", "-")):
            continue
        source = INDEX_SOURCE.match(line[1:].strip())
        if not source:
            return None
        packages.add(source.group(1))
    return packages or None


# --------------------------------------------------------------------------
# GitHub plumbing
# --------------------------------------------------------------------------

def changed_files_from_api():
    """Ask the API which files the PR touches.

    Cheaper and more robust than a diff: computing a merge base needs history
    the build jobs otherwise only ever clone shallowly. Returns the paths and
    the patch of PACKAGE_INDEX (None if untouched or not given), or None, None.
    """
    repo = os.environ.get("GITHUB_REPOSITORY")
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    event = _event()
    number = event.get("pull_request", {}).get("number")
    if not (repo and token and number):
        return None, None

    files, index_patch, page = [], None, 1
    while True:
        url = (f"https://api.github.com/repos/{repo}/pulls/{number}/files"
               f"?per_page=100&page={page}")
        request = urllib.request.Request(url, headers={
            "Authorization": f"Bearer {token}",
            "Accept": "application/vnd.github+json",
        })
        with urllib.request.urlopen(request, timeout=30) as response:
            batch = json.load(response)
        files += [entry["filename"] for entry in batch]
        # The API omits "patch" for a diff it considers too large; then
        # index_patch stays None and an edit to the index widens.
        index_patch = next((entry.get("patch") for entry in batch
                            if entry["filename"] == PACKAGE_INDEX), index_patch)
        # A rename drops the old path from the list; it may be the only thing
        # tying the change to a SoC, so count it too.
        files += [entry["previous_filename"] for entry in batch
                  if entry.get("previous_filename")]
        if len(batch) < 100:
            return files, index_patch
        page += 1
        # The endpoint stops at 3000 files. Returning what we have would be a
        # partial list, and a partial list can only ever narrow the matrix too
        # far --- so say we do not know, which the caller reads as "build
        # everything".
        if page > 30:
            print("ci-matrix: PR exceeds the 3000-file listing limit", file=sys.stderr)
            return None, None


def all_boards_of(source):
    """ALL_BOARDS and WEEKLY_BOARDS as written in a copy of this file, or None.

    Read with ast, never executed: on a pull request the copy comes from the
    base branch, but the parser is the only part of it that has to run. A copy
    from before WEEKLY_BOARDS existed gives ALL_BOARDS alone.
    """
    found = {}
    try:
        for node in ast.parse(source).body:
            if isinstance(node, ast.Assign):
                for target in node.targets:
                    if isinstance(target, ast.Name) and \
                            target.id in ("ALL_BOARDS", "WEEKLY_BOARDS"):
                        found[target.id] = set(ast.literal_eval(node.value))
    except (SyntaxError, ValueError):
        return None
    if "ALL_BOARDS" not in found:
        return None
    return found["ALL_BOARDS"] | found.get("WEEKLY_BOARDS", set())


def base_all_boards():
    """ALL_BOARDS at the PR's base revision, or None -- which widens."""
    repo = os.environ.get("GITHUB_REPOSITORY")
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    sha = _event().get("pull_request", {}).get("base", {}).get("sha")
    if not (repo and token and sha):
        return None
    url = (f"https://api.github.com/repos/{repo}/contents/.github/scripts/"
           f"{SELECTOR}?ref={sha}")
    request = urllib.request.Request(url, headers={
        "Authorization": f"Bearer {token}",
        "Accept": "application/vnd.github.raw",
    })
    with urllib.request.urlopen(request, timeout=30) as response:
        return all_boards_of(response.read().decode())


def _event():
    path = os.environ.get("GITHUB_EVENT_PATH")
    if not (path and os.path.exists(path)):
        return {}
    with open(path) as handle:
        return json.load(handle)


# --------------------------------------------------------------------------
# Self-test
# --------------------------------------------------------------------------

def self_test():
    """Fail loudly when this file drifts from the tree it describes."""
    tree = Tree()
    problems = []

    # 1. Every board we claim to build must have a defconfig to build from.
    for board in ALL_BOARDS:
        if board not in tree.boards:
            problems.append(f"{board} is in ALL_BOARDS but has no defconfig")

    # 2. Every board directory must either back a board in the matrix or be
    #    named as one we knowingly do not build.
    for path in sorted(glob.glob(f"{REPO_ROOT}/br-ext-chip-*/board/*")):
        if not os.path.isdir(path):
            continue
        vendor_dir, family = path.split(os.sep)[-3], path.split(os.sep)[-1]
        if tree.boards_for_family(vendor_dir, family):
            continue
        if (vendor_dir, family) not in UNBUILT_FAMILIES:
            problems.append(
                f"{vendor_dir}/board/{family}/ backs no board in ALL_BOARDS; add it "
                f"to UNBUILT_FAMILIES if that is deliberate")

    # 2b. And the same contract one level down, per defconfig. Check 2 works on
    #     board DIRECTORIES, so it only ever noticed a whole family leaving the
    #     matrix; a board added to a family that was already built was invisible
    #     to it. Nineteen defconfigs had accumulated that way.
    for board in sorted(tree.boards):
        if board in tree.built or board in UNBUILT_BOARDS:
            continue
        info = tree.boards[board]
        if (info["vendor_dir"], info["family"]) in UNBUILT_FAMILIES:
            continue
        problems.append(
            f"{board} has a defconfig but nothing builds it; add it to ALL_BOARDS, "
            f"or to UNBUILT_BOARDS with the reason if that is deliberate")
    # The reverse, so the list cannot rot into a set of names that explain
    # nothing: an entry that got deleted, renamed, or quietly promoted.
    for board, reason in sorted(UNBUILT_BOARDS.items()):
        if board not in tree.boards:
            problems.append(f"{board} is in UNBUILT_BOARDS but has no defconfig; drop it")
        elif board in tree.built:
            problems.append(
                f"{board} is in UNBUILT_BOARDS but ALL_BOARDS builds it; drop it")
        elif not reason.strip():
            problems.append(f"{board} is in UNBUILT_BOARDS with no reason given")

    # 2c. all-patches-nokernel links every all-patches/<pkg> but linux.
    base = f"{REPO_ROOT}/general/package"
    want = {d for d in os.listdir(f"{base}/all-patches")
            if d != "linux" and os.path.isdir(f"{base}/all-patches/{d}")}
    #     Its own linux/ holds the kernel tarball's hash only, no patch.
    have, odd = set(), []
    for d in os.listdir(f"{base}/all-patches-nokernel"):
        p = f"{base}/all-patches-nokernel/{d}"
        if os.path.islink(p) and os.readlink(p) == f"../all-patches/{d}":
            have.add(d)
        elif d == "linux" and not os.path.islink(p) and os.path.isdir(p) and \
                os.listdir(p) == ["linux.hash"]:
            continue
        else:
            odd.append(d)
    if want != have or odd:
        problems.append(
            f"general/package/all-patches-nokernel/ must link ../all-patches/<pkg> for "
            f"every package but linux (linux/ holds linux.hash only): missing "
            f"{sorted(want - have)}, extra {sorted((have - want) | set(odd))}")

    # 3. Same contract for packages. This is the check that catches a defconfig
    #    or a _DEPENDENCIES edit quietly taking a package out of the matrix.
    for path in sorted(glob.glob(f"{REPO_ROOT}/general/package/*/")):
        package = path.rstrip(os.sep).split(os.sep)[-1]
        if package in PACKAGE_NON_PACKAGES:
            if tree.symbols_of.get(package):
                problems.append(
                    f"general/package/{package}/ now declares a Config.in symbol; it is "
                    f"listed in PACKAGE_NON_PACKAGES and would stop widening")
            continue
        if not tree.symbols_of.get(package):
            problems.append(
                f"general/package/{package}/ has no Config.in symbol; add it to "
                f"PACKAGE_NON_PACKAGES if it is not a Buildroot package")
            continue
        if tree.boards_for_package(package) or package in tree.implicit:
            continue
        if package not in NOT_BUILT:
            problems.append(
                f"general/package/{package}/ is built by no board in ALL_BOARDS; add "
                f"it to NOT_BUILT if that is deliberate")
    for package in sorted(NOT_BUILT):
        if package in tree.implicit:
            problems.append(
                f"{package} is in NOT_BUILT but its symbol defaults on; boards "
                f"build it without naming it, so drop it")
        if tree.boards_for_package(package):
            problems.append(
                f"{package} is in NOT_BUILT but the matrix builds it now; drop it")

    # 4. The smoke set has to be real boards, has to be smaller than the thing
    #    it stands in for, and has to span every way the build can differ --
    #    otherwise it is not a smoke test, it is a guess.
    for board in SMOKE_BOARDS:
        if board not in tree.boards:
            problems.append(f"{board} is in SMOKE_BOARDS but has no defconfig")
        elif board not in tree.built:
            problems.append(f"{board} is in SMOKE_BOARDS but not in ALL_BOARDS")
    # classify() consults the no-build lists first, so a name in both is dead
    # config: it reads as "smoke-tested" and builds nothing. Safe, but a lie.
    for both, where in [(NO_BUILD_WORKFLOWS & SMOKE_WORKFLOWS, "workflow"),
                        (NO_BUILD_SCRIPTS & SMOKE_SCRIPTS, "script")]:
        for name in sorted(both):
            problems.append(
                f"{name} is both a no-build and a smoke {where}; the no-build "
                f"list wins and the smoke entry never fires")
    # A renamed or deleted entry stops matching and silently widens. Harmless,
    # but it is a list of names that no longer describe anything.
    for names, directory in [(NO_BUILD_WORKFLOWS | SMOKE_WORKFLOWS, "workflows"),
                             (NO_BUILD_SCRIPTS | SMOKE_SCRIPTS, "scripts")]:
        for name in sorted(names):
            if not os.path.exists(os.path.join(REPO_ROOT, ".github", directory, name)):
                problems.append(
                    f".github/{directory}/{name} is classified but does not exist")
    # Every file under .github/scripts and .github/workflows is classified.
    # An unlisted one widens, which is safe but costs a full matrix on every
    # push of every PR that touches it -- so make the PR that adds it decide.
    for names, directory in [(NO_BUILD_WORKFLOWS | SMOKE_WORKFLOWS, "workflows"),
                             (NO_BUILD_SCRIPTS | SMOKE_SCRIPTS | WIDEN_ON_PURPOSE,
                              "scripts")]:
        for name in sorted(os.listdir(os.path.join(REPO_ROOT, ".github", directory))):
            if os.path.isfile(os.path.join(REPO_ROOT, ".github", directory, name)) \
                    and name not in names:
                problems.append(
                    f".github/{directory}/{name} is not classified; add it to the "
                    f"no-build or smoke list, or it widens every PR to the full matrix")
    if len(tree.smoke) >= len(tree.built):
        problems.append("SMOKE_BOARDS is not smaller than the full matrix")
    covered = set().union(*(tree.boards[b]["traits"] for b in tree.smoke)) \
        if tree.smoke else set()
    # The weekly boards are left out: a CI-plumbing change does not build them,
    # so their traits are proven by the weekly run, not by the smoke set.
    for trait in sorted(set().union(*(tree.boards[b]["traits"] for b in tree.nightly))):
        if trait not in covered:
            problems.append(
                f"no board in SMOKE_BOARDS has {trait}; a CI-plumbing change "
                f"would go unproven for it")

    # 5. The narrowing must be sound: what is not recognised as one SoC's own
    #    has to come back with the full matrix, and what is has to come back
    #    with exactly the boards that build it.
    full = len(tree.nightly)
    smoke = len(tree.smoke)
    cases = [
        # Vendor packages narrow to the families that enable them.
        (["general/package/hisilicon-osdrv-hi3516ev200/files/script/load_hisilicon"],
         8, "osdrv narrows to its family"),
        (["general/package/hisilicon-opensdk/hisilicon-opensdk.mk"],
         60, "opensdk spans HiSilicon and Goke"),
        (["general/package/goke-osdrv-gk7205v200/Config.in"], 7, "goke osdrv"),
        (["general/package/hisilicon-osdrv-hi3520dv200/files/script/load_hisilicon"],
         1, "single-board osdrv"),
        # The two edge kinds the closure depends on. uclibc-compat is reached
        # through a .mk _DEPENDENCIES line from the three hi3516cv100 boards
        # and hi3521v100 (gk7206v100 selects it too, the fifth), and sigmastar-osdrv-sensors
        # only through a Config.in select; either kind missing drops the count.
        (["general/package/uclibc-compat/src/uclibc-compat-static.c"],
         5, "reached via .mk _DEPENDENCIES"),
        (["general/package/sigmastar-osdrv-sensors/Config.in"],
         23, "reached via Config.in select"),
        # Shared packages narrow too, just barely.
        (["general/package/majestic/majestic.mk"], 122, "majestic is nearly everywhere"),
        # Board configs and kernel configs.
        (["br-ext-chip-goke/configs/gk7205v200_lite_defconfig"], 1, "one defconfig"),
        (["br-ext-chip-hisilicon/board/hi3516ev200/hi3516ev300.generic.config"],
         8, "kernel config narrows to its family"),
        (["general/package/hisilicon-osdrv-hi3516cv200/files/script/load_hisilicon",
          "br-ext-chip-hisilicon/configs/hi3516cv200_lite_defconfig"],
         4, "union of two narrowing paths"),
        # The weekly boards build on a PR only for what is theirs alone.
        (["br-ext-chip-allwinner/configs/v83x_lite_defconfig"], 1,
         "a weekly board's defconfig"),
        (["br-ext-chip-allwinner/board/v83x/v83x.generic.config"], 2,
         "the weekly family's kernel config"),
        (["general/package/allwinner-osdrv-v83x/allwinner-osdrv-v83x.mk"], 2,
         "a package only the weekly boards build"),
        (["br-ext-chip-allwinner/configs/v83x_lite_defconfig",
          "general/package/hisilicon-osdrv-hi3520dv200/files/script/load_hisilicon"],
         2, "a weekly defconfig beside a nightly board's package"),
        # Everything shared, global, or unknown widens.
        (["Makefile"], full, "build system"),
        (["general/openipc.fragment"], full, "fragment appended to every defconfig"),
        (["general/overlay/etc/passwd"], full, "overlay ships in every rootfs"),
        # A shell script there is packed the same way for every board.
        (["general/overlay/usr/sbin/sysupgrade", ".github/scripts/test_sysupgrade.sh"],
         smoke, "an overlay shell script and its test"),
        (["general/overlay/etc/init.d/rcS"], smoke, "an overlay init script"),
        (["general/overlay/usr/sbin/no-such-script"], full, "a deleted overlay script widens"),
        (["general/overlay/usr/sbin/sysupgrade", "general/overlay/etc/passwd"],
         full, "an overlay script beside another overlay file widens"),
        (["general/overlay/usr/sbin/sysupgrade", "general/scripts/rootfs_script.sh"],
         full, "a script that runs in the build still widens"),
        (["general/scripts/rootfs_script.sh"], full, "post-build hook"),
        (["general/package/Config.in"], full, "package registry"),
        (["general/package/all-patches/gcc/11.4.0/0001-libsanitizer-musl-compat.patch"],
         full, "BR2_GLOBAL_PATCH_DIR applies to every build"),
        (["general/package/busybox/busybox.config"], full, "every defconfig points at it"),
        # external.mk includes every package's .mk and Config.in sources every
        # Config.in, so a package nothing enables can still break every board.
        # ...but the parse is the same on every board, so the smoke set proves it.
        (["general/package/rtl8188eus-openipc/rtl8188eus-openipc.mk"],
         smoke, "a package no board enables is proven by the smoke set"),
        (["general/package/legacy/datalink/files/tweaksys"],
         smoke, "a nested legacy package no board enables"),
        (["general/package/legacy/sigmastar-motors/Config.in"],
         1, "a nested legacy package narrows to the board enabling it"),
        (["general/package/legacy/Config.in"], full, "a file directly in legacy/"),
        # A package whose symbol defaults on is built by boards that never
        # name it, which the graph cannot see: it must not fall to the smoke set.
        (["general/package/linux-patcher/linux-patcher.mk"],
         full, "a package enabled by a Kconfig default widens"),
        (["general/package/all-patches/busybox/0001-x.patch"],
         full, "the global patch dir is no package, and widens"),
        (["br-ext-chip-hisilicon/external.mk"], full, "vendor external tree"),
        ([".github/scripts/ci-matrix.py"], full,
         "this file, with no base revision to compare against, widens"),
        ([".github/workflows/some-new-thing.yml"], full, "an unknown workflow widens"),
        ([".github/scripts/some-new-thing.sh"], full, "an unknown script widens"),
        # CI plumbing gets the smoke set: it cannot change image content, only
        # whether the steps still run.
        ([".github/workflows/build.yml"], smoke, "the build workflow smoke-tests"),
        ([".github/scripts/check_target_modules.sh"], smoke, "the module check"),
        ([".github/workflows/build.yml", ".github/workflows/qodo-gate.yml"],
         smoke, "smoke plus something that never builds"),
        ([".github/workflows/build.yml", "general/overlay/etc/passwd"],
         full, "smoke loses to anything that changes an image"),
        ([".github/workflows/build.yml", ".github/scripts/ci-matrix.py"],
         full, "smoke loses to the selector itself"),
        ([".github/workflows/build.yml", "general/package/goke-osdrv-gk7205v200/x"],
         len(set(tree.smoke) | set(tree.boards_for_package("goke-osdrv-gk7205v200"))),
         "smoke unions with a narrowed package"),
        (["general/package/hisilicon-osdrv-hi3516ev200/x", "general/overlay/etc/passwd"],
         full, "one shared path widens the whole set"),
        # Nothing that reaches a build.
        (["README.md"], 0, "readme"),
        (["docs/anything.md"], 0, "docs"),
        (["LICENSE"], 0, "licence"),
        ([".pr_agent.toml"], 0, "review agent config"),
        (["pr_compliance_checklist.yaml"], 0, "compliance checklist"),
        (["best_practices.md"], 0, "review standards are markdown"),
        (["CLAUDE.md"], 0, "agent instructions are markdown"),
        ([".github/workflows/qodo-gate.yml"], 0, "review gate never builds"),
        ([".github/workflows/issue-labeler.yml"], 0, "the issue labeller never builds"),
        ([".github/workflows/stale-approvals.yml"], 0, "the run pruner never builds"),
        ([".github/workflows/pr-merged.yml"], 0, "the merged-PR canceller never builds"),
        ([".github/scripts/lint-issue-forms.py"], 0, "the issue-form linter never builds"),
        ([".github/ISSUE_TEMPLATE/config.yml"], 0, "issue templates never build"),
        ([".github/ISSUE_TEMPLATE/1-bug.yml"], 0, "an issue form never builds"),
        ([".github/scripts/test_sysupgrade.sh"], 0, "shell-tests fixture"),
        ([".github/scripts/test_check_mac.sh"], 0, "shell-tests: MAC derivation"),
        ([".github/scripts/test_crashlog.sh"], 0, "shell-tests: crash log capture"),
        ([".github/scripts/test_failsafe_log.sh"], 0, "shell-tests: failed-boot log"),
        ([".github/scripts/test_bootcount_clear.sh"], 0, "shell-tests: boot counter clear"),
        ([".github/scripts/test_majestic_supervise.sh"], 0, "shell-tests: majestic supervisor"),
        ([".github/scripts/test_strip_shell_comments.sh"], 0, "shell-tests: stripper"),
        ([".github/scripts/test_automount.sh"], 0, "shell-tests: automount"),
        ([".github/scripts/test_excludes_report.sh"], 0, "shell-tests: excludes"),
        ([".github/scripts/test_ca_bundle_lite.sh"], 0, "shell-tests: lite CA bundle"),
        ([".github/scripts/test_network_failover.sh"], 0, "shell-tests: network failover"),
        ([".github/scripts/test_wlanap.sh"], 0, "shell-tests: SoftAP onboarding and fallback"),
        ([".github/scripts/test_init_overlay.sh"], 0, "shell-tests: init overlay"),
        ([".github/workflows/toolchain-asan.yml"], 0, "ASan toolchain is dispatch-only"),
        ([".github/workflows/toolchain-aarch64.yml"], 0, "aarch64 toolchain is dispatch-only"),
        ([".github/workflows/vendor-abi.yml"], 0, "the advisory ABI audit"),
        ([".github/workflows/lint.yml"], 0, "the workflow linter never builds"),
        ([".github/scripts/lint-workflow-shell.py"], 0, "its script"),
        ([".github/PULL_REQUEST_TEMPLATE.md"], 0, "PR template"),
        ([".gitignore"], 0, "git metadata"),
        ([".editorconfig"], 0, "editor metadata"),
        (["contrib/openipc-bisect/openipc-bisect"], 0, "developer tooling"),
        ([".pr_agent.toml", "docs/architecture.md"], 0, "review config plus docs"),
        (["best_practices.md",
          "general/package/goke-osdrv-gk7205v200/Config.in"], 7, "rules plus SoC code"),
        # ...and the same names anywhere else, or with anything appended, are
        # not them. Unanchored these would skip CI for whatever they really are.
        (["LICENSES/vendor.txt"], full, "LICENSES/ is not the licence file"),
        (["READMEgenerator.c"], full, "README prefix is not a readme"),
        (["general/package/majestic/README.md"],
         122, "markdown inside a package is that package"),
        (["br-ext-chip-hisilicon/board/hi3516ev200/NOTES.md"],
         8, "markdown inside a board dir is that family"),
        (["general/scripts/pr_compliance_checklist.yaml"],
         full, "same name under general/ is not the checklist"),
        ([".pr_agent.toml.orig"], full, "a merge leftover is not the config"),
        (["tools/.pr_agent.toml"], full, "same name in a subdirectory is not the config"),
        (["general/.gitignore"], full, "a .gitignore under general/ is not the root one"),
        ([".gitignore.bak"], full, "a backup is not the ignore file"),
    ]
    for paths, expected, what in cases:
        got = len(classify(tree, paths)["rows"])
        if got != expected:
            problems.append(f"{what}: expected {expected} rows, got {got}")

    # 5a. Overlay scripts that could add more than one step widen.
    global OVERLAY_SCRIPT_LIMIT
    script = "general/overlay/usr/sbin/sysupgrade"
    limit, OVERLAY_SCRIPT_LIMIT = OVERLAY_SCRIPT_LIMIT, overlay_script(script) - 1
    if len(classify(tree, [script])["rows"]) != full:
        problems.append("an overlay script over OVERLAY_SCRIPT_LIMIT must widen")
    OVERLAY_SCRIPT_LIMIT = limit

    # 5b. An edit to this file builds the smoke set, plus whatever it adds to
    #     the matrix, when the base revision's ALL_BOARDS is known.
    selector = [".github/scripts/ci-matrix.py"]
    newest = tree.built[-1]
    for base, expected, what in [
            (set(tree.built), set(tree.smoke), "selector edit adding no board"),
            (set(tree.built) - {newest}, set(tree.smoke) | {newest},
             "selector edit adding a board builds it too")]:
        got = set(classify(tree, selector, base_boards=base)["rows"])
        if got != expected:
            problems.append(f"{what}: expected {sorted(expected)}, got {sorted(got)}")
    if len(classify(tree, selector + ["general/overlay/etc/passwd"],
                    base_boards=set(tree.built))["rows"]) != full:
        problems.append("selector edit plus an overlay file must still widen")
    added = set(tree.built) - {WEEKLY_BOARDS[0]}
    if set(classify(tree, selector + ["general/overlay/etc/passwd"],
                    base_boards=added)["rows"]) != set(tree.nightly) | {WEEKLY_BOARDS[0]}:
        problems.append("a widening PR that adds a weekly board must build it too")
    # 5c. A change to the package index made only of source lines builds the
    #     boards enabling those packages plus the smoke set; anything else in
    #     it, or a diff we could not read, widens.
    index = [PACKAGE_INDEX]
    line = 'source "$BR2_EXTERNAL_GENERAL_PATH/package/{}/Config.in"'
    package = next(p for p in sorted(tree.symbols_of)
                   if p not in tree.implicit and tree.pull_request_boards_for_package(p)
                   and set(tree.pull_request_boards_for_package(p)) - set(tree.smoke))
    expected = set(tree.smoke) | set(tree.pull_request_boards_for_package(package))
    got = set(classify(tree, index, index_packages={package})["rows"])
    if got != expected:
        problems.append(f"index source line for {package}: expected "
                        f"{sorted(expected)}, got {sorted(got)}")
    if len(classify(tree, index)["rows"]) != full:
        problems.append("an index edit with no readable diff must widen")
    if tree.implicit and len(classify(
            tree, index, index_packages={sorted(tree.implicit)[0]})["rows"]) != full:
        problems.append("an index source line for a default-on package must widen")
    if len(classify(tree, index + ["general/overlay/etc/passwd"],
                    index_packages={package})["rows"]) != full:
        problems.append("an index source line plus an overlay file must still widen")
    for patch, want, what in [
            (f"@@ -1,2 +1,3 @@\n {line.format('a')}\n+{line.format(package)}\n",
             {package}, "an added source line"),
            (f"@@ -1,3 +1,2 @@\n-{line.format(package)}\n {line.format('a')}\n",
             {package}, "a removed source line"),
            (f"@@ -1,2 +1,3 @@\n+menu \"x\"\n+{line.format(package)}\n",
             None, "a source line with a menu"),
            ("", None, "an empty diff")]:
        if package_index_change(patch) != want:
            problems.append(f"package_index_change on {what}: expected {want}")

    source = open(os.path.abspath(__file__)).read()
    if all_boards_of(source) != set(ALL_BOARDS) | set(WEEKLY_BOARDS):
        problems.append("all_boards_of() cannot read ALL_BOARDS and WEEKLY_BOARDS "
                        "back out of this file")
    if all_boards_of('ALL_BOARDS = ["a"]') != {"a"}:
        problems.append("all_boards_of() must read a base from before WEEKLY_BOARDS")
    if all_boards_of("ALL_BOARDS = [") is not None:
        problems.append("all_boards_of() must give None, not raise, on a broken file")

    # 6. Zero rows and "go build something" must never be emitted together, in
    #    either direction: Actions errors on an empty include list, and a row
    #    list nobody builds is a matrix that silently proves nothing.
    for paths, _, what in cases:
        decision = classify(tree, paths)
        if decision["needs_build"] and not decision["rows"]:
            problems.append(f"{what}: needs_build with an empty matrix")
        if decision["rows"] and not decision["needs_build"]:
            problems.append(f"{what}: rows with needs_build false")

    # 7. Non-PR events and the escape hatch always get everything.
    for kwargs, what in [({"event": "schedule"}, "schedule"),
                         ({"event": "workflow_dispatch"}, "dispatch"),
                         ({"labels": [FULL_LABEL]}, FULL_LABEL),
                         ({"event": "workflow_dispatch", "nightly": True,
                           "weekday": WEEKLY_DAY}, "the nightly on WEEKLY_DAY")]:
        if set(classify(tree, ["README.md"], **kwargs)["rows"]) != set(tree.built):
            problems.append(f"{what} must build everything")
    # 7b. Any other day's nightly builds every board but the weekly ones.
    for day in range(7):
        if day == WEEKLY_DAY:
            continue
        got = set(classify(tree, ["README.md"], event="workflow_dispatch",
                           nightly=True, weekday=day)["rows"])
        if got != set(tree.nightly):
            problems.append(f"the nightly on weekday {day} must build all but the "
                            f"weekly boards, got {len(got)} boards")
    for board in WEEKLY_BOARDS:
        if board not in tree.boards:
            problems.append(f"{board} is in WEEKLY_BOARDS but has no defconfig")
        if board in ALL_BOARDS:
            problems.append(f"{board} is in both ALL_BOARDS and WEEKLY_BOARDS")
    if classify(tree, ["general/package/majestic/majestic.mk"], draft=True)["needs_build"]:
        problems.append("a draft pull request must not build")

    # 8. No workflow may declare a top-level key twice. This is legal YAML ---
    #    the last one wins, which is why a local lint waves it through --- but
    #    Actions rejects the file outright and the run fails with no jobs at
    #    all. Squash-merging a stacked branch is how one appears: the same block
    #    added by two commits with different SHAs is two independent additions
    #    to git, and it keeps both.
    workflows = os.path.join(REPO_ROOT, ".github", "workflows")
    for name in sorted(os.listdir(workflows)):
        if not name.endswith((".yml", ".yaml")):
            continue
        seen = set()
        with open(os.path.join(workflows, name)) as handle:
            for line in handle:
                key = re.match(r"([A-Za-z_][\w-]*):", line)   # column 0 only
                if not key:
                    continue
                if key.group(1) in seen:
                    problems.append(
                        f".github/workflows/{name} declares '{key.group(1)}' more than "
                        f"once; Actions will refuse the file")
                seen.add(key.group(1))

    for problem in problems:
        print(f"ci-matrix: {problem}", file=sys.stderr)
    if problems:
        return 1
    print(f"ci-matrix: self-test ok ({len(tree.built)} boards, "
          f"{len(tree.symbols_of)} packages, {len(cases)} cases)")
    return 0


# --------------------------------------------------------------------------

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--stdin", action="store_true",
                        help="read changed paths from stdin instead of the API")
    parser.add_argument("--base-file", metavar="PATH",
                        help="with --stdin: the base revision's ci-matrix.py, so an "
                             "edit to it narrows as it would on a pull request")
    parser.add_argument("--index-diff", metavar="PATH",
                        help="with --stdin: a diff of general/package/Config.in, "
                             "so a change of only source lines narrows as it "
                             "would on a pull request")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()

    if args.self_test:
        return self_test()

    tree = Tree()
    if args.stdin:
        changed = [line.strip() for line in sys.stdin if line.strip()]
        event, labels, draft = "pull_request", [], False
        nightly, weekday = False, None
        base_boards, index_patch = None, None
        if args.base_file:
            with open(args.base_file) as handle:
                base_boards = all_boards_of(handle.read())
        if args.index_diff:
            with open(args.index_diff) as handle:
                index_patch = handle.read()
    else:
        event = os.environ.get("GITHUB_EVENT_NAME", "pull_request")
        pull_request = _event().get("pull_request", {})
        labels = [label["name"] for label in pull_request.get("labels", [])]
        draft = bool(pull_request.get("draft"))
        changed, base_boards, index_patch = None, None, None
        # A dispatch's inputs reach the event payload as strings.
        nightly = str((_event().get("inputs") or {}).get("nightly", "")).lower() == "true"
        weekday = datetime.datetime.now(datetime.timezone.utc).weekday()
        if event == "pull_request":
            try:
                changed, index_patch = changed_files_from_api()
            except (urllib.error.URLError, OSError, ValueError) as exc:
                # Never fail the run over this; an empty list means full matrix.
                print(f"ci-matrix: cannot list PR files ({exc})", file=sys.stderr)
            if changed and f".github/scripts/{SELECTOR}" in changed:
                try:
                    base_boards = base_all_boards()
                except (urllib.error.URLError, OSError, ValueError) as exc:
                    # None: an edit to this file then widens, as it always did.
                    print(f"ci-matrix: cannot read the base {SELECTOR} ({exc})",
                          file=sys.stderr)

    decision = classify(tree, changed or [], labels, event, draft, base_boards,
                        package_index_change(index_patch), nightly, weekday)

    print(f"ci-matrix: {len(decision['rows'])}/{len(tree.built)} boards "
          f"(needs_build={decision['needs_build']}) --- {decision['reason']}",
          file=sys.stderr)
    for board in decision["rows"]:
        print(f"  {board}", file=sys.stderr)

    lines = [
        f"matrix={json.dumps(decision['matrix'], separators=(',', ':'))}",
        f"needs-build={str(decision['needs_build']).lower()}",
        f"reason={decision['reason']}",
    ]
    # Write $GITHUB_OUTPUT here rather than having the workflow redirect stdout
    # into it. Under a redirect every print() in this file is one keystroke away
    # from corrupting the step outputs, and a crash between the first line and
    # the last leaves a half-written file that Actions still reads. Diagnostics
    # go to stderr precisely so that cannot happen -- which is a rule that has
    # to hold forever to stay safe, instead of a property of the code.
    # Falls back to stdout so a local run still shows what it decided.
    destination = None if args.stdin else os.environ.get("GITHUB_OUTPUT")
    if destination:
        with open(destination, "a") as handle:
            handle.write("\n".join(lines) + "\n")
    else:
        print("\n".join(lines))
    return 0


if __name__ == "__main__":
    sys.exit(main())
