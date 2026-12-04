#!/bin/bash
# Regression tests for the Ethernet MAC the camera gives itself.
#
# Catches the duplicate-identity class of bug. Three separate things put one
# address on every camera of a family: HiSilicon u-boot bakes
# 00:00:23:34:45:66 into its board headers (CONFIG_ETHADDR), a full-image
# flash carries no environment at all so nothing overrides it (#2405), and the
# overlay used to fall back to the same literal in interfaces.d/eth0 and in
# S40network. It is not cosmetic: S96onvifserver derives serial_num from the
# interface MAC, so two cameras sharing an address also claim one ONVIF
# identity, and a DHCP server has one lease to give them between them.
#
# The repair that existed before this (#1147) matched ONE literal, on
# hisilicon/goke only. A lab hi3516ev300 was found sitting on
# 00:00:23:34:45:88 -- a real value in flash, not the fallback -- and sailed
# straight past it. Hence the whole /40 prefix, and hence case 4 below.
#
# Two-part check:
#   Part 1 — behaviour: run the real extutils applets against a stubbed camera
#            and assert what was decided and what reached the store.
#   Part 2 — drift: static assertions the behaviour test cannot pin, chiefly
#            that no shipped file has grown the literal back.
#
# Lightweight: pure shell, no QEMU, no root, runs in a few seconds.

set -u

# Overridable so the suite can be pointed at the comment-stripped build output,
# the way test_sysupgrade.sh is.
SRC=${SRC:-general/overlay/usr/sbin/extutils}
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=$((fail + 1)); }
T()   { local exp="$1" act="$2" desc="$3"
        if [ "$exp" = "$act" ]; then ok "$desc"; else bad "$desc -- want '$exp', got '$act'"; fi; }

[ -f "$SRC" ] || { echo "FAIL cannot find $SRC — run me from the repo root"; exit 1; }

# ---------------------------------------------------------------------------
# Sandbox. extutils hardcodes three host paths; redirect them under $SB and put
# stubs for everything that would touch real hardware on PATH.
# ---------------------------------------------------------------------------
SB=$(mktemp -d)
trap 'rm -rf "$SB"' EXIT
mkdir -p "$SB/bin" "$SB/etc" "$SB/proc" "$SB/dev" "$SB/sys/class/net/eth0"
: > "$SB/proc/cmdline"

sed -e "s|^ETHADDR_FILE=/etc/ethaddr|ETHADDR_FILE=$SB/etc/ethaddr|" \
    -e "s|\"/sys/class/net/|\"$SB/sys/class/net/|g" \
    -e "s|/proc/cmdline|$SB/proc/cmdline|g" \
    -e "s|/proc/mtd|$SB/proc/mtd|g" \
    -e "s|\"/dev/\\\$part\"|\"$SB/dev/\\\$part\"|g" \
    -e "s|/dev/urandom|\${URANDOM:-/dev/urandom}|g" \
    "$SRC" > "$SB/bin/extutils"
chmod +x "$SB/bin/extutils"
grep -q "\"$SB/dev/\\\$part\"" "$SB/bin/extutils" ||
    { echo "FAIL sandbox rewrite missed the factory partition read — fix this test"; exit 1; }
grep -q "^ETHADDR_FILE=$SB/etc/ethaddr" "$SB/bin/extutils" ||
    { echo "FAIL sandbox rewrite missed ETHADDR_FILE — the store moved, fix this test"; exit 1; }

# extutils dispatches on $0, so the applets have to be reached by name.
for applet in check_mac get_mac set_mac; do ln -s extutils "$SB/bin/$applet"; done

PATH="$SB/bin:$PATH"

stub() { printf '#!/bin/bash\n%s\n' "$2" > "$SB/bin/$1"; chmod +x "$SB/bin/$1"; }

# The u-boot environment, as a single file the stubs share. STUB_SETENV_RC=1
# models a board whose env partition refuses the write.
UENV=$SB/uboot-env
SETENV_LOG=$SB/setenv.log

stub fw_printenv '
[ "$1" = -n ] && shift
v=$(sed -n "s/^$1=//p" "$UENV" 2>/dev/null)
[ -n "$v" ] || exit 1
echo "$v"'

stub fw_setenv '
echo "$*" >> "$SETENV_LOG"
[ "${STUB_SETENV_RC:-0}" = 0 ] || exit 1
sed -i "/^$1=/d" "$UENV" 2>/dev/null
[ -n "${2:-}" ] && echo "$1=$2" >> "$UENV"
exit 0'

# A reboot is a test failure in itself: #1147 rebooted after writing the MAC,
# and it runs before S40network brings eth0 up, so it never had to.
stub reboot 'echo "reboot $*" >> "$SB/reboot.log"; exit 0'

stub ipcinfo '
case "$1" in
    -F)        echo "${STUB_FLASH:-nor}" ;;
    --xm-mac)  [ -n "${STUB_XM_MAC:-}" ] || { echo "Nothing found." >&2; exit 1; }
               echo "$STUB_XM_MAC" ;;
    -v)        echo "${STUB_VENDOR:-hisilicon}" ;;
esac
exit 0'

export UENV SETENV_LOG SB

# Fresh camera: nothing stored anywhere, and a kernel-random MAC on eth0.
KERNEL_MAC=6e:5f:91:50:47:a0
reset_camera() {
    : > "$UENV"; : > "$SETENV_LOG"; rm -f "$SB/etc/ethaddr" "$SB/reboot.log"
    : > "$SB/proc/mtd"; rm -f "$SB/dev/mtd"*
    echo "$KERNEL_MAC" > "$SB/sys/class/net/eth0/address"
    printf 'console=ttyAMA0,115200 root=/dev/mtdblock3\n' > "$SB/proc/cmdline"
    unset STUB_XM_MAC STUB_FLASH STUB_SETENV_RC
}

env_mac()    { sed -n 's/^ethaddr=//p' "$UENV"; }
setenv_runs() { [ -s "$SETENV_LOG" ] && wc -l < "$SETENV_LOG" | tr -d ' ' || echo 0; }

# Every repair path must leave the camera with an address it can keep, and must
# leave the same one behind for the next boot.
assert_repaired() {
    local desc="$1" want_prefix="$2"
    local stored; stored=$(get_mac eth0)
    case "$stored" in
        "$want_prefix"*) ok "$desc -- $stored" ;;
        *) bad "$desc -- want an address starting '$want_prefix', got '$stored'" ;;
    esac
    [ "$stored" = "$(env_mac)" ] || bad "$desc -- get_mac '$stored' disagrees with the env '$(env_mac)'"
    [ -f "$SB/reboot.log" ] && bad "$desc -- rebooted; it runs before eth0 is up, it must not need to"
    return 0
}

echo "=== Part 1: what check_mac decides ==="

# An address of the camera's own is never touched. This is every camera that is
# already provisioned, i.e. nearly all of them -- a repair that churned these
# would change MACs, and DHCP leases, across the whole fleet on upgrade.
reset_camera
echo "ethaddr=bc:24:11:aa:bb:cc" > "$UENV"
check_mac >/dev/null
T "bc:24:11:aa:bb:cc" "$(env_mac)" "a real vendor MAC is left alone"
T "0" "$(setenv_runs)" "...and nothing is written to the environment"
T "bc:24:11:aa:bb:cc" "$(get_mac eth0)" "...and get_mac reports it"

# A camera with no Ethernet at all (Wi-Fi only) has no eth0 to give an
# address, so even an empty environment must not cause a write.
reset_camera
rm -rf "$SB/sys/class/net/eth0"
check_mac >/dev/null
T "0" "$(setenv_runs)" "no eth0: nothing is written to the environment"
T "" "$(cat "$SB/etc/ethaddr" 2>/dev/null)" "...nor to /etc/ethaddr"
# A modular Ethernet driver (ak_eth on the Anyka AV100 and AV130) makes eth0
# only once S35modules has run, and the repair must still happen then.
mkdir -p "$SB/sys/class/net/eth0"
echo "$KERNEL_MAC" > "$SB/sys/class/net/eth0/address"
check_mac >/dev/null; assert_repaired "eth0 made by a module: the repair runs once it exists" "02:"

# The #2405 case: a full image carries no environment.
reset_camera
check_mac >/dev/null
assert_repaired "no ethaddr at all is repaired (#2405)" "02:"
T "1" "$(setenv_runs)" "...with exactly one environment write"

# The placeholder, in both the shape u-boot bakes in and the shape found in the
# lab. :88 is the whole reason this matches a prefix and not a literal.
# 10:20:30:40:50:60 is Fullhan u-boot's, kept when OpenIPC is installed over
# stock (a Vatilon PB1, two FH8626V100 cameras).
for ph in 00:00:23:34:45:66 00:00:23:34:45:88 00:00:23:34:45:01 00:00:23:34:45:ff 10:20:30:40:50:60; do
    reset_camera
    echo "ethaddr=$ph" > "$UENV"
    check_mac >/dev/null
    assert_repaired "placeholder $ph is replaced" "02:"
done

# Addresses that are not addresses.
reset_camera; echo "ethaddr=00:00:00:00:00:00" > "$UENV"
check_mac >/dev/null; assert_repaired "the all-zero address is replaced" "02:"

reset_camera; echo "ethaddr=01:02:03:04:05:06" > "$UENV"
check_mac >/dev/null; assert_repaired "a multicast address is replaced (not a legal source)" "02:"

reset_camera; echo "ethaddr=not-a-mac" > "$UENV"
check_mac >/dev/null; assert_repaired "a malformed value is replaced" "02:"

reset_camera; echo "ethaddr=bc:24:11:aa:bb" > "$UENV"
check_mac >/dev/null; assert_repaired "a five-octet value is replaced" "02:"

# A camera converted from stock firmware keeps the address on its own label.
reset_camera
echo "ethaddr=00:00:23:34:45:66" > "$UENV"
STUB_XM_MAC=00:12:16:aa:bb:cc check_mac >/dev/null
T "00:12:16:aa:bb:cc" "$(env_mac)" "the factory MAC in flash wins over a generated one"

# ...but only where that layout can exist, and only if what came back is usable.
reset_camera
STUB_FLASH=nand STUB_XM_MAC=00:12:16:aa:bb:cc check_mac >/dev/null
assert_repaired "the flash scan is skipped on NAND" "02:"

reset_camera
STUB_XM_MAC=00:00:23:34:45:66 check_mac >/dev/null
assert_repaired "a factory MAC that is itself the placeholder is rejected" "02:"

reset_camera
STUB_XM_MAC="Nothing found." check_mac >/dev/null
assert_repaired "junk from the flash scan is rejected" "02:"

# Fullhan's factory block: the last 64 KiB as a "factory" partition, the
# product info at +0xF000 (magic 0x12345678, little endian), the MAC at +0x0C.
factory_part() { # <size hex> <magic hex> <mac hex, 12 digits>
    printf 'dev:    size   erasesize  name\nmtd5: %s 00001000 "factory"\n' "$1" > "$SB/proc/mtd"
    { head -c 61440 /dev/zero | tr '\0' '\377'
      printf "$(echo "$2" | sed 's/../\\x&/g')"; printf '\x00\x00\x00\x00\x01\x00\x00\x00'
      printf "$(echo "$3" | sed 's/../\\x&/g')"
      head -c 4074 /dev/zero; } > "$SB/dev/mtd5"
}

reset_camera
echo "ethaddr=10:20:30:40:50:60" > "$UENV"
factory_part 00010000 78563412 f63a8015e584
check_mac >/dev/null
T "f6:3a:80:15:e5:84" "$(env_mac)" "Fullhan: the factory block's MAC replaces the placeholder"

reset_camera
factory_part 00010000 12345678 f63a8015e584
check_mac >/dev/null
assert_repaired "Fullhan: a factory partition without the magic is not read" "02:"

reset_camera
factory_part 00010000 78563412 102030405060
check_mac >/dev/null
assert_repaired "Fullhan: a factory MAC that is the placeholder is rejected" "02:"

reset_camera
factory_part 00020000 78563412 f63a8015e584
check_mac >/dev/null
assert_repaired "Fullhan: a factory partition of another size is not read" "02:"

reset_camera
factory_part 00010000 78563412 f63a8015e584
echo "ethaddr=bc:24:11:aa:bb:cc" > "$UENV"
check_mac >/dev/null
T "bc:24:11:aa:bb:cc" "$(env_mac)" "Fullhan: an address of the camera's own is not replaced by the factory one"

echo "=== Part 1b: the address it mints ==="

reset_camera; check_mac >/dev/null; first=$(env_mac)
reset_camera; check_mac >/dev/null; second=$(env_mac)
if [ "$first" != "$second" ]; then ok "two cameras get two addresses ($first / $second)"
else bad "two cameras got the same address $first -- the generator is not random"; fi

# Locally administered (bit 1 set) and unicast (bit 0 clear): 0x02.
octet=$(printf '%d' "0x${first%%:*}")
[ $((octet & 2)) -eq 2 ] && ok "generated address is locally administered" ||
    bad "generated address $first is not locally administered"
[ $((octet & 1)) -eq 0 ] && ok "generated address is unicast" ||
    bad "generated address $first is multicast"

# A kernel whose CRNG is not ready yet blocks the read. A FIFO nobody writes
# to blocks the same way, at open(). The mint must neither hang the boot (it
# runs ahead of the network) nor come back empty.
mkfifo "$SB/urandom-blocked"
reset_camera
t0=$SECONDS
URANDOM=$SB/urandom-blocked check_mac >/dev/null 2>&1
took=$((SECONDS - t0))
[ $took -le 6 ] && ok "a blocking /dev/urandom costs ${took}s, not the boot" ||
    bad "a blocking /dev/urandom held check_mac for ${took}s"
T "02:${KERNEL_MAC#??:}" "$(env_mac)" "...and the kernel's random eth0 address is used instead"

# ...but only the kernel's own random pick. A vendor OUI or the placeholder on
# eth0 came from u-boot, and copying it is the duplicate-identity bug.
for eth in bc:24:11:aa:bb:cc 00:00:23:34:45:66; do
    reset_camera
    echo "$eth" > "$SB/sys/class/net/eth0/address"
    URANDOM=$SB/urandom-blocked check_mac >/dev/null 2>&1
    T "1" "$?" "blocking /dev/urandom with $eth on eth0: check_mac fails"
    T "" "$(env_mac)" "...and stores nothing rather than a copy of $eth"
done

# An ethaddr= bootarg is how an NFS-root camera gets its address, and the
# kernel applies it to eth0. Locally administered, that is this camera's own
# address from its u-boot env -- kept exactly, not rewritten to 02:, or the
# next boot comes up on a different one.
for arg in 0a:11:22:33:44:55 0A:11:22:33:44:55; do
    reset_camera
    echo 0a:11:22:33:44:55 > "$SB/sys/class/net/eth0/address"
    printf 'console=ttyAMA0,115200 root=/dev/nfs ethaddr=%s ip=dhcp\n' "$arg" > "$SB/proc/cmdline"
    URANDOM=$SB/urandom-blocked check_mac >/dev/null 2>&1
    T "0a:11:22:33:44:55" "$(env_mac)" "blocking /dev/urandom, eth0 set by bootarg ethaddr=$arg: kept unchanged"
done

# A bootarg that does not match eth0 says nothing about eth0's address; the
# kernel's random pick is still rewritten to 02:.
reset_camera
printf 'console=ttyAMA0,115200 ethaddr=0a:11:22:33:44:55\n' > "$SB/proc/cmdline"
URANDOM=$SB/urandom-blocked check_mac >/dev/null 2>&1
T "02:${KERNEL_MAC#??:}" "$(env_mac)" "a bootarg that does not match eth0 does not stop the 02 rewrite"

# A vendor OUI from the bootarg is refused like any other: it may be a u-boot
# default that every camera of the family carries.
reset_camera
echo bc:24:11:aa:bb:cc > "$SB/sys/class/net/eth0/address"
printf 'console=ttyAMA0,115200 ethaddr=bc:24:11:aa:bb:cc\n' > "$SB/proc/cmdline"
URANDOM=$SB/urandom-blocked check_mac >/dev/null 2>&1
T "1" "$?" "blocking /dev/urandom, vendor OUI from the bootarg on eth0: check_mac fails"
T "" "$(env_mac)" "...and stores nothing"

echo "=== Part 2: where it is stored ==="

# A board whose environment refuses the write still has to end up with an
# address -- and the same one next boot.
reset_camera
STUB_SETENV_RC=1 check_mac >/dev/null
stored=$(cat "$SB/etc/ethaddr" 2>/dev/null || echo MISSING)
case "$stored" in
    02:*) ok "a refused environment write falls back to /etc/ethaddr -- $stored" ;;
    *) bad "a refused environment write left nothing usable behind -- got '$stored'" ;;
esac
T "$stored" "$(get_mac eth0)" "...and get_mac prefers it over the kernel's address"

# The two ambarella s2l defconfigs do not select BR2_PACKAGE_UBOOT_TOOLS, so
# there is no fw_printenv or fw_setenv on the image at all.
reset_camera
mv "$SB/bin/fw_printenv" "$SB/fw_printenv.hidden"
mv "$SB/bin/fw_setenv"   "$SB/fw_setenv.hidden"
check_mac >/dev/null
stored=$(cat "$SB/etc/ethaddr" 2>/dev/null || echo MISSING)
case "$stored" in
    02:*) ok "a board with no uboot-tools still gets an address -- $stored" ;;
    *) bad "a board with no uboot-tools got nothing -- '$stored'" ;;
esac
T "$stored" "$(get_mac eth0)" "...and get_mac finds it"
mv "$SB/fw_printenv.hidden" "$SB/bin/fw_printenv"
mv "$SB/fw_setenv.hidden"   "$SB/bin/fw_setenv"

echo "=== Part 3: get_mac never hands ifup an empty value ==="

# interfaces.d/eth0 puts this straight into `hwaddress ether`. busybox ifupdown
# runs the whole thing as one `ip link set addr <mac> eth0 up`; an empty <mac>
# makes that fail, ifupdown treats a failed command as fatal, and udhcpc is
# never started -- the camera boots with no address at all.
reset_camera
T "$KERNEL_MAC" "$(get_mac eth0)" "with nothing stored, get_mac echoes the interface's own address"
[ -n "$(get_mac eth0)" ] || bad "get_mac printed nothing with nothing stored"
[ -n "$(get_mac nosuchif)" ] && bad "get_mac invented an address for an interface that does not exist" ||
    ok "get_mac on an unknown interface prints nothing rather than a made-up address"

echo "=== Part 4: set_mac, the manual override ==="

reset_camera
set_mac bc:24:11:00:00:99 >/dev/null
T "bc:24:11:00:00:99" "$(env_mac)" "set_mac stores the address it is given"

# Unlike check_mac, it replaces a perfectly good address -- being asked is the
# point. This is how two cameras that collided are pulled apart.
before=$(env_mac); set_mac >/dev/null; after=$(env_mac)
[ "$before" != "$after" ] && ok "bare set_mac mints a fresh address over a good one" ||
    bad "bare set_mac left $before in place"

reset_camera
echo "ethaddr=bc:24:11:aa:bb:cc" > "$UENV"
set_mac 00:00:23:34:45:66 >/dev/null 2>&1
T "1" "$?" "set_mac refuses the shared placeholder"
T "bc:24:11:aa:bb:cc" "$(env_mac)" "...and stores nothing"
set_mac 10:20:30:40:50:60 >/dev/null 2>&1
T "1" "$?" "set_mac refuses Fullhan u-boot's shared address"
T "bc:24:11:aa:bb:cc" "$(env_mac)" "...and stores nothing"

set_mac zz:zz:zz:zz:zz:zz >/dev/null 2>&1
T "1" "$?" "set_mac refuses a malformed address"
set_mac 01:02:03:04:05:06 >/dev/null 2>&1
T "1" "$?" "set_mac refuses a multicast address"
T "bc:24:11:aa:bb:cc" "$(env_mac)" "...and still stores nothing"

echo "=== Part 4b: nothing unusable ever reaches the store ==="

# The failure that matters: `fw_setenv ethaddr ""` does not store an empty
# address, it DELETES the variable. A camera that had a good MAC would come
# back on a fresh kernel-random one every boot -- #2405, reintroduced by the
# very code meant to fix it. So a broken generator must persist NOTHING.
#
# "Broken" means no source at all: od fails AND eth0 carries a u-boot address
# rather than the kernel's random pick, so the fallback has nothing it may use.
NO_FALLBACK_MAC=bc:24:11:aa:bb:cc
reset_camera
echo "$NO_FALLBACK_MAC" > "$SB/sys/class/net/eth0/address"
echo "ethaddr=00:00:23:34:45:66" > "$UENV"
stub od 'exit 1'
check_mac >/dev/null 2>&1
T "1" "$?" "check_mac fails when the address cannot be generated"
T "0" "$(setenv_runs)" "...and writes nothing to the environment"
[ -e "$SB/etc/ethaddr" ] && bad "...but it wrote a fallback file anyway" ||
    ok "...and writes no fallback file either"
T "00:00:23:34:45:66" "$(env_mac)" "...leaving the old value untouched rather than deleted"

# Same again where od succeeds but returns too few bytes to make an address.
reset_camera
echo "$NO_FALLBACK_MAC" > "$SB/sys/class/net/eth0/address"
stub od 'echo " 12 34"'
check_mac >/dev/null 2>&1
T "1" "$?" "check_mac fails on a short read from /dev/urandom"
T "0" "$(setenv_runs)" "...and still writes nothing"

reset_camera
echo "$NO_FALLBACK_MAC" > "$SB/sys/class/net/eth0/address"
stub od 'exit 1'
set_mac >/dev/null 2>&1
T "1" "$?" "bare set_mac fails when the address cannot be generated"
T "0" "$(setenv_runs)" "...and writes nothing"

# With the kernel's random pick on eth0 the same broken od still yields a
# usable address -- and only that one.
reset_camera
stub od 'exit 1'
check_mac >/dev/null 2>&1
T "0" "$?" "od failing with a kernel-random eth0 falls back to it"
T "02:${KERNEL_MAC#??:}" "$(env_mac)" "...storing it under the 02 prefix"

# Restore the real od for everything after this.
rm -f "$SB/bin/od"

# Belt and braces: mac_persist itself refuses, whatever a caller passes.
reset_camera
grep -q "^\s*mac_is_own \"\$1\" || return 1" "$SB/bin/extutils" &&
    ok "mac_persist validates before storing" ||
    bad "mac_persist no longer validates -- an empty value would delete ethaddr"

echo "=== Part 4c: it says what it replaced ==="

reset_camera
echo "ethaddr=00:00:23:34:45:88" > "$UENV"
out=$(check_mac 2>&1)
case "$out" in
    *"00:00:23:34:45:88"*placeholder*) ok "the replaced placeholder is named in the boot log -- $out" ;;
    *) bad "the boot log does not say what was replaced -- got '$out'" ;;
esac

reset_camera
out=$(check_mac 2>&1)
case "$out" in
    *placeholder*) bad "nothing was replaced, but the log claims a placeholder -- '$out'" ;;
    *assigned*) ok "with nothing stored it just reports the assignment -- $out" ;;
    *) bad "unexpected log line -- '$out'" ;;
esac

echo "=== Part 4d: NFS root cannot apply the address this boot ==="

# S39netprofiles swaps interfaces.d/eth0 for a no-op on NFS root, because the
# kernel already configured eth0 from the ethaddr= bootarg -- and that
# interface is carrying the rootfs. The address is still stored, for u-boot to
# pass as the bootarg next boot, but the operator has to be told why ifconfig
# and fw_printenv disagree until then.
reset_camera
printf 'console=ttyAMA0,115200 root=/dev/nfs nfsroot=10.0.0.1:/srv/cam ip=dhcp rw\n' > "$SB/proc/cmdline"
out=$(check_mac 2>&1)
case "$out" in
    *"NFS root"*) ok "an NFS-root boot is called out -- $out" ;;
    *) bad "an NFS-root boot is not called out -- got '$out'" ;;
esac
case "$(env_mac)" in
    02:*) ok "...and the address is still stored for the next boot" ;;
    *) bad "...but nothing was stored -- got '$(env_mac)'" ;;
esac

reset_camera
out=$(check_mac 2>&1)
case "$out" in
    *"NFS root"*) bad "a flash-root boot claims NFS root -- '$out'" ;;
    *) ok "a flash-root boot says nothing about NFS" ;;
esac

echo "=== Part 5: drift ==="

# The literal must not come back as a fallback anywhere it would be USED.
# Two appearances are legitimate and are filtered out by name, not by luck:
# the comments that explain the whole problem, and the two places that DEFINE
# what the placeholder is (extutils' case pattern, the kernel sentinel).
code_hits=$(grep -rn "00:00:23:34:45" general/overlay general/package 2>/dev/null |
            grep -v "^[^:]*:[0-9]*:[[:space:]]*[#/]" |
            grep -v "00:00:23:34:45:\*)" |
            grep -v "placeholder_mac\[" || true)
if [ -z "$code_hits" ]; then ok "no shipped file falls back to the shared literal"
else bad "the shared literal is back in shipped code:"; printf '%s\n' "$code_hits"; fi

for f in general/overlay/etc/network/interfaces.d/eth0 general/overlay/etc/init.d/S40network; do
    grep -q "get_mac" "$f" && ok "$f asks get_mac for the address" ||
        bad "$f no longer routes through get_mac"
done

# check_mac decides "no Ethernet" from eth0 being absent, so it must run after
# S35modules has loaded any Ethernet driver built as a module: from S40network,
# before anything brings eth0 up, and from no script ordered ahead of it.
s40=general/overlay/etc/init.d/S40network
start=$(sed -n '/^start() {/,/^}/p' "$s40" | grep -v '^[[:space:]]*#')
case "$start" in
    *check_mac*ifup*) ok "S40network runs check_mac before it brings an interface up" ;;
    *) bad "S40network's start no longer runs check_mac ahead of ifup" ;;
esac
early=$(grep -lw check_mac general/overlay/etc/init.d/S[0-3]* 2>/dev/null | grep -v '/S3[5-9]' || true)
[ -z "$early" ] && ok "no init script ahead of S35modules runs check_mac" ||
    bad "check_mac runs before S35modules, so a modular eth0 is not there yet: $early"

# extutils dispatches on $0; an applet with no symlink is dead code, which is
# exactly what set_mac was before this.
for applet in check_mac get_mac set_mac; do
    [ -L "general/overlay/usr/sbin/$applet" ] && ok "$applet is reachable (symlink present)" ||
        bad "general/overlay/usr/sbin/$applet is missing -- the applet is dead code"
done

# Comments stripped first: the arm's own comment explains that it used to
# reboot, and a naive grep reads that as the reboot coming back.
if sed -n '/^\tcheck_mac)/,/^\t;;/p' "$SRC" | grep -v '^[[:space:]]*#' | grep -qw reboot; then
    bad "check_mac reboots again -- it runs before eth0 is up, it does not need to"
else
    ok "check_mac does not reboot"
fi

echo
[ "$fail" -eq 0 ] && { echo "All checks passed."; exit 0; }
echo "$fail check(s) failed."; exit 1
