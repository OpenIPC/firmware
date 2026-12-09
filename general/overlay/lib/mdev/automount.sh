#!/bin/sh

destdir=/mnt
sysblock=/sys/block
meminfo=/proc/meminfo
minfree=/proc/sys/vm/min_free_kbytes
mountinfo=/proc/self/mountinfo
filesystems=/proc/filesystems
moddir=/lib/modules
devdir=/dev
logsock=/dev/log
kmsg=/dev/kmsg
# How long the read-only pass may take before the card is mounted unchecked.
# The reporter's 128 GiB exFAT card took under a second (#3140).
check_secs=60

# Is this device what the camera is running from?
#
# SD-rooted cameras exist in this tree -- /init and sysupgrade both decide
# whether the rootfs is on flash by testing the kernel command line for
# root=...mmcblk -- and on one of those this helper would be unmounting the
# filesystem it is running out of. The command line is checked as well as the
# mount table because the kernel reports the root device as /dev/root, under
# which name no rule here would recognise it.
backs_root() {
	grep -qs "^/dev/$1 / " /proc/mounts && return 0
	grep -qs "^/dev/$1 /rom " /proc/mounts && return 0

	for word in $(cat /proc/cmdline 2>/dev/null); do
		case "${word}" in
			root=/dev/$1 | root=$1) return 0 ;;
		esac
	done

	return 1
}

# $2 is "gone" when the medium has left the slot.
#
# That distinction decides what to do about a umount the kernel refuses. On an
# add the device is still there and a plain refusal is right: something is using
# it, and taking it away underneath that user is worse than not mounting.
#
# On a REMOVE there is nothing left to protect -- the card is out of the slot,
# every write to it is already failing -- and refusing to let go is actively
# destructive. A plain umount returns EBUSY for as long as anything holds a file
# open, which for a recording camera is the whole time, so the mount survives
# the card that backed it. The next card to arrive then finds its own name still
# in /proc/mounts, takes the "already mounted, leave it alone" exit below, and
# is never mounted at all -- silently, because mdev is spawned through
# /proc/sys/kernel/hotplug with its descriptors on /dev/null. One pulled card
# and the slot is dead until somebody reboots.
#
# So a removal detaches. The mount leaves the namespace at once and the name is
# free for the next card; the filesystem itself is cleaned up when the last
# holder lets go, and that holder is meanwhile getting the EIO it should be
# getting from a card that is not there.
my_umount() {
	if backs_root "$1"; then
		logger -s -p daemon.err -t automount \
			"refusing to unmount /dev/$1: the camera is running from it"
		return
	fi

	if grep -qs "^/dev/$1 " /proc/mounts; then
		if ! umount "${destdir}/$1" 2>/dev/null; then
			if [ "$2" != gone ]; then
				logger -s -p daemon.warn -t automount \
					"/dev/$1 is in use and was left mounted"
				return
			fi

			logger -s -p daemon.warn -t automount \
				"/dev/$1 was removed while in use; detaching ${destdir}/$1"
			umount -l "${destdir}/$1" 2>/dev/null
		fi
	fi

	# A mountpoint that will not go away is not tidiness. Anything written to
	# the path while nothing was mounted there lands on the rootfs overlay, and
	# it is then in the way of the next card -- which mounts over it, leaving
	# the stray files taking up flash where nobody will look for them.
	if [ -d "${destdir}/$1" ] && ! rmdir "${destdir}/$1" 2>/dev/null; then
		logger -s -p daemon.warn -t automount \
			"${destdir}/$1 could not be removed; something has written into it"
	fi
}

# What a removable medium is allowed to be mounted as.
#
# Named, rather than left to `mount -t auto`. Auto walks /proc/filesystems in
# order, and on these kernels it reaches yaffs and yaffs2 -- raw-NAND
# filesystems, with no business on a block device -- before it reaches vfat.
# yaffs2 does not decline: it accepts the device, the card mounts as garbage,
# and the kernel oopses. Twice on a hi3516av300 here, once in yaffs_update_oh()
# on the first write into such a mount, and once at mount time on a partition
# whose filesystem could not be identified:
#
#   yaffs: yaffs: Attempting MTD mount of 179.1,"mmcblk0p1"
#   Internal error: Oops: 805 [#1] SMP ARM
#
# It is not size-dependent in any way that could be relied on -- the same image
# mounted vfat on one loop device and yaffs2 on another -- and the card most
# likely to reach it is the one this whole change is about, since a damaged
# partition table is exactly what makes vfat decline and auto keep walking.
#
# The list is every block filesystem any board config in this tree enables:
# VFAT everywhere except the `neo` variants, which carry no block filesystem at
# all and so could never mount a card under any name, then ext4/3/2, f2fs,
# exfat, ntfs, iso9660, udf and msdos. No camera loses a card it could mount
# before. What it leaves out is the raw-flash and image filesystems that were
# never candidates for removable media: yaffs, yaffs2, jffs2, ubifs, squashfs.
#
# xfs joins them because the sentence above describes how the list was meant to
# be derived rather than how it came out: hi3519dv500 has carried
# CONFIG_XFS_FS=y since it was added, three months before the list landed in
# #2413, so a whole-disk xfs card has been refused on that board ever since.
#
# Derive this, do not reach for it. Both halves of the derivation are load
# bearing -- every CONFIG_*_FS symbol, over every board config that can see a
# removable block device at all, which is MMC or USB storage because mdev.conf
# routes sd[a-z] here as well as mmcblk:
#
#   for f in $(grep -rlE '^CONFIG_(MMC|USB_STORAGE)=[ym]' br-ext-chip-*/board/)
#   do grep -oE '^CONFIG_[A-Z0-9_]+_FS=[ym]' "$f"; done | sort -u
#
# Shortlisting the symbols by hand is how xfs went missing. Dropping the scope
# is how a filesystem looks missing when it is not: gfs2 is enabled in this
# tree, on a board with neither an SD slot nor USB storage, where nothing can
# ever reach this script.
disk_fstypes="vfat exfat ext4 ext3 ext2 f2fs xfs msdos ntfs iso9660 udf"

# $3 bytes at offset $2 of $1, as a little-endian unsigned number.
le() {
	od -An -tu1 -j "$2" -N "$3" "$1" 2>/dev/null |
		awk '{ for (i = NF; i >= 1; i--) v = v * 256 + $i } END { printf "%.0f\n", v }'
}

text() {
	dd if="$1" bs=1 skip="$2" count="$3" 2>/dev/null
}

# What a checker may use, in KB, or nothing when that cannot be told. 3.14
# added MemAvailable; on the 3.x kernels in this tree it is estimated the way
# sysupgrade's mem_available_estimate() does, with si_mem_available()'s
# arithmetic. Free plus Cached would count tmpfs, which reclaim cannot have.
avail_kb() {
	awk -v minfree="$(cat "${minfree}" 2>/dev/null)" '
		/^MemAvailable:/ { a = $2 }
		/^MemFree:/ { free = $2; n++ }
		/^(Active|Inactive)\(file\):/ { pc += $2; n++ }
		/^SReclaimable:/ { sl = $2; n++ }
		END {
			if (a != "") { print a; exit }
			if (n < 4 || minfree == "") exit
			wl = int(minfree * 5 / 4)
			v = free - wl
			h = int(pc / 2); v += pc - (h < wl ? h : wl)
			h = int(sl / 2); v += sl - (h < wl ? h : wl)
			print (v > 0 ? v : 0)
		}' "${meminfo}" 2>/dev/null
}

# Whether the running kernel can mount filesystem $1, now or once its module
# is loaded. Several DVR images ship exfatprogs without an exFAT driver; a card
# they cannot mount is not theirs to repair.
kernel_has() {
	grep -qw "$1" "${filesystems}" 2>/dev/null && return 0
	[ -n "$(find "${moddir}" -name "$1.ko*" 2>/dev/null | head -n 1)" ]
}

# Whether anything has block device $1 mounted, under any name. The add path
# asks /proc/mounts only about /dev/$1, which misses /dev/root and any other
# alias, and fsck.fat, unlike fsck.exfat, does not open the device O_EXCL.
# mountinfo carries the device number. An unreadable number counts as in use.
in_use() {
	backs_root "$1" && return 0
	majmin=
	read -r majmin 2>/dev/null < "${sysblock%/block}/class/block/$1/dev"
	[ -n "${majmin}" ] || return 0
	awk -v d="${majmin}" '$3 == d { f = 1 } END { exit !f }' "${mountinfo}" 2>/dev/null
}

# A checker's last lines and then "rc=<status>". Only the tail is held, so a
# repair reporting thousands of fixes costs no more memory than one reporting
# none. The checker volunteers as the OOM killer's first choice: one that does
# not fit is what dies, not majestic.
run_checker() {
	{
		(
			{ echo 1000 > /proc/self/oom_score_adj || echo 15 > /proc/self/oom_adj; } 2>/dev/null
			exec "$@" 2>&1
		)
		echo "rc=$?"
	} | awk '{ l[NR % 6] = $0 } END { for (i = NR - 5; i <= NR; i++) if (i > 0) print l[i % 6] }'
}

# What card_check says, to syslog or, before there is one, to the kernel's
# ring. 70 of the board kernels here name /sbin/mdev as their hotplug helper,
# so a card in the slot at power-on is checked and repaired from the kernel's
# own event before S01syslogd has started, and logger has nowhere to send the
# verdict. klogd carries what lands in the ring into syslog once it runs.
note() {
	if [ -S "${logsock}" ]; then
		logger -s -p "daemon.$1" -t "$2" "$3"
	else
		case "$1" in
			err) p=3 ;;
			warn) p=4 ;;
			notice) p=5 ;;
			*) p=6 ;;
		esac
		{ echo "<${p}>$2: $3" > "${kmsg}"; } 2>/dev/null
	fi
}

# The lines run_checker kept, under the checker's name.
checker_says() {
	printf '%s' "${out%rc=*}" | while IFS= read -r line; do
		note info "$1" "${line}"
	done
}

# A card that lost power while mounted is checked before it is mounted again.
#
# FAT has no journal. The kernel marks the boot sector dirty while the card is
# mounted read-write and clears the mark on a clean unmount, and on a camera the
# usual end of a mount is a power cut or a watchdog reset, so the mark is still
# there next time. vfat then only warns ("Volume was not properly unmounted")
# and mounts read-write anyway. The first broken cluster chain it meets flips
# the mount read-only, and majestic stops recording to it until a reboot,
# which mounts the same unrepaired card. #3140.
#
# Only a dirty card is checked; a clean one costs one sector read. Only with a
# checker the image already carries (dosfstools' fsck.fat, exfatprogs'
# fsck.exfat), for a filesystem the kernel can mount, on a device nothing has
# mounted. And only when it fits in RAM: fsck.fat holds about 8 bytes per
# cluster plus about 100 per file, about 37 MB for a 128 GiB FAT32 card at
# 32 KiB clusters holding a month of one-minute clips; fsck.exfat keeps three
# bitmaps of one bit per cluster, under 1 MB for the same card.
#
# The estimate cannot see the file count, so it only turns away what cannot
# fit. What decides is a read-only pass (-n) under a time limit: it allocates
# what the repair will and queues its fixes in memory where the repair writes
# them (-w), so it is the larger of the two, and killing it -- by the limit, or
# the OOM killer -- writes nothing. Only a pass that finished and found damage
# is followed by the repair, which is never interrupted.
card_check() {
	name=$1
	dev=${devdir}/${name}
	if [ "$(text "${dev}" 3 8)" = "EXFAT   " ]; then
		fs=exfat
		dirty=$(( $(le "${dev}" 106 2) & 2 ))
		need=$(( $(le "${dev}" 92 4) * 3 / 8192 + 2048 ))
		# fsck.exfat -n says 4, errors left, for damage it was not allowed
		# to fix.
		damaged=4
		set -- fsck.exfat -p
	else
		# 0xAA55, and the type label mkfs.fat, Windows and cameras all write.
		# fsck.fat repairs by writing, so a boot sector that only looks a bit
		# like FAT is left alone.
		[ "$(le "${dev}" 510 2)" = 43605 ] || return 0
		bps=$(le "${dev}" 11 2)
		spc=$(le "${dev}" 13 1)
		nfats=$(le "${dev}" 16 1)
		fatsz=$(le "${dev}" 22 2)
		if [ "${fatsz}" = 0 ]; then
			[ "$(text "${dev}" 82 5)" = FAT32 ] || return 0
			fatsz=$(le "${dev}" 36 4)
			dirty=$(le "${dev}" 65 1)
		else
			case "$(text "${dev}" 54 5)" in
				FAT12 | FAT16) ;;
				*) return 0 ;;
			esac
			dirty=$(le "${dev}" 37 1)
		fi
		case "${bps}" in
			512 | 1024 | 2048 | 4096) ;;
			*) return 0 ;;
		esac
		[ "${spc}" -gt 0 ] && [ "${nfats}" -gt 0 ] || return 0
		total=$(le "${dev}" 19 2)
		[ "${total}" != 0 ] || total=$(le "${dev}" 32 4)
		rootsec=$(( ($(le "${dev}" 17 2) * 32 + bps - 1) / bps ))
		clusters=$(( (total - $(le "${dev}" 14 2) - nfats * fatsz - rootsec) / spc ))
		fs=vfat
		dirty=$(( dirty & 1 ))
		need=$(( clusters / 128 + 4096 ))
		damaged=1
		set -- fsck.fat -a -w
	fi

	[ "${dirty}" != 0 ] || return 0

	say() { note "$1" automount "${dev} was not cleanly unmounted; $2"; }

	if ! command -v "$1" >/dev/null 2>&1; then
		say warn "this image has no $1 to check it"
		return 0
	fi
	if ! kernel_has "${fs}"; then
		say warn "this kernel cannot mount ${fs}, leaving it untouched"
		return 0
	fi
	if in_use "${name}"; then
		say warn "it is already in use, not checking it"
		return 0
	fi
	avail=$(avail_kb)
	if [ -z "${avail}" ]; then
		say warn "free memory cannot be told, mounting it unchecked"
		return 0
	fi
	if [ "${need}" -gt "${avail}" ]; then
		say warn "checking it needs ~${need} KB and ${avail} KB is available, mounting it unchecked"
		[ "${fs}" = vfat ] && note warn automount \
			"exFAT on the same card needs a fraction of that to check"
		return 0
	fi

	say notice "checking it with $1"
	out=$(run_checker timeout "${check_secs}" "$1" -n "${dev}")
	rc=${out##*rc=}
	case "${rc}" in
		0)
			note notice automount "${dev}: no errors"
			return 0
			;;
		"${damaged}") ;;
		*)
			checker_says "$1"
			note warn automount \
				"${dev}: the read-only check stopped (${rc}) within ${check_secs}s, mounting it unchecked"
			return 0
			;;
	esac

	out=$(run_checker "$@" "${dev}")
	rc=${out##*rc=}
	checker_says "$1"
	case "${rc}" in
		0 | 1) note notice automount "${dev}: repaired" ;;
		*) note err automount "${dev}: $1 exited ${rc}, mounting it as it is" ;;
	esac
}

my_mount() {
	card_check "$1"

	mkdir -p "${destdir}/$1" || exit 1

	# mount's own stderr goes nowhere. mdev is spawned through
	# /proc/sys/kernel/hotplug, so the helper runs with its descriptors on
	# /dev/null, and the reason a mount failed dies there. Catching it is what
	# makes the line below a diagnosis: a wiped partition table and a
	# filesystem this image has no driver for read identically otherwise, and
	# they need opposite things done about them. #2384.
	mounted=
	firsterr=
	for fstype in ${2:-auto}; do
		if err=$(mount -t "${fstype}" "/dev/$1" "${destdir}/$1" 2>&1); then
			mounted=yes
			break
		fi
		# The first refusal, not the last. The list is tried in order of what
		# a camera's card actually is, so vfat's answer is the diagnosis --
		# "invalid argument" means the filesystem is damaged, where the tail
		# of the list only ever reports the drivers this kernel was not built
		# with.
		[ -n "${firsterr}" ] || firsterr="${err}"
	done

	if [ -z "${mounted}" ]; then
		# A card that is present but holds nothing mountable used to be the
		# one failure with no trace at all: no kernel line, no syslog line,
		# and an operator looking at a camera that streams perfectly and
		# records nothing. It reads as a dead card, and twice it was not one.
		logger -s -p daemon.err -t automount \
			"cannot mount /dev/$1 as ${2:-auto}: ${firsterr:-reason not reported}"
		# failed to mount, clean up mountpoint
		rmdir "${destdir}/$1"
		exit 1
	fi

	# copy files from autoconfig folder
	[ -d "${destdir}/$1/autoconfig" ] && cp -afv ${destdir}/$1/autoconfig/* / | logger -s -p daemon.info -t autoconfig

	# execution of the specified commands one time
	[ -f "${destdir}/$1/autoconfig.sh" ] && (sh ${destdir}/$1/autoconfig.sh; rm -f ${destdir}/$1/autoconfig.sh) | logger -s -p daemon.info -t autoconfig

	# execution of the specified commands
	[ -f "${destdir}/$1/autostart.sh" ] && sh ${destdir}/$1/autostart.sh | logger -s -p daemon.info -t autostart
}

# Does this whole disk have partitions?
#
# Asked of the kernel rather than inferred from the device name: every
# partition carries a `partition` attribute whatever the naming scheme, so this
# needs no second copy of mdev.conf's mmcblkNpN / sdXN rules to be kept in step
# with it.
#
# Trustworthy at the moment it is asked, because the kernel suppresses a disk's
# own add event until after it has scanned for partitions -- so the partition
# directories are already in sysfs when mdev gets here. They are merely
# announced immediately afterwards, each bringing mdev back under its own name.
has_partitions() {
	for part in "${sysblock}/$1"/*/partition; do
		[ -f "${part}" ] && return 0
	done

	return 1
}

# Is there actually a medium in this device?
#
# The kernel skips the partition scan entirely when the capacity is zero, so
# "formatted with no partition table" and "card reader with no card in it" are
# the same emptiness in sysfs. Without this the empty ones would be mounted at,
# fail, and be reported as a fault on every boot -- a multi-LUN reader, or the
# mass-storage LUN a ZeroCD modem presents until usb_modeswitch flips it
# (etc/wireless/modem). Teaching an operator to ignore the line this script
# adds would cost more than the silence it was added to break.
has_medium() {
	# stderr is redirected before the input is, not after: redirections are
	# applied left to right, and the open is what fails.
	read -r sectors 2>/dev/null < "${sysblock}/$1/size" || return 1

	case "${sectors}" in
		'' | *[!0-9]*) return 1 ;;
	esac

	[ "${sectors}" != 0 ]
}

# One add or remove at a time per device. A card already in the slot at boot
# is announced twice -- by the kernel's own hotplug event and by mdev -s -- and
# two copies of this script ran side by side on the same partition (#3158).
# Two repairs at once would each write a FAT the other is reading. The lock is
# taken on the device node, the one writable thing that exists this early, and
# is advisory, so fsck and mount never see it. `command` keeps a node that has
# already gone from killing the shell the way a failed `exec` redirection does;
# with nothing to lock, there is nothing left to repair either.
lock_device() {
	{ command exec 9< "${devdir}/$1"; } 2>/dev/null && flock 9
}

case "${ACTION}" in
	add|"")
		# An empty name collapses every path below onto its parent: mkdir -p
		# /mnt/, mount /dev/, and finally rmdir /mnt -- which on an overlay
		# root does not simply fail, it records a whiteout over the /mnt the
		# squashfs provides. The tree has been here before: "sysupgrade: ship
		# /ram, and stop rmdir turning it into a whiteout".
		[ -n "${MDEV}" ] || exit 0

		lock_device "${MDEV}"

		# Whatever this name had mounted goes first, before the guard below
		# can decide the device is no longer ours to hold. A disk mounted
		# whole and since partitioned would otherwise stay mounted over the
		# very sectors its new partition is mounted from, and a write through
		# the stale superblock corrupts the new one.
		my_umount ${MDEV}

		if [ -d "${sysblock}/${MDEV}" ]; then
			# A disk that has partitions is not ours to mount -- its
			# partitions are, and each arrives here in its own right. A disk
			# with none falls through, which is what carries the two cases
			# that used to end in silence: a card formatted straight onto the
			# device with no partition table at all, and a card whose
			# partition table has been damaged. The first now mounts; the
			# second now says so. #2384.
			has_partitions "${MDEV}" && exit 0

			# An empty slot is not a fault and does not get a line.
			has_medium "${MDEV}" || exit 0
		fi

		# Never a device something else is already using. my_umount has just
		# released anything this script had mounted under /mnt, so a mount
		# still standing here belongs to someone else -- a root filesystem on
		# a whole-disk card, or one an autostart.sh made. Mounting it again
		# would lay a second live superblock over the same sectors, and would
		# then run autoconfig and autostart.sh out of it.
		#
		# Said out loud, because this exit is also where a card goes to be
		# quietly ignored: before removals learned to detach, a mount left
		# behind by a card pulled while it was being written to would send
		# every later card down this branch, and the only symptom was a slot
		# that had stopped working.
		if grep -qs "^/dev/${MDEV} " /proc/mounts; then
			logger -s -p daemon.warn -t automount \
				"/dev/${MDEV} is already mounted; leaving it to its owner"
			exit 0
		fi

		# Both paths are mounted only as something removable media plausibly
		# is. The partition used to keep the `auto` it had always had, on the
		# grounds that narrowing a path every camera depends on wanted its own
		# evidence rather than a ride on the whole-disk change.
		#
		# Here is the evidence. The trap auto walks into is a raw-NAND driver
		# accepting a block device and oopsing the kernel, and mmcblk0p1 is the
		# device every camera with a card in it actually mounts -- so the one
		# path still exposed was the one that matters. Deriving the list from
		# the filesystems board configs enable, rather than from the ones that
		# seem likely, is what makes the narrowing safe; doing that derivation
		# again is what turned up the missing xfs above.
		my_mount ${MDEV} "${disk_fstypes}"
		;;

	remove)
		[ -n "${MDEV}" ] || exit 0

		lock_device "${MDEV}"
		my_umount ${MDEV} gone
		;;
esac
