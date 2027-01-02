# OpenIPC generic eMMC layout

OpenIPC uses GPT partition names (`PARTNAME`) as the contract, independent of
the SoC:

| PARTNAME | Role |
|---|---|
| `uboot_a` / `uboot_b` | bootloader slots (platform managed) |
| `misc` | A/B slot metadata (`slot-misc`, Rockchip AvbABData backend) |
| `boot_a` / `boot_b` | boot images (Android boot, FIT or uImage) |
| `system_a` / `system_b` | ext4 rootfs images |
| `factory` (or stock `param`) | MAC, serial and calibration data; never updated |
| `overlay` | ext4 settings upper layer (overlayfs), shared by both slots |
| `data` | ext4 partition created/formatted by migration; `init` and `sysupgrade` do **not** mount it — mount it yourself by `PARTLABEL=data` if you want recordings there |

At boot `/init` must be PID 1: the bootloader command line or kernel
`CONFIG_CMDLINE` has to pass `init=/init` (the rv1126 generic config does).
`init` finds the `PARTNAME=overlay` partition, mounts it and overlays
the rootfs with `/overlay/root` as upperdir (and `/overlay/work` as workdir on
kernels that provide `overlay`; older `overlayfs` uses `upperdir=/overlay/root`
without workdir). Settings therefore survive A/B upgrades exactly as on
NAND/NOR; `sysupgrade -n` writes `/overlay/.factory-reset` and the next boot
clears the upper layer before mounting it. Sysupgrade writes only the inactive
`boot_*`/`system_*` pair and switches the slot through `/usr/sbin/slot-misc`.
It refuses to update when `/overlay` is **not mounted** (checked in
`/proc/mounts`), not merely when the partition is absent.

## Package manifest

`emmc.manifest` declares the image roles inside the package:

```
BOOT_TYPE=android|fit|uimage
BOOT_IMAGE=...
ROOTFS_IMAGE=...
```

Only these three fields are read by `sysupgrade` and `emmc-migrate`; any
`FORMAT`, `ROOTFS_TYPE` and `SLOT_BACKEND` lines are documentation only. The
only slot backend currently implemented is Rockchip AvbABData in `misc`
offset 2048 (`/usr/sbin/slot-misc`). The eMMC-only helpers (`emmc-migrate`,
`slot-misc`, `S99slotmark`) are installed only in images built with
`post-image-emmc`; other images drop them in the rootfs post-build script.
Today the manifest is emitted by the
rv1126/rv1109 eMMC post-image script; the rk35xx raw eMMC package
(`fitImage` + `rootfs.ext4`, no GPT A/B roles) has no manifest and is not an
A/B target for this migration path (`sysupgrade` falls back to the legacy
image names; `emmc-migrate` requires the manifest).

## UART-less migration from a running OpenIPC camera (SSH only)

`/usr/sbin/emmc-migrate` is written for the BusyBox environment of an old
OpenIPC image and designed for a camera with no UART and no physical access.
Every persistent step leaves the old active slot and its network settings
bootable and reachable over SSH. It is staged across one reboot so no live
partition-table rescan is needed.

Prerequisites on the **old** image (stage 2 runs there as well):

- root SSH access, stable power, and a new eMMC package with `emmc.manifest`
  and `emmc.manifest.md5sum` (e.g. `openipc.<soc>-emmc-<variant>.tgz`, images
  suffixed `.<soc>` with per-image `*.md5sum` files);
- shell tools: `sh`, BusyBox `awk` with GNU bit functions (`and/xor/rshift` —
  test `awk 'BEGIN{print and(1,1)}'` prints `1`), `xxd`, `od`, `tar`,
  `md5sum`, `blkid`, and `e2fsprogs` (`mkfs.ext4`);
- enough free space in `/root` for the package archive plus its unpacked
  `rootfs.ext4` and `boot` images (even a dry run copies the archive to
  `/root/emmc-migrate/fw.tgz` and unpacks it to `/root/emmc-migrate/pkg`);
- the current slot must be `successful=1` in `misc`
  (`/usr/sbin/slot-misc show`), and bootargs must carry
  `androidboot.slot_suffix=`/`openipc.slot_suffix=`, `root=/dev/...` or
  `root=PARTUUID=`;
- `slot-misc` beside the tool or at `/usr/sbin/slot-misc`;
- the new image must contain `/usr/sbin/slot-misc` and
  `/etc/init.d/S99slotmark` (or the new slot will never be marked successful
  and U-Boot will roll back after its seven tries), and its kernel/bootloader
  command line must include `init=/init` so the overlay setup in `/init` runs.

```sh
# On the camera, over SSH (old OpenIPC image with curl):
mkdir -p /root/emmc-migrate
curl -fsSL https://raw.githubusercontent.com/OpenIPC/firmware/master/general/overlay/usr/sbin/emmc-migrate \
  -o /root/emmc-migrate/emmc-migrate
curl -fsSL https://raw.githubusercontent.com/OpenIPC/firmware/master/general/overlay/usr/sbin/slot-misc \
  -o /root/emmc-migrate/slot-misc
chmod +x /root/emmc-migrate/emmc-migrate /root/emmc-migrate/slot-misc

# Put the new eMMC package beside them, e.g. download it with curl:
#   curl -fL <emmc package url> -o /root/emmc-migrate/fw.tgz

# Optional dry run (validates package, shows the GPT plan; note it already
# copies/unpacks the package into /root/emmc-migrate):
sh /root/emmc-migrate/emmc-migrate --archive /root/emmc-migrate/fw.tgz

# Stage 1: GPT tail only; removes var/update (--remove-labels) and creates
# overlay (256 MiB, --overlay-mib) + data in the largest free gap (normally
# the freed var+update area). All other partitions, including userdata and its
# p11 index on the stock RV1109 layout, are preserved. Reboots into the old
# system so the kernel reads the new table; no live rescan is used.
sh /root/emmc-migrate/emmc-migrate --archive /root/emmc-migrate/fw.tgz --yes --reboot
# SSH disconnects; reconnect to the SAME address (old settings unchanged).

# Stage 2: formats overlay/data (unless already carrying our openipc-overlay /
# openipc-data labels from a previous attempt; both must be unmounted),
# copies user settings into the overlay upper layer, invalidates the inactive
# slot record, writes/verifies the new image into that slot, switches slot and
# reboots.
sh /root/emmc-migrate/emmc-migrate --yes --reboot
```

Before replacing the primary GPT, stage 1 validates the header and entry CRC
of the old primary GPT and saves the old primary/backup regions to
`/root/emmc-migrate/gpt-old.head` and `gpt-old.tail`; during stage 2 they are
copied to `/overlay/.gpt-old.head` and `.gpt-old.tail` (also on a resumed
attempt if missing). It writes the backup
GPT first, then primary entries/header, syncs and verifies the new primary
header/entries by readback. Supported geometry is standard 512-byte sectors,
128 entries of 128 bytes, entries LBA 2, usable range 34..(total-34).

After the second reboot the new image boots with the overlay mounted and the
old settings/network copied into it. Verify over SSH:

```sh
cat /etc/os-release
/usr/sbin/slot-misc show
mount | grep ' /overlay '
ls /overlay/root/etc
```

`S99slotmark` marks the running slot successful only after the same sustained
majestic-health window as `S99bootok` (8 checks spaced 2 seconds; images
without `majestic` still wait out that window); it runs for
`androidboot.slot_suffix`, `openipc.slot_suffix`, `root=/dev/...` or
`root=PARTUUID=` boots when `slot-misc` is installed. When a
`PARTNAME=overlay` block partition
exists, it also requires that partition to be mounted at `/overlay` with the
`.openipc-overlay` marker before marking the slot successful, so a failed
overlay mount leaves U-Boot's rollback intact. `sysupgrade` likewise refuses
to write unless the running slot is already `successful=1` in `misc`, so it
never invalidates the other slot before the current boot has passed its
health check.

### Failure and rollback

If the new slot fails to boot, U-Boot decrements its tries and returns to the
untouched old slot — provided the bootloader implements the Rockchip
AvbABData slot record in `misc`, the old slot was `successful=1` (checked by
stage 1), and the bootargs select slots. The old rootfs, kernel, settings and
`/root/emmc-migrate` remain intact, so the camera comes back over SSH without
UART. U-Boot behaviour itself is board-specific and has not been verified for
every device; if the overlay fails to mount in the new image, the camera may
boot with defaults and lose its old IP, so keep stable power/access to the
device during the first migration.

`userdata` keeps its partition label and GPT index on the stock RV1109 layout;
after migration, refer to it by `PARTLABEL=userdata` rather than hard-coded
numbers. Back up `misc` and any partition you care about before starting;
migration preserves `userdata` and all other partitions except the explicitly
removed scratch labels (`var`, `update` by default). `init`/`sysupgrade` do
not mount `data`; mount it manually if you use it for recordings.
