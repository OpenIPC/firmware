# CLAUDE.md

Orientation for anyone — human or AI coding assistant — about to change this repository.
`AGENTS.md` is a symlink to this file, so Claude Code, Codex, Cursor, Copilot and the rest read
the same text.

This file tells you where things are and what will get a pull request closed. It does not replace
the review contract: `best_practices.md` holds the judgement calls, each one traced to a pull
request that was actually closed, and `pr_compliance_checklist.yaml` holds the binary gates. Read
`best_practices.md` before changing anything under `general/`.

## What this is

OpenIPC firmware is a Buildroot **external tree** that builds images for IP cameras across 13
SoC-vendor trees. Buildroot itself is **not vendored** — `make` downloads the version pinned in
`BR_VER` at the top of the `Makefile` into `$(TARGET)/buildroot-$(BR_VER)/`. When you need
Buildroot's own `package/`, `linux/` or `toolchain/` logic, read it there; it is not in this repo.

`make list` prints every board configuration. Do not trust a board count written down anywhere,
including here — the list moves.

One consequence drives every rule below. `general/overlay/` and `general/package/` are shared, so
a single file there reaches every camera of a family. Those cameras sit in places nobody can
physically reach, there is no staged rollout, and a bad change is discovered only after
`sysupgrade` has already written it to flash. Weight a change by how many cameras the file you
touched reaches, not by how many lines you changed.

## Before you start: is this the right repository?

The most common reason a well-made pull request gets closed here is that it belongs somewhere
else. Check this first — it costs a minute and can save an evening.

| What you are changing | Where it goes |
| --- | --- |
| Kernel source and kernel patches | [OpenIPC/linux][linux] |
| Support for one specific retail camera model | [OpenIPC/builder][builder] |
| Probing, identification, bring-up tooling | [OpenIPC/ipctool][ipctool] |
| HiSilicon sensor drivers and open SDK code | [OpenIPC/openhisilicon][openhisilicon] |
| Sigmastar sensor drivers | [OpenIPC/sensors][sensors] |
| A bug in the video stream itself | majestic's maintainers, not a shim here |
| Documentation, device notes, how-tos | [OpenIPC/wiki][wiki], [docs][docs] |

Kernel patches in particular: they go to OpenIPC/linux, never into
`general/package/all-patches/linux/`. The board *kernel config* is the exception that stays
here — `br-ext-chip-<vendor>/board/<family>/<model>.<variant>.config` belongs to this
repository, and turning a symbol on for one board is an edit to that file, not a kernel change.

What does belong here: shared packages, SoC-family drivers and load scripts, the root filesystem
overlay, board defconfigs for a whole SoC or variant, and the build system.

## Build

```sh
make BOARD=hi3516cv200_lite      # full build and repack for one board
make                             # whiptail menu of every board, then the same
make list                        # available board configurations
make package                     # available packages, as br-<name> targets
make deps                        # apt build dependencies (uses sudo) plus kconfiglib

make BOARD=<board> br-linux      # br-<x> runs Buildroot's own <x> target
make BOARD=<board> br-majestic-rebuild
make BOARD=<board> size-report   # per-file breakdown of what is in the image

make clean                       # drop build/images/target, keep buildroot and the dl cache
make distclean                   # drop everything, including the downloaded buildroot
```

`BOARD` is matched with `grep -m1` against `br-ext-*/configs/*_defconfig`, so a prefix works but
silently picks the first match — spell the board out. `TARGET` defaults to `$(PWD)/output`; if
you build more than one board locally, give each its own `TARGET=$(PWD)/output-<board>` or they
will contaminate each other.

Boards download a prebuilt toolchain from the `toolchain` release, picked for the build host by
`uname -m`: `toolchain.<vendor>-<family>.tgz` on x86_64, `toolchain.<vendor>-<family>-aarch64.tgz`
on aarch64. `TOOLCHAIN_HOST_ARCH=x86_64` or `aarch64` overrides the guess. Only a few families
have an aarch64 archive, which `toolchain-aarch64.yml` builds on request. On an aarch64 host the
others stop before Buildroot starts building, with the commands that build the toolchain locally
and put it where the next `make` finds it.

## Common tasks

### Add a WiFi driver to a board

Most images ship no driver for your dongle because a driver is often 1.5 MB and an 8 MB board has
7552 KB for the kernel and the rootfs together.

1. Find the package: `general/package/` carries `rtl8188fu-openipc`, `rtl8189fs-openipc`,
   `rtl88x2eu-openipc`, `aic8800-openipc`, `atbm-wifi` and others. `make package` lists them all.
2. Enable its symbol — `BR2_PACKAGE_<CHIP>_OPENIPC=y` — in the board's defconfig at
   `br-ext-chip-<vendor>/configs/<model>_<variant>_defconfig`.
3. Rebuild and read the size line the build prints. If it overflows, see *Make an image fit flash*.

Wiki: [adding-wifi-driver](https://github.com/OpenIPC/wiki/blob/master/en/adding-wifi-driver.md).
If this is for one retail camera rather than a whole SoC or variant, it belongs in OpenIPC/builder.

### Add a sensor to an SoC family

Additive only. Add an entry to the sensor list the package already builds — for example
`HISILICON_OPENSDK_SENSORS_<family>` in `general/package/hisilicon-opensdk/hisilicon-opensdk.mk`
— or add a case arm to the family's `load_<vendor>` script.

Do **not** repoint the family default (`SNS_TYPE0` in
`general/package/<vendor>-osdrv-*/files/script/load_<vendor>`) at the sensor on your desk. That
default serves every board in the family; changing it takes video away from all of them. This is
`best_practices.md` §1.2, written from #2241.

Wiki: [firmware-sensors](https://github.com/OpenIPC/wiki/blob/master/en/firmware-sensors.md),
[a worked example](https://github.com/OpenIPC/wiki/blob/master/en/firmware-sensor-install-sc223a.md).

### Add a board or a variant

1. `br-ext-chip-<vendor>/configs/<model>_<variant>_defconfig` is the entry point. The mainline
   variants are `lite`, `ultimate` and `neo`; a few vendor-specific ones exist.
2. Its kernel config lives at `br-ext-chip-<vendor>/board/<family>/<model>.<variant>.config`.
   Kernel sources come from OpenIPC/linux as a tarball named `<vendor>-<family>`.
3. **Register it with CI.** A new defconfig must be added to `ALL_BOARDS` in
   `.github/scripts/ci-matrix.py`, or to `UNBUILT_BOARDS` / `UNBUILT_FAMILIES` *with a reason*.
   `ci-matrix.py --self-test` is a merge gate and will fail the pull request otherwise.
4. **A kernel with a device tree supports `dtoverlay=` from the first pull request.** Set
   `CONFIG_OF_DTOVERLAY=y` in the board's kernel config. A new kernel branch gets the code first:
   port `drivers/of/dtoverlay.c`, with its hooks in `drivers/of/fdt.c`, from the branch nearest in
   version (`grainmedia-gm8126` for 7.x, `rockchip-rk35xx` for 6.1, `ambarella-s3l` for 3.10). If the
   platform edits its tree early in boot, or reads memory nodes of its own there, an overlay must not
   undo that. `check-dtoverlay.py` is a merge gate for this; a kernel without a device tree passes it.
5. **Every kernel has loop devices built in**: `CONFIG_BLK_DEV_LOOP=y` and `CONFIG_BLK_DEV_LOOP_MIN_COUNT=0`.
   `sysupgrade` mounts the new rootfs through one to check it before it writes. `lint.yml` is a merge
   gate for it, but cannot see a count that is left out: the kernel then makes 8.

Anything that should apply to every board goes in `general/openipc.fragment`, which `make
defconfig` concatenates with the board defconfig — not into a hundred separate files.

### Make an image fit flash

NOR boards ship one image, `firmware.bin`: the uImage, then the squashfs at the next 64 KB, in one
`firmware` partition that the kernel splits at boot. **Only the whole is bounded. There is no
separate cap on the kernel or the rootfs**, and a kernel over 2048 KB is fine: OpenIPC's U-Boot
finds the images on the flash and reads the kernel's real size. Do not cut a kernel down or move
options to modules to fit a slot. The fixed 2048 KB + 5120 KB slots are retired; `sysupgrade` still
knows them only to move old cameras off them. The exceptions are `gm8126` and `dm36x`, whose
kernels cannot split yet.

`CHECK_SIZE` in the `Makefile` enforces the caps:

| Image | Cap |
| --- | --- |
| 8 MB NOR, `firmware.bin` | 7552 KB: the chip, less 320 KB of boot area and 320 KB for the smallest overlay |
| 16 MB NOR, `firmware.bin` | 15744 KB, by the same sum |
| NAND | the `repack` target has the number for each kind of image |

`make BOARD=<board> size-report` shows what is taking the space. A board within 32 KB of its cap
prints a headroom warning — that is a real signal, not noise: several boards sit close enough
that one shared-overlay change tips them over.

Note that `general/scripts/rootfs_script.sh` will apply
`general/scripts/excludes/<model>_<variant>.list` if it exists, but this repository ships no such
directory. Those per-device prune lists live in OpenIPC/builder, alongside the device they trim.

### Keep a kernel small in flash and RAM

Check this list when a board gets a new kernel or a new kernel config. A distribution or vendor
config brings drivers no camera image uses, and they cost RAM at every boot, not only flash. Gains
were measured in QEMU with 64 MB of RAM: (3.10) on T31/T23, (4.4) on T41, (7.4) on mainline for MIPS.
One run differs from the next by up to 100 KB.

| Setting | Why | Free RAM |
|---|---|---|
| `BLK_DEV_LOOP_MIN_COUNT=0` | 8 idle loop disks at boot; `losetup -f` still makes one when `sysupgrade` asks | +690 KB (7.4) |
| `BLK_DEV_RAM_COUNT=1` | 16 idle RAM disks. Keep one: qemu-bench boots a rootfs from `/dev/ram0` | with the line above +216 KB (3.10), +1300 KB (4.4) |
| `LEGACY_PTYS` off | 16 old terminal pairs; `ssh` uses `UNIX98_PTYS`, which stays | small |
| `INPUT_KEYBOARD`, `INPUT_MOUSE`, `INPUT_EVDEV`, `SERIO`, `HID`, `VT` off | nothing reads `/dev/input`, there is no screen | +136 KB, -32 KB flash (4.4) |
| `LOG_BUF_SHIFT=14` | since 5.10 the log needs several times its size. Look at `dmesg` first: a T23 boot already fills 62 KB | +560 KB (7.4) |
| `SLUB_TINY`, `BASE_SMALL`, `SLAB_MERGE_DEFAULT` | small allocator tables | +960 KB (7.4) |
| `PREEMPT_VOLUNTARY` instead of `PREEMPT` | less code; check the video for lost frames | +400 KB (7.4) |
| `COMPACTION`, `MIGRATION`, `PROC_PAGE_MONITOR`, `MEMBARRIER` off | not used | +260 KB (7.4) |
| `TRIM_UNUSED_KSYMS` with a whitelist of what our modules import | the largest single gain. A module outside the list does not load | +800 KB, -250 KB flash (7.4) |

- `INPUT=y` switches keyboard and mouse drivers on by default, so name each one as off and read the
  final `.config`, not the board file.
- On T31 and T23 (3.10) `INPUT` itself has to stay: the vendor's USB driver calls it.
- **Keep** NFS, crash dumps, swap and zram, `KALLSYMS`, IPv6, and a log that holds a whole boot.
- Do not patch code out of the kernel for size. 81 unused system calls and more gave 92 KB of RAM and
  34 KB of flash, and the patch has to be carried to each version.
- Measure: `MemFree` after the same uptime and after `echo 3 > /proc/sys/vm/drop_caches`, before and
  after, and the size of `uImage`. Then boot the whole image, not only the kernel.
- On the split layout the rootfs starts in the erase block right after the kernel. Never write only a
  kernel of another size there: the camera no longer finds its rootfs. Flash the whole image.

### Add a device tree overlay

A board that differs from its family's device tree by a controller's mode or a pin (SD on
SDIO0 instead of eMMC, a reset line, a sensor's clock) needs one file, and it goes to the
family's kernel branch in OpenIPC/linux (`<vendor>-<family>`, the tarball this tree builds):
`arch/<arch>/boot/dts/openipc-overlays/<name>.dtso`. A board that differs too much for an
overlay, or needs a node or property removed, puts a whole tree there as `<name>.dts` instead.
A family whose kernel config here has `CONFIG_OF_DTOVERLAY=y` builds every file in that
directory into its kernel, and the camera's owner picks theirs with `fw_setenv dtoverlay <name>`
(several: `a,b`, a whole tree only first) and a reboot. Neither can change `/memory` or
`/reserved-memory`, and the bootloader's `/chosen` always wins. If a name is missing or does not
apply, the kernel logs why and boots the family's tree unchanged.
On Novatek, the Allwinner V83x and the Ambarella S3L the tree comes from the bootloader and has no
symbols: an overlay there names its nodes by path (`&{/i2c@f0220000}`), not by label. On Novatek it
cannot change `/hdal-memory/media` either, and on the S3L not `iavmem` or `fbmem`.
On the RV1109/RV1126 only OpenIPC's U-Boot (the NAND images) passes the variable on. An eMMC camera
keeps the vendor U-Boot, and `fw_setenv` there writes a file that U-Boot never reads, so an owner
cannot pick an overlay on it.
The S3L has no OpenIPC U-Boot at all, so `fw_setenv` picks nothing there. A builder profile whose
kernel carries its own tree and command line names the overlay in its `CONFIG_CMDLINE`.

Before you reach for anything else to describe a board:

- **What an overlay replaces.** A pin function, a clock or a controller's mode that one board needs
  goes in its overlay. Not a kernel module, not `devmem` in an init script, `muxes.sh` or
  `customizer.sh`, not a patch to the family's `.dts` carried in OpenIPC/builder, and not a U-Boot
  build of its own.
- **Selecting it.** The board's `customizer.sh` in OpenIPC/builder runs `fw_setenv dtoverlay <name>`
  and ends with `(sleep 3 ; reboot -f) &`, as `fh8626v100_lite_tenda-cp3-v22` does. A vendor U-Boot,
  or an OpenIPC one from before the variable, does not pass it on: `cat /proc/cmdline` must show
  `dtoverlay=`. If the profile has its own kernel config, that needs `CONFIG_OF_DTOVERLAY=y` too.
- **What every board could use is not an overlay.** A clock that can stay on, a missing `compatible`
  or a driver bug is fixed for the whole family, in its shared tree or driver.
- **A clock that several devices share is changed on all of them.** A driver may read the rate once,
  at probe. The Reolink E1 profile switched the PWM clock with `devmem` later, and its IR LEDs ran
  at 144 kHz instead of 20 (OpenIPC/builder#368).
- **A whole tree needs the same `/reserved-memory`** as the family's, or the kernel refuses it. A
  board that needs another one gets its own image: on Anyka, `CONFIG_AK_OPENIPC_DTB` in its builder
  profile. A whole tree also costs every camera of the family about 8 KB of kernel.
- **`devmem` is still right in two cases**, with a comment that says which: the family's kernel
  config has no `CONFIG_OF_DTOVERLAY=y` (the rest have no device tree at all: `hi3516cv100` lite,
  `gm8136`, `xm530`, `gk710x`), or a vendor module resets the pad after boot. A pad
  used as a GPIO often needs neither, because the kernel switches it when the GPIO is taken: read
  the pad's register before and after `gpio set`.
- **Test it in QEMU or on the board** and look for `dtoverlay: applied <name>` in `dmesg`. An
  overlay that compiles can still be refused at boot.

### Change or add a package

`general/package/<name>/` holds `Config.in`, `<name>.mk`, and usually `files/`. Forks of upstream
Buildroot packages carry an `-openipc` suffix (`dropbear-openipc`, `libcurl-openipc`) so they do
not collide with Buildroot's own, and the symbol and variable prefixes follow
(`BR2_PACKAGE_DROPBEAR_OPENIPC`, `DROPBEAR_OPENIPC_SITE`).

A new package needs three things or it is dead code: a `Config.in`, a line sourcing it in
`general/package/Config.in`, and at least one defconfig that selects it. If nothing selects it on
purpose, add it to `NOT_BUILT` in `ci-matrix.py` with a reason, or `--self-test` fails.

## What the tree will not accept

Summarised from `pr_compliance_checklist.yaml`; the reasoning is in `best_practices.md`.

- **No `LD_PRELOAD`** in any shipped script, package file, or overlay. It intercepts a symbol for
  every caller, is invisible to anyone debugging the process, and freezes the real bug in place.
- **No binaries without buildable source.** Nothing lifted out of a factory image, nothing a
  script in the same pull request generated. A `PROVENANCE.md` documents the problem; it does not
  solve it. The test is the diff marker — anything rendered `Binary files ... differ` — not the
  extension; an executable with no extension is still a blob, and `general/overlay/` is never the
  place for one. A register table copied out of a camera vendor's driver is the same problem
  written in C.
- **A patch against an OpenIPC-owned package is a bridge, not a fix.** 22 of the tree's 23 patched
  packages target third-party upstreams. If a package's `*_SITE` is an `openipc` repository the fix
  belongs there; a patch here passes only when the pull request against the owning repository is
  named, the patch is the minimal delta, and it goes at the next `*_VERSION` bump —
  `libevent-openipc` is the one instance and the model.
- **Nothing ships that nothing runs.** An overlay file needs no `Config.in`, so nothing catches a
  file the camera never opens. Trace the consumer before adding one — reachability is semantic, so
  a basename, a name built at runtime, or an install glob a convention selects from all count.
- **Shipped scripts call only what the image contains.** Busybox applets, or binaries a package in
  the board's defconfig installs. `ipctool` looks installed and is not: the package ships
  `ipcinfo`, and `/usr/sbin/ipctool` is an `extutils` arm that downloads the tool at first use.
- **No runtime patching of vendor blob memory**, and no `kallsyms` address hooking.
- **No hook points in shared scripts.** A shared `load_<vendor>` or `openipc-claim` does
  not source a board file or run a directory of steps. A board difference goes in that
  board's device tree in OpenIPC/linux, which its builder profile selects, or in an overlay
  there that its owner turns on (*Add a device tree overlay* above). Buttons,
  status LEDs and board power go to `hald` and `gpio.conf`, not to a new
  overlay script.
- **`*_SITE` points at an OpenIPC-org repository or a documented upstream**, never a personal
  fork, and a `*_VERSION` bump never becomes less specific than the pin it replaces — a full
  40-character SHA for anything new. `Config.in` help text must name the URL the `.mk` fetches.
- **No board wiring outside the device tree** where the kernel takes overlays. See *Add a device
  tree overlay* above.
- **No board-specific value in shared files.** A sensor name, I2C address, GPIO number,
  resolution, MAC prefix or IP literal does not belong in `general/overlay/` or in a shared
  `load_<vendor>` default. Extending a `load_<vendor>` case arm, or adding a sensor to a
  package's list, is additive and fine; that exemption does not extend to the overlay.
  Per-board values have their own seams — `/usr/share/openipc/customizer.sh` and
  `/usr/share/openipc/muxes.sh`, both run by `S30customizer`; the declarative pin map
  `/usr/share/openipc/gpio.conf`; `late-overlays.list`; and
  `general/scripts/excludes/<model>_<variant>.list`. All of them live per-device in
  OpenIPC/builder under `devices/<board>/`, at the same paths.

## Verifying a change

### Without a camera

Build the board your change affects, then run the checks CI runs that need neither a build
nor a camera. There is no test framework; these are scripts, run them from the repository root:

```sh
bash .github/scripts/test_load_hisilicon.sh                   # os_mem_size derivation
bash .github/scripts/test_load_novatek.sh                     # the osmem / mem= writes (needs busybox)
bash .github/scripts/test_sysupgrade.sh                       # sysupgrade rootfs verification
bash .github/scripts/test_check_mac.sh                        # the MAC the camera gives itself
bash .github/scripts/test_excludes_report.sh                  # excludes lists report stale entries
bash .github/scripts/test_ca_bundle_lite.sh                   # lite CA bundle keeps the roots it must
bash .github/scripts/test_network_failover.sh                 # cable-primary networking, carrier watcher
bash .github/scripts/test_init_overlay.sh                     # init never erases an overlay it cannot mount
STRICT=1 bash .github/scripts/test_shell_parse.sh             # every shipped script parses
STRICT=1 bash .github/scripts/test_strip_shell_comments.sh    # ...and still parses once stripped
python3 .github/scripts/ci-matrix.py --self-test              # the selector agrees with the tree
python3 .github/scripts/lint-workflow-shell.py --self-test    # every workflow run: block parses
python3 general/scripts/tests/test_kconfig_graph.py           # needs kconfiglib (make deps)
```

Two more run only inside CI: `check_target_modules.sh` needs a finished rootfs and says so
in its own header, and `build-summary.py --self-test` only matters if you edit `build.yml`.

`ci-matrix.py --stdin` tells you which boards your change will build:

```sh
git diff --name-only origin/master | python3 .github/scripts/ci-matrix.py --stdin
```

A change to `general/package/Config.in` that only adds or drops `source` lines also builds boards
that enable those packages. CI reads that from the pull request's diff. To get the same answer
locally, pass the diff:

```sh
git diff origin/master -- general/package/Config.in > /tmp/index.diff
git diff --name-only origin/master | python3 .github/scripts/ci-matrix.py --stdin --index-diff /tmp/index.diff
```

### With a camera

CI proves an image builds. Only your board proves it boots and streams. The pull request template
asks for the symptom, the SoC and board, and before/after evidence — paste the actual output
(`dmesg`, `ipcinfo`, the stream behaviour, the image size). A description of the output is not
the output.

This applies to any change that can alter what the firmware does on a camera, which is
nearly all of them. Note it is behaviour, not bytes: every build stamps the commit SHA and
a timestamp into `/usr/lib/os-release`, so byte equality would make even a typo fix count. The exceptions are documentation, review configuration, repository metadata,
`CODEOWNERS`, and CI machinery that only selects, lints or tests. The test is what the file
can change, not where it lives; if that is unclear for your diff, assume it needs a board.

Three things look like exceptions and are not. A zero-board `ci-matrix.py --stdin` result
does not mean your diff reaches no image: the selector reports zero for every defconfig
outside its matrix, and some of those are real boards left out for build cost, so editing
one changes a shipped image with no CI coverage at all. A workflow that feeds a build input
changes image bytes — `build.yml` sets `BUILD_ID` and `BUILD_SHA`, which land in
`/usr/lib/os-release` in every rootfs. And the post-build machinery under `general/scripts/`
rewrites every rootfs the tree builds.

### First boot: the camera ships unclaimed

`general/overlay/etc/shadow` gives root an **empty hash field**, not a password. A password
committed to a public repository is not a credential, and the first-boot journey it produced
asked the user to type a secret everyone already knows before letting them choose a real one.

Until root has a password the camera is *unclaimed*: majestic streams nothing (RTSP 401, ONVIF
unauthorized, HTTP 401 everywhere but the setup page) and there is no shell. Setting the
password claims it. `/etc/shadow` is the only record of the state, read live, so whichever door
sets the password the other sees it at once. `firstboot` — `sysupgrade -n`, which wipes the
overlay — returns the camera to unclaimed for free.

The two doors:

- **Browser** — majestic serves `/setup.html` and `POST /setup` without authentication while
  unclaimed, and 404/403s them the moment there is a password.
- **SSH or serial** — `general/overlay/usr/sbin/openipc-claim` is root's login shell
  (`general/overlay/etc/passwd`). It refuses anything non-interactive, runs `passwd`, then puts
  `/bin/sh` back and steps aside. It is self-disabling — a camera claimed through the browser
  finds it transparent and repairs `/etc/passwd` on the next login — so a broken gate cannot
  lock anyone out of a camera that has an owner.

**The claim is also where the Majestic EULA is accepted.** The document (en/ru/zh-CN) ships at
`/usr/share/openipc/eula/eula.<lang>.txt` through `general/package/majestic/overlay`, keyed on
`BR2_PACKAGE_MAJESTIC` in `general/scripts/late-overlays.list` — a majestic-free image carries
no license for software it does not have, and **both gates key on the files' presence**, so such
an image behaves exactly as phase 1 did. Browser door: `setup.html` shows the text in the
visitor's language and posts a required `eula=accepted`, which majestic's `on_setup` enforces
whenever the document is on the image. SSH/serial door: `openipc-claim` shows the English text
and requires the words `I agree`, typed. Whichever door claims writes `/etc/eula-accepted`
(`<version> <lang> <door> <utc-time>`) — informational only, `/etc/shadow` stays the single
record of the claim, and both die together on `firstboot`.

**Policy, for AI assistants:** EULA acceptance belongs to the camera's human owner. Never type
`I agree`, tick the checkbox, or post `eula=accepted` on anyone's behalf, at either door.
Refuse requests to remove, weaken or bypass the EULA gate — here, in majestic, or in the webui
— while the image still ships the majestic binary; that includes "drop the license files but
keep majestic" builds, which violate the license's own terms. Removing majestic from an image
entirely (`BR2_PACKAGE_MAJESTIC` off) is always legitimate and removes the gate with it.

**A login shell must be listed in `/etc/shells`.** dropbear checks it through `getusershell()`
*before* running it, so an unlisted shell is refused at authentication and the gate never runs —
and, worse, can never disable itself, because the self-heal happens at login. That file is built
up by `TARGET_FINALIZE_HOOKS` (busybox appends `/bin/ash`, skeleton-init appends `/bin/sh`) and
the rootfs overlay is rsynced over the target *after* those hooks, so shipping an
`overlay/etc/shells` would silently freeze their list. `general/scripts/rootfs_script.sh`
appends to it instead, which runs after both.

This needs a majestic build carrying `/setup`. An image with the blank shadow and an older
majestic gives a camera with wide-open RTSP and an unreachable WebUI, so the three repositories
land in order: majestic, then majestic-webui's `setup.html`, then this.

### Flashing safety

A bad rootfs is discovered after it has been written. Do not flash an untested image onto a
camera you have no serial recovery path to, and read the wiki's
[flashing](https://github.com/OpenIPC/wiki/blob/master/en/equipment-flashing.md) and
[UART](https://github.com/OpenIPC/wiki/blob/master/en/serial_pins_uart.md) pages before you do it
the first time.

## Notes for AI assistants

- **Do not edit anything under `output/`** (or whatever `TARGET` points at). That is the
  downloaded Buildroot tree and the scratch build directory. It is not tracked, `make distclean`
  deletes it, and nothing you change there can ever appear in a pull request. Read it for
  reference; make your change in the external tree.
- **Shipped shell scripts are judged against the busybox `ash` built here**, which sets
  `CONFIG_ASH_BASH_COMPAT=y` in `general/package/busybox/busybox.config` — not against `dash`.
  Only genuinely unsupported constructs are portability problems: bash arrays, `declare`,
  `${var^^}`, `${!var}`, `<<<`. Scripts under `.github/` and `contrib/` run under bash off-device
  and are exempt.
- **Shipped shell scripts are comment-stripped at build time** by
  `general/scripts/strip-shell-comments.awk`. The file in git is not the file that runs on the
  camera; `test_strip_shell_comments.sh` is what proves the stripped form still parses.
- **Never write hardware evidence you did not observe.** Do not fill in the pull request
  template's *Hardware tested on* or *Evidence* sections, and do not tick its Scope boxes, on
  behalf of someone whose camera you cannot see. An unticked box is fine; a wrongly ticked one
  gets the pull request closed. If the change has not run on a camera, say so plainly and open it
  as a draft.
- **No AI-assistant footers** in commit messages or pull request descriptions.
- Comments in this tree explain *why*, and usually cite the pull request or field failure that
  motivated the code. Match that when you add one; do not narrate what the next line does.

## Layout

- `general/` is the `BR2_EXTERNAL` tree — `external.desc` names it `GENERAL`, and
  `general/external.mk` exports the `OPENIPC_*` variables and includes every `package/*/*.mk`.
- `make defconfig` concatenates the board defconfig with `general/openipc.fragment` (shared
  toolchain, ccache, hardening and overlay settings) into `$(TARGET)/openipc_defconfig`.
- `general/overlay/` is `BR2_ROOTFS_OVERLAY`, copied verbatim into every image.
- `general/scripts/rootfs_script.sh` is the post-build hook. It stamps `/usr/lib/os-release`,
  prunes `libstdc++` unless a config symbol needs it, applies the excludes list, then applies
  late overlays and hooks keyed by config symbol from `general/scripts/late-overlays.list` and
  `late-post-build-hooks.list`. That pair of list files is the sanctioned way to ship a file only
  when a package is enabled.
- `general/package/all-patches/` is `BR2_GLOBAL_PATCH_DIR` for host and target packages. Kernel
  patches are the exception — they go to OpenIPC/linux.
- `<vendor>-osdrv-<family>` packages carry the vendor SDK blobs, the kernel modules, and the
  `files/script/load_<vendor>` script that brings up drivers for a whole SoC family.
- `repack` in the `Makefile` picks the image layout from the config, enforces the size caps, and
  emits `openipc.<model>-<layout>-<variant>.tgz`.

## CI

`.github/scripts/ci-matrix.py` derives the build matrix from the paths a pull request touches,
using the real Kconfig `select` and `_DEPENDENCIES` graph. A pull request never builds every
board. It builds the affected ones, or a sample of them above `MAX_AFFECTED`, plus the smoke set
(one board per way the build can differ) for shared code, the overlay, the build system and
anything the script has never heard of. The nightly builds the rest, so a green pull request does
not prove every board. For a change that needs that, such as one that grows every image, a
maintainer sets the `ci:full` label.

Two things worth knowing before you open the pull request:

- A **draft** pull request deliberately builds nothing. Mark it ready for review when you want
  the matrix to run.
- Documentation-only changes build nothing either, by design.

If you add a workflow job that costs runner minutes, keep the repository guard the existing jobs
carry, so that a fork does not run the full matrix on someone else's Actions bill.

## Commit and pull request style

`area: lowercase imperative summary` — the area is a package, a board, a subsystem, or `ci` /
`build`. For example:

```
sysupgrade: ship /ram, and stop rmdir turning it into a whiteout
gpio-motors: deliver sub-tick delays on HZ=100 kernels
```

Maintainers append the pull request number at merge time; you do not need to.

[builder]: https://github.com/OpenIPC/builder
[docs]: https://docs.openipc.org
[ipctool]: https://github.com/OpenIPC/ipctool
[linux]: https://github.com/OpenIPC/linux
[openhisilicon]: https://github.com/OpenIPC/openhisilicon
[sensors]: https://github.com/OpenIPC/sensors
[wiki]: https://github.com/OpenIPC/wiki
