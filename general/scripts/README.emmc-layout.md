# OpenIPC generic eMMC layout

OpenIPC identifies eMMC partitions by their GPT partition names (`PARTNAME`).
This contract does not depend on the SoC.

| PARTNAME | Role |
|---|---|
| `uboot_a` / `uboot_b` | Bootloader slots. The platform controls these slots. |
| `misc` | A/B slot data. `/usr/sbin/slot-misc` reads and writes Rockchip AvbABData in this partition. |
| `boot_a` / `boot_b` | Boot images. The image format can be Android boot, FIT, or uImage. |
| `system_a` / `system_b` | ext4 rootfs images. |
| `factory` (or stock `param`) | MAC address, serial number, and calibration data. The system does not update this partition. |
| `overlay` | ext4 partition for settings. It is the upper layer for overlayfs. Both slots use it. |
| `data` | ext4 partition that the migration tool creates and formats. `init` and `sysupgrade` do not mount it. Mount it with `PARTLABEL=data` to use it for recordings. |

## Boot sequence

At boot, `/init` must be PID 1. The bootloader command line or the kernel
`CONFIG_CMDLINE` must contain `init=/init`. The rv1126 generic configuration
contains this parameter.

`init` finds the partition with `PARTNAME=overlay` and mounts it. It then
starts the rootfs overlay. It uses `/overlay/root` as `upperdir` and
`/overlay/work` as `workdir`. Old `overlayfs` kernels use `/overlay/root` as
`upperdir` and do not use a work directory. Settings survive A/B upgrades in
the same way as on NAND or NOR flash.

`sysupgrade -n` writes `/overlay/.factory-reset`. At the next boot, `init`
deletes the upper layer before it mounts the overlay.

`sysupgrade` writes only the inactive `boot_*`/`system_*` pair. It selects the
new slot with `/usr/sbin/slot-misc`. It refuses an update when `/overlay` is
not mounted. It checks `/proc/mounts` and does not only check that the
partition exists.

## Package manifest

`emmc.manifest` defines the image roles in the package.

```
BOOT_TYPE=android|fit|uimage
BOOT_IMAGE=...
ROOTFS_IMAGE=...
```

`sysupgrade` and `emmc-migrate` read only `BOOT_TYPE`, `BOOT_IMAGE`, and
`ROOTFS_IMAGE`. The `FORMAT`, `ROOTFS_TYPE`, and `SLOT_BACKEND` lines are for
information only.

The only slot backend is Rockchip AvbABData in the `misc` partition at offset
2048. `/usr/sbin/slot-misc` implements this backend.

Images built with `post-image-emmc` contain `emmc-migrate`, `slot-misc`, and
`S99slotmark`. Other images do not contain these files.

The rv1126/rv1109 eMMC post-image script creates the manifest. The rk35xx raw
eMMC package (`fitImage` and `rootfs.ext4`) has no GPT A/B roles and no
manifest. This package is not a target for this migration path. `sysupgrade`
uses the legacy image names for this package. `emmc-migrate` requires a
manifest.

## Migrate a running OpenIPC camera over SSH

`/usr/sbin/emmc-migrate` runs in the BusyBox environment of an old OpenIPC
image. It is for cameras that you can access only over SSH.

Each persistent step keeps the old active slot and its network settings
bootable and accessible over SSH. The tool uses one reboot to let the kernel
read the new partition table. It does not use a live partition table rescan.

Prerequisites on the old image (stage 2 runs on the old image):

- You must have root SSH access and a stable power supply.
- You must have a new eMMC package with `emmc.manifest` and
  `emmc.manifest.md5sum`. Example: `openipc.<soc>-emmc-<variant>.tgz`. The
  images have the `.<soc>` suffix and each image has a `*.md5sum` file.
- The old image must have these tools: `sh`, BusyBox `awk` with GNU bit
  functions (`and`, `xor`, `rshift`), `xxd`, `od`, `tar`, `md5sum`, `blkid`,
  and `e2fsprogs` (`mkfs.ext4`). Run `awk 'BEGIN{print and(1,1)}'`. The
  command must print `1`.
- `/root` must have free space for the package archive and for the unpacked
  `rootfs.ext4` and boot images. A dry run also copies the archive to
  `/root/emmc-migrate/fw.tgz` and unpacks it to `/root/emmc-migrate/pkg`.
- The current slot must have `successful=1` in `misc`. Run
  `/usr/sbin/slot-misc show` to check it.
- The kernel command line must contain one of these parameters:
  `androidboot.slot_suffix=`, `openipc.slot_suffix=`, `root=/dev/...`, or
  `root=PARTUUID=`.
- `slot-misc` must be in the same directory as the tool or at
  `/usr/sbin/slot-misc`.
- The new image must contain `/usr/sbin/slot-misc` and
  `/etc/init.d/S99slotmark`. Without these files, the new slot is not marked
  successful and U-Boot rolls back after seven tries. The kernel or bootloader
  command line of the new image must contain `init=/init`.

```sh
# On the camera, over SSH:
# The old OpenIPC image must have curl.
mkdir -p /root/emmc-migrate
curl -fsSL https://raw.githubusercontent.com/OpenIPC/firmware/master/general/overlay/usr/sbin/emmc-migrate \
  -o /root/emmc-migrate/emmc-migrate
curl -fsSL https://raw.githubusercontent.com/OpenIPC/firmware/master/general/overlay/usr/sbin/slot-misc \
  -o /root/emmc-migrate/slot-misc
chmod +x /root/emmc-migrate/emmc-migrate /root/emmc-migrate/slot-misc

# Put the new eMMC package in the same directory.
# Example:
#   curl -fL <emmc package url> -o /root/emmc-migrate/fw.tgz

# Optional dry run. It validates the package and shows the GPT changes.
# It also copies and unpacks the package to /root/emmc-migrate.
sh /root/emmc-migrate/emmc-migrate --archive /root/emmc-migrate/fw.tgz

# Stage 1: change only the GPT tail.
# It removes var and update (--remove-labels). It creates overlay (256 MiB,
# --overlay-mib) and data in the largest free area.
# It keeps all other partitions. This includes userdata and its p11 index
# on the stock RV1109 layout.
# The camera reboots into the old system. The kernel then reads the new
# partition table. The tool does not use a live rescan.
sh /root/emmc-migrate/emmc-migrate --archive /root/emmc-migrate/fw.tgz --yes --reboot
# SSH disconnects. Connect again to the same address. The old settings do not change.

# Stage 2: format overlay and data. It does not format partitions that already
# have the openipc-overlay or openipc-data label. Unmount both partitions
# before this step.
# It copies user settings to the overlay upper layer. It marks the inactive
# slot as not bootable, writes and verifies the new image in that slot,
# selects the new slot, and reboots.
sh /root/emmc-migrate/emmc-migrate --yes --reboot
```

Before stage 1 replaces the primary GPT, it validates the header and entry
CRC of the old primary GPT. It saves the old primary and backup regions to
`/root/emmc-migrate/gpt-old.head` and `gpt-old.tail`. Stage 2 copies these
files to `/overlay/.gpt-old.head` and `.gpt-old.tail`. A resumed stage 2 also
copies them if they are absent.

Stage 1 writes the backup GPT first. Then it writes the primary entries and
header. It syncs and verifies the new primary header and entries by readback.

Supported geometry: 512-byte sectors, 128 entries of 128 bytes, entries at
LBA 2, and usable range 34..(total-34).

After the second reboot, the new image boots with the mounted overlay and the
copied settings and network configuration. Run these commands over SSH to
verify the system:

```sh
cat /etc/os-release
/usr/sbin/slot-misc show
mount | grep ' /overlay '
ls /overlay/root/etc
```

`S99slotmark` marks the running slot successful after the same majestic
health period as `S99bootok`. It does 8 checks with a 2-second interval.
Images without `majestic` also complete this period. It runs for
`androidboot.slot_suffix`, `openipc.slot_suffix`, `root=/dev/...`, or
`root=PARTUUID=` boots when `slot-misc` is installed. When a block partition
with `PARTNAME=overlay` exists, `S99slotmark` also requires that partition at
`/overlay` with the `.openipc-overlay` marker. A failed overlay mount then
keeps the U-Boot rollback available. `sysupgrade` also refuses to write when
the running slot does not have `successful=1` in `misc`. Thus it does not
invalidate the other slot before the current boot passes the health check.

### Failure and rollback

If the new slot does not boot, U-Boot decreases its try counter and returns
to the old slot. This function requires the bootloader to support the Rockchip
AvbABData record in `misc`, the old slot to have `successful=1` (stage 1
checks this), and the bootargs to select the slots. The old rootfs, kernel,
settings, and `/root/emmc-migrate` stay intact. The camera is then accessible
over SSH again.

U-Boot behavior can be different on each board. It is not verified on all
devices. If the overlay does not mount in the new image, the camera can boot
with default settings and lose its old IP address. Keep stable power and
access to the device during the first migration.

`userdata` keeps its partition label and GPT index on the stock RV1109 layout.
After migration, use `PARTLABEL=userdata` and do not use hard-coded partition
numbers.

Before you start, back up `misc` and each partition that is important to you.
The migration keeps `userdata` and all other partitions. It removes only the
scratch labels in `--remove-labels` (`var` and `update` by default).

`init` and `sysupgrade` do not mount `data`. Mount it manually to use it for
recordings.
