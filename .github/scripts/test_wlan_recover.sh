#!/bin/sh
# wlan-recover: at most one Wi-Fi adapter recovery per boot, only when a boot
# gets no lease and the adapter looks dead (interface gone, or a carrier but
# almost no frames), never once online, never for boards without a reset.
# Fake sysfs/proc, network tools and board reset; no hardware.
set -u
S=${SRC:-$(cd "$(dirname "$0")/../.." && pwd)/general/overlay/usr/sbin/wlan-recover}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }

mkdir -p "$T/bin"
for c in ifdown ifup; do
	printf '#!/bin/sh\necho "%s $*" >> "%s/calls"\nexit ${FAKE_%s_RC:-0}\n' "$c" "$T" "$(echo "$c" | tr "[:lower:]" "[:upper:]")" > "$T/bin/$c"
done
printf '#!/bin/sh\necho "ip $*" >> "%s/calls"\n' "$T" > "$T/bin/ip"
printf '#!/bin/sh\nshift 2; echo "$*" >> "%s/log"\n' "$T" > "$T/bin/logger"
cat > "$T/bin/fw_printenv" <<EOF
#!/bin/sh
case "\$2" in wlandev) echo board-test ;; wlanmac) echo "\${FAKE_MAC:-}" ;; esac
EOF
# the board's /etc/wireless/usb: reset-check / reset, and what a reset does
cat > "$T/usb" <<EOF
#!/bin/sh
echo "usb \$*" >> "$T/calls"
case "\$2" in
reset-check) exit \${FAKE_CHECK_RC:-0} ;;
reset)
	[ "\${FAKE_RESET_IFACE:-keep}" = create ] && mkdir -p "$T/net/wlan0/statistics"
	[ -x "$T/on_reset" ] && "$T/on_reset"
	exit \${FAKE_RESET_RC:-0} ;;
esac
EOF
# sleep: no waiting; runs the scenario's step (rx counters, a lease ...)
printf '#!/bin/sh\n[ -x "%s/on_sleep" ] && "%s/on_sleep"\nexit 0\n' "$T" "$T" > "$T/fsleep"
chmod +x "$T/bin/"* "$T/usb" "$T/fsleep"

export PATH="$T/bin:$PATH" WLAN_RECOVER_RUN="$T/run" WLAN_RECOVER_NET="$T/net" \
	WLAN_RECOVER_PROC="$T/proc" WLAN_RECOVER_WIRELESS="$T/usb" WLAN_RECOVER_SLEEP="$T/fsleep" \
	WLAN_RECOVER_EVIDENCE="$T/evidence" WLAN_RECOVER_FOREGROUND=1 WLAN_RECOVER_IFACE_WAIT=3

reset() { # carrier rx
	rm -rf "$T/run" "$T/net" "$T/proc" "$T/evidence" "$T/calls" "$T/log" "$T/on_sleep" "$T/on_reset"
	unset FAKE_CHECK_RC FAKE_RESET_RC FAKE_RESET_IFACE FAKE_IFUP_RC FAKE_IFDOWN_RC FAKE_MAC
	mkdir -p "$T/net/wlan0/statistics" "$T/proc/sys/kernel/random" "$T/proc/net/rtl8188fu/wlan0"
	echo "${1:-1}" > "$T/net/wlan0/carrier"; echo up > "$T/net/wlan0/operstate"
	echo "${2:-3}" > "$T/net/wlan0/statistics/rx_packets"; echo 9 > "$T/net/wlan0/statistics/tx_packets"
	echo "42.17 30.00" > "$T/proc/uptime"; echo test-boot > "$T/proc/sys/kernel/random/boot_id"
	echo "fwstate=0x9" > "$T/proc/net/rtl8188fu/wlan0/fwstate"
	printf 'IP address HW type Flags HW address Mask Device\n192.0.2.1 0x1 0x2 02:11:22:33:44:55 * wlan0\n' > "$T/proc/net/arp"
	: > "$T/calls"; : > "$T/log"
}
step() { printf '#!/bin/sh\n%s\n' "$1" > "$T/on_sleep"; chmod +x "$T/on_sleep"; }
ev() { sh "$S" lease "$1" wlan0; }
count() { grep -c "$1" "$T/calls" 2>/dev/null || :; }
resets() { count "^usb board-test reset$"; }

# 1. first DHCP attempt succeeds: nothing armed, no reset
reset; ev deconfig; ev bound
[ "$(resets)" = 0 ] && [ ! -d "$T/run/armed" ] && [ "$(count ifdown)" = 0 ] &&
	ok "lease at the first attempt: no recovery" || bad "first lease: $(cat "$T/calls")"

# 2. no lease, carrier, rx flat: exactly one recovery (ifdown, reset, ifup)
reset 1 3; step 'echo 5 > '"$T"'/net/wlan0/statistics/rx_packets'
ev leasefail
[ "$(resets)" = 1 ] && [ "$(count '^ifdown wlan0')" = 1 ] && [ "$(count '^ifup wlan0')" = 1 ] &&
	ok "no lease, carrier, rx +2: one recovery" || bad "dead data path: $(tr '\n' ';' < "$T/calls")"
order=$(grep -E '^(ifdown|usb board-test reset$|ifup)' "$T/calls" | cut -d' ' -f1 | tr '\n' ' ')
[ "$order" = "ifdown usb ifup " ] && ok "order: ifdown, reset, ifup" || bad "order '$order'"

# 3. ... and the second attempt gets a lease: recovered, still one reset
ev bound
[ "$(cat "$T/run/result")" = recovered ] && grep -q "recovered" "$T/log" && [ "$(resets)" = 1 ] &&
	ok "lease after the recovery: recovered" || bad "recovered: $(cat "$T/run/result" 2>/dev/null)"

# 4. second attempt fails: offline, and further failures change nothing
reset 1 3; ev leasefail; ev leasefail; ev nak; ev leasefail; ev leasefail
[ "$(resets)" = 1 ] && [ "$(cat "$T/run/result")" = failed ] && [ "$(grep -c 'no further recovery' "$T/log")" = 1 ] &&
	ok "second attempt fails: offline, one recovery for 5 failures" || bad "no loop: $(resets) resets, $(cat "$T/run/result" 2>/dev/null)"

# 5. a lease arrives during the window: no recovery
reset 1 3; step ': > '"$T"'/run/bound'
ev leasefail
[ "$(resets)" = 0 ] && grep -q "lease obtained: no recovery" "$T/log" &&
	ok "lease within the window: no recovery" || bad "late lease: $(cat "$T/log")"

# 6. not associated (no carrier): leave the adapter alone
reset 0 3; ev leasefail
[ "$(resets)" = 0 ] && grep -q "not associated" "$T/log" &&
	ok "no carrier: no recovery" || bad "no carrier: $(cat "$T/log")"

# 7. carrier and frames arriving: the DHCP server, not the adapter
reset 1 3; step 'echo 400 > '"$T"'/net/wlan0/statistics/rx_packets'
ev leasefail
[ "$(resets)" = 0 ] && grep -q "receiving (rx +397" "$T/log" &&
	ok "frames arriving, no lease: no recovery" || bad "rx alive: $(cat "$T/log")"

# 8. the interface disappears during the window: recovery
reset 1 3; FAKE_RESET_IFACE=create; export FAKE_RESET_IFACE; step 'rm -rf '"$T"'/net/wlan0'
ev leasefail
[ "$(resets)" = 1 ] && grep -q "interface gone" "$T/log" &&
	ok "interface gone: one recovery" || bad "gone: $(cat "$T/log")"

# 9. already online once in this boot: a later DHCP failure never resets
reset 1 3; ev bound; ev leasefail; ev nak
[ "$(resets)" = 0 ] && [ ! -d "$T/run/armed" ] && ok "lease held before: no recovery later" || bad "online: $(resets)"

# 10. not a boot any more
reset 1 3; echo "301.0 1.0" > "$T/proc/uptime"; ev leasefail
[ "$(resets)" = 0 ] && [ ! -d "$T/run/armed" ] && ok "uptime past BOOT_MAX: not armed" || bad "boot max"

# 11. a board without a reset: nothing armed, nothing reset
reset 1 3; FAKE_CHECK_RC=2; export FAKE_CHECK_RC; ev leasefail
[ "$(resets)" = 0 ] && [ ! -d "$T/run/armed" ] && [ "$(count ifdown)" = 0 ] &&
	ok "no board reset: not armed" || bad "unsupported: $(cat "$T/calls")"

# 12. the reset fails (driver unload/reload or GPIO): logged, the second
#     attempt still starts once, nothing repeats
for rc in 3 4; do
	reset 1 3; FAKE_RESET_RC=$rc; export FAKE_RESET_RC; ev leasefail; ev leasefail; ev leasefail
	[ "$(resets)" = 1 ] && [ "$(count '^ifup wlan0')" = 1 ] && grep -q "reset of 'board-test' rc $rc" "$T/log" &&
		ok "reset rc $rc: logged, one attempt, no repeat" || bad "reset rc $rc: $(cat "$T/log")"
done

# 13. no interface after the reset: logged, ifup still tried once
reset 1 3; step 'rm -rf '"$T"'/net/wlan0'; FAKE_RESET_IFACE=keep; export FAKE_RESET_IFACE
ev leasefail
[ "$(resets)" = 1 ] && grep -q "no interface 3 s after the reset" "$T/log" && [ "$(count '^ifup wlan0')" = 1 ] &&
	ok "no interface after the reset: logged, one ifup" || bad "absent after reset: $(cat "$T/log")"

# 14. an interrupted recovery (claimed, never finished) is not retried
reset 1 3; mkdir -p "$T/run/done"; ev leasefail; ev leasefail
[ "$(resets)" = 0 ] && [ "$(count ifdown)" = 0 ] && ok "interrupted recovery: not retried" || bad "interrupted: $(resets)"

# 15. two checks racing: one recovery
reset 1 3; mkdir -p "$T/run/armed"; echo "iface=present carrier=1 rx=3 tx=9" > "$T/run/armed/state"
sh "$S" check wlan0; sh "$S" check wlan0
[ "$(resets)" = 1 ] && grep -q "already ran" "$T/log" && ok "two checks: one recovery" || bad "race: $(resets)"

# 16. interface missing after the driver load at boot: one reset
reset; rm -rf "$T/net/wlan0"; FAKE_RESET_IFACE=create; export FAKE_RESET_IFACE
sh "$S" iface board-test; r1=$(resets); rm -rf "$T/net/wlan0"; sh "$S" iface board-test
[ "$r1" = 1 ] && [ "$(resets)" = 1 ] && grep -q "present after the reset: recovered" "$T/log" &&
	ok "wlan0 missing after the driver load: one reset, never twice" || bad "iface: $r1 / $(resets)"
reset; sh "$S" iface board-test
[ "$(resets)" = 0 ] && ok "wlan0 present after the driver load: no reset" || bad "iface present"

# 17. the MAC is restored after the reset; evidence masks MACs, no settings
reset 1 3; FAKE_MAC=02:00:00:00:00:01; export FAKE_MAC; mkdir -p "$T/evidence"
printf 'pmlmeinfo->state=0x1\n' > "$T/proc/net/rtl8188fu/wlan0/mlmext_state"
ev leasefail
grep -q "^ip link set dev wlan0 address 02:00:00:00:00:01" "$T/calls" && ok "interface MAC set again" || bad "mac"
if [ -s "$T/evidence/test-boot-before.txt" ] && grep -q "fwstate=0x9" "$T/evidence/test-boot-before.txt" &&
	! grep -qiE '([0-9a-f]{2}:){5}[0-9a-f]{2}|ssid|psk' "$T/evidence/"*; then
	ok "evidence: link state, no MAC address, no settings"
else
	bad "evidence: $(cat "$T/evidence/"* 2>/dev/null | head -5)"
fi

# 18. no evidence directory: nothing written outside the run directory
reset 1 3; ev leasefail
[ ! -e "$T/evidence" ] && ok "no evidence directory: none created" || bad "evidence created"

# 19. other interfaces through the udhcpc hook are ignored
H=${HOOK:-$(cd "$(dirname "$0")/../.." && pwd)/general/overlay/usr/share/udhcpc/default.script.d/wlan-recover}
reset 1 3; PATH="$(dirname "$S"):$PATH" interface=eth0 sh "$H" leasefail
[ ! -d "$T/run/armed" ] && ok "hook: eth0 ignored" || bad "hook eth0"
reset 1 3; ln -sf "$S" "$T/bin/wlan-recover"; chmod +x "$S" 2>/dev/null
interface=wlan0 sh "$H" leasefail
[ "$(resets)" = 1 ] && ok "hook: wlan0 leasefail reaches wlan-recover" || bad "hook wlan0: $(cat "$T/calls")"
rm -f "$T/bin/wlan-recover"

if [ "$fails" = 0 ]; then echo "All wlan-recover checks passed."; else echo "$fails wlan-recover check(s) FAILED"; exit 1; fi
