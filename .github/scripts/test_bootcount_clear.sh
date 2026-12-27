#!/bin/bash
# Regression tests for bootcount-clear, which writes 0 to the bootloader's boot
# counter through /dev/mem.
#
# It writes physical memory, so what matters most is where it does NOT write:
# only at an address the bootloader named on the kernel command line
# (bootcount=0x<addr>), or of a page the kernel names "bootcount" in
# /proc/iomem, and there only over a word that holds the counter, or one the
# device tree reserves (bootcount@<addr>); nowhere when there is none of them.
#
# Run the real script against a sandboxed command line, device tree and
# iomem, with a devmem that records its arguments. Pure shell, no root, runs in a second.

set -u

SRC=${SRC:-general/package/openipc-failsafe/files/bootcount-clear}
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=$((fail + 1)); }

[ -f "$SRC" ] || { echo "FAIL cannot find $SRC — run me from the repo root"; exit 1; }

SB=$(mktemp -d)
trap 'rm -rf "$SB"' EXIT
mkdir -p "$SB/bin" "$SB/dt/reserved-memory"

sed -e "s|/proc/cmdline|$SB/cmdline|g" \
    -e "s|/proc/iomem|$SB/iomem|g" \
    -e "s|/sys/firmware/devicetree/base|$SB/dt|g" "$SRC" > "$SB/bootcount-clear"
for p in /proc/cmdline /proc/iomem /sys/firmware/devicetree/base; do
    grep -q "$p" "$SRC" || bad "$p is gone from bootcount-clear; this test is testing nothing there"
done

# devmem <addr> 32: prints $WORD (the counter after two boots, unless the test
# says otherwise); devmem <addr> 32 <value>: records the write
cat > "$SB/bin/devmem" <<EOF2
#!/bin/sh
if [ \$# -eq 2 ]; then
    [ "\${READ_RC:-0}" = 0 ] || exit 1
    echo "\${WORD:-0xB0010002}"
    exit 0
fi
echo "\$*" >> "$SB/log"
exit \${DEVMEM_RC:-0}
EOF2
chmod +x "$SB/bin/devmem"

# run <cmdline> [dt node] [iomem line]: what devmem was called with, and the exit status
run() {
    : > "$SB/log"
    echo "$1" > "$SB/cmdline"
    rm -rf "$SB/dt/reserved-memory"/*
    [ -n "${2:-}" ] && mkdir "$SB/dt/reserved-memory/$2"
    {
        echo "80000000-85ffffff : System RAM"
        echo "  80008000-805fffff : Kernel text"
        [ -n "${3:-}" ] && echo "$3"
        echo "  80640000-806b1f2f : Kernel data"
    } > "$SB/iomem"
    PATH="$SB/bin:$PATH" sh "$SB/bootcount-clear"
    rc=$?
    got=$(cat "$SB/log")
}

check() {  # check <name> <want devmem args> <want rc>
    if [ "$got" = "$2" ] && [ "$rc" = "$3" ]; then ok "$1"
    else bad "$1: devmem '$got' rc $rc, want '$2' rc $3"; fi
}

run "console=ttyS0 bootcount=0x27fff000 ro"
check "the command line's address is cleared" "0x27fff000 32 0" 0

run "bootcount=0x2ffff00C ramoops.mem_size=0x8000"
check "upper-case hex" "0x2ffff00C 32 0" 0

run "console=ttyS0 root=/dev/mtdblock3"
check "no argument, no node: nothing written" "" 0

run "bootcount=0x27fff001"
check "not a word address: nothing written" "" 0

run "bootcount=0x27ffzz00"
check "not hex: nothing written" "" 0

run "bootcount=0x"
check "empty address: nothing written" "" 0

run "bootcount=2 nobootcount=0x1000 xbootcount=0x2000"
check "other arguments that look alike: nothing written" "" 0

run "console=ttyS0" "bootcount@42f00000"
check "the device tree's node still works" "0x42f00000 32 0" 0

run "bootcount=0x27fff000" "bootcount@42f00000"
check "the command line wins over the node" "0x27fff000 32 0" 0

DEVMEM_RC=1 run "bootcount=0x27fff000"
check "a failed write is reported" "0x27fff000 32 0" 1

WORD=0x00000000 run "bootcount=0x27fff000"
check "a word already cleared: nothing written" "" 0

WORD=0x5AA55AA5 run "bootcount=0x27fff000"
check "a word that is not the counter: nothing written" "" 0

WORD=0xb001000a run "bootcount=0x27fff000"
check "lower-case magic" "0x27fff000 32 0" 0

READ_RC=1 run "bootcount=0x27fff000"
check "a word that cannot be read is reported, not written" "" 1

page="  81f20000-81f20fff : bootcount"
run "console=ttyAMA0" "" "$page"
check "the page a kernel with no device tree names" "0x81f20000 32 0" 0

run "bootcount=0x27fff000" "" "$page"
check "the command line wins over the page" "0x27fff000 32 0" 0

run "console=ttyAMA0" "bootcount@42f00000" "$page"
check "the node wins over the page" "0x42f00000 32 0" 0

run "console=ttyAMA0" "" "  81f20000-81f20fff : bootcount old"
check "a page named otherwise: nothing written" "" 0

WORD=0x00000000 run "console=ttyAMA0" "" "$page"
check "the page's word already cleared: nothing written" "" 0

WORD=0xE92D4000 run "console=ttyAMA0" "" "$page"
check "the page's word is not the counter: nothing written" "" 0

DEVMEM_RC=1 run "console=ttyAMA0" "" "$page"
check "a failed write to the page is reported" "0x81f20000 32 0" 1

rm "$SB/iomem"
: > "$SB/log"
PATH="$SB/bin:$PATH" sh "$SB/bootcount-clear"; rc=$?; got=$(cat "$SB/log")
check "no iomem: nothing written" "" 0

[ "$fail" -eq 0 ] && echo "all bootcount-clear tests passed"
exit "$fail"
