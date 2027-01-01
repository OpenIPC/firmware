#!/bin/sh
# check-modules.sh <cross prefix> <Module.symvers> <modules directory>
#
# Fails when a module of the image needs a symbol that neither the kernel nor
# another module of the image has: the camera would refuse to load it. With
# CONFIG_TRIM_UNUSED_KSYMS the kernel has only what its own modules and
# board/k73/ksyms.list use.
export LC_ALL=C
cross=$1
symvers=$2
dir=$3
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

[ -s "$symvers" ] || { echo "check-modules: no $symvers" >&2; exit 1; }
# A module of the kernel tree that the image leaves out does not count.
awk -F '\t' '$3 == "vmlinux" { print $2 }' "$symvers" > "$tmp/have"

find "$dir" -name '*.ko' -o -name '*.ko.xz' > "$tmp/list"
while read -r ko; do
	case "$ko" in
		*.xz) xz -dc "$ko" > "$tmp/ko" ;;
		*) cat "$ko" > "$tmp/ko" ;;
	esac || exit 1
	"${cross}nm" "$tmp/ko" > "$tmp/nm" || exit 1
	# What it exports: the symbols of __ksymtab are stripped, their names stay.
	: > "$tmp/strings"
	"${cross}objcopy" -O binary -j __ksymtab_strings "$tmp/ko" "$tmp/strings" 2>/dev/null
	tr '\0' '\n' < "$tmp/strings" >> "$tmp/have"
	# "U" only: a weak one ("w") may stay without an address.
	awk -v ko="${ko##*/}" '$1 == "U" { print $2, ko }' "$tmp/nm" >> "$tmp/need"
done < "$tmp/list" || exit 1

sort -u "$tmp/have" > "$tmp/have.s"
sort -u "$tmp/need" 2>/dev/null | grep -v '^_gp_disp ' |
	join -v 1 - "$tmp/have.s" > "$tmp/missing"
if [ -s "$tmp/missing" ]; then
	echo "check-modules: the kernel does not export what these modules need:" >&2
	sed 's/^\([^ ]*\) \(.*\)/  \2: \1/' "$tmp/missing" | sort >&2
	echo "Add the symbols to board/k73/ksyms.list, or the option that has them to the kernel config." >&2
	exit 1
fi
echo "check-modules: $(wc -l < "$tmp/list") modules, every symbol is there"
