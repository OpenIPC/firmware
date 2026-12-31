# OpenIPC generic eMMC layout

OpenIPC uses GPT partition names (PARTNAME) as the contract, independent of
the SoC:

| PARTNAME | Role |
|---|---|
| `uboot_a` / `uboot_b` | bootloader slots (platform managed) |
| `misc` | A/B slot metadata (`slot-misc` backend) |
| `boot_a` / `boot_b` | boot images (Android boot, FIT or uImage) |
| `system_a` / `system_b` | ext4 rootfs images |
| `factory` (or stock `param`) | MAC, serial and calibration data; never updated |
| `overlay` | ext4 settings upper layer (overlayfs), shared by both slots |
| `data` | recordings and user data |

At boot `init` finds the partition with `PARTNAME=overlay`, mounts it and
overlays the rootfs with `/overlay/root` as upperdir. Settings therefore
survive A/B upgrades exactly as on NAND/NOR; `sysupgrade -n` writes
`/overlay/.factory-reset` and the next boot clears the upper layer before
mounting it. Sysupgrade writes only the inactive `boot_*`/`system_*` pair and
switches the slot through `/usr/sbin/slot-misc`; it refuses to update an eMMC
layout without the overlay partition.

The package manifest `emmc.manifest` declares the roles:

```
FORMAT=1
BOOT_TYPE=android|fit|uimage
ROOTFS_TYPE=ext4
BOOT_IMAGE=...
ROOTFS_IMAGE=...
SLOT_BACKEND=...
```

## Provisioning / migration

`general/scripts/emmc-layout.py` rewrites GPT on a host (block device or image
file); it never runs from sysupgrade.

Migrate an existing stock GPT by replacing only the vendor scratch partitions
(`var` and `update` by default) with `overlay` + `data`; all other partitions,
including `param`/`factory` and `userdata`, are preserved byte-for-byte:

```
general/scripts/emmc-layout.py migrate --device /dev/sdX --apply
mkfs.ext4 -F -L openipc-overlay /dev/disk/by-partlabel/overlay
mkfs.ext4 -F -L openipc-data    /dev/disk/by-partlabel/data
```

Use `--remove-labels` for other vendor scratch partition names. For a live
OpenIPC camera over SSH, without UART, use `emmc-migrate` (staged over reboot,
preserves the active slot and `userdata`, copies settings into overlay, then
writes the new image to the inactive slot); see the wiki page.

Create a complete standard layout on a blank device:

```
general/scripts/emmc-layout.py create --device /dev/sdX --size-mib 8192 --apply
```

Back up the GPT before running either command; repartitioning is destructive
to the removed partitions.

## UART-less migration from a running OpenIPC camera (SSH only)

`/usr/sbin/emmc-migrate` is designed for a camera with no UART and no physical
access: every persistent step leaves the old active slot and its network
settings bootable and reachable over SSH. It is staged across one reboot so
no live partition-table rescan is needed:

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

# Optional dry run (validates package, shows the GPT plan):
sh /root/emmc-migrate/emmc-migrate --archive /root/emmc-migrate/fw.tgz

# Stage 1: GPT tail only; replaces var/update with overlay/data, keeps all
# other partitions (including userdata) and reboots into the old system.
sh /root/emmc-migrate/emmc-migrate --archive /root/emmc-migrate/fw.tgz --yes --reboot
# SSH disconnects; reconnect to the SAME address (old settings unchanged).

# Stage 2: formats overlay/data, copies user settings into the overlay upper
# layer, writes/verifies the new image into the inactive A/B slot, switches
# slot and reboots.
sh /root/emmc-migrate/emmc-migrate --yes --reboot
```

After the second reboot the new image boots with the overlay mounted and the
old settings/network intact. Verify over SSH:

```sh
cat /etc/os-release
/usr/sbin/slot-misc show
mount | grep ' /overlay '
ls /overlay/root/etc
```

If the new slot does not boot, U-Boot exhausts its tries and returns to the
untouched old slot; the old rootfs, kernel, settings and `/root/emmc-migrate`
are still there, so the camera comes back over SSH without UART. `userdata`
keeps its partition label and ordinal (p11 on the stock RV1109 layout); note
that after migration tools should refer to it by `PARTLABEL=userdata` rather
than hard-coded device numbers.

Back up `misc` and any partition you care about before starting; migration
preserves `userdata` and all other partitions except the explicitly removed
scratch labels (`var`, `update` by default).
