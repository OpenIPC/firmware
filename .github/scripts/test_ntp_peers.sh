#!/bin/sh
# ntp-peers: NTP server precedence (owner's ntp.conf, DHCP option 42 with the
# image's servers as fallback, image default) and the stored lease list.
set -u
S=${SRC:-$(cd "$(dirname "$0")/../.." && pwd)/general/package/ntp-dhcp/files/ntp-peers}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }
export NTP_CONF="$T/etc/ntp.conf" NTP_ROM_CONF="$T/rom/ntp.conf" NTP_DHCP_D="$T/run/ntp.dhcp.d" NTP_ACTIVE="$T/run/ntp.active" \
	NTP_DHCP_LOCK="$T/lock" NTP_DHCP_FENCE="$T/fence"
reset() {
	rm -rf "$T/etc" "$T/rom" "$T/run"; mkdir -p "$T/etc" "$T/rom" "$T/run"
	printf 'server 0.pool.ntp.org iburst\nserver 1.pool.ntp.org iburst\n' > "$NTP_ROM_CONF"
	cp "$NTP_ROM_CONF" "$NTP_CONF"
}
peers() { sh "$S"; }
dhcp() { ntpsrv="$1" interface=${2:-wlan0} sh "$S" dhcp; }
NTP_DHCP="$T/run/ntp.dhcp.d/wlan0"

reset; [ -z "$(peers)" ] && ok "image default, no lease: ntpd reads ntp.conf" || bad "default: '$(peers)'"

reset; dhcp "192.0.2.1 192.0.2.2"
[ "$(peers)" = "-p 192.0.2.1 -p 192.0.2.2 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "lease servers first, image servers as fallback" || bad "lease: '$(peers)'"

reset; printf 'server 198.51.100.5\n' > "$NTP_CONF"; dhcp "192.0.2.1"
[ -z "$(peers)" ] && ok "an owner-changed ntp.conf wins over the lease" || bad "manual: '$(peers)'"

reset; rm -f "$NTP_ROM_CONF"; dhcp "192.0.2.1"
[ -z "$(peers)" ] && ok "no image copy (rw root): ntp.conf as before" || bad "no rom: '$(peers)'"

reset; rm -f "$NTP_CONF"; dhcp "192.0.2.1"
[ "$(peers)" = "-p 192.0.2.1 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "a missing ntp.conf is not an owner's choice" || bad "missing conf: '$(peers)'"

reset; dhcp "192.0.2.1;reboot 300.1.1.1 1.2.3 1.2.3.4.5 ntp.example.com 01.2.3.4 010.0.0.1 1..2.3 0.0.0.0 198.51.100.9"
[ "$(cat "$NTP_DHCP")" = "$(printf '0.0.0.0\n198.51.100.9')" ] &&
	ok "only dotted IPv4 addresses are stored" || bad "validation: $(tr '\n' ' ' < "$NTP_DHCP")"

reset; dhcp "1.1.1.1 2.2.2.2 3.3.3.3 4.4.4.4 5.5.5.5 1.1.1.1"
[ "$(wc -l < "$NTP_DHCP")" -eq 4 ] && ok "at most four servers" || bad "max: $(wc -l < "$NTP_DHCP")"

reset; dhcp "192.0.2.1 192.0.2.1"
[ "$(wc -l < "$NTP_DHCP")" -eq 1 ] && ok "duplicates dropped" || bad "dup"

reset
dhcp "192.0.2.1" && ok "a new lease list reports a change" || bad "new list not reported"
dhcp "192.0.2.1" && bad "an unchanged list reported a change" || ok "an unchanged renew is no change"
dhcp "192.0.2.9" && ok "a different list reports a change" || bad "changed list not reported"
dhcp "" && ok "a lease without option 42 clears the stored list" || bad "empty list"
[ -e "$NTP_DHCP" ] && bad "file kept" || ok "nothing stored without option 42"
[ -z "$(peers)" ] && ok "and ntpd falls back to ntp.conf" || bad "fallback: '$(peers)'"

reset; dhcp "192.0.2.1"
interface=wlan0 sh "$S" clear && ok "clear after a lease reports a change" || bad "clear"
interface=wlan0 sh "$S" clear && bad "clear with nothing stored reported a change" || ok "clear twice is no change"

reset; mkdir -p "$NTP_DHCP_D"; printf 'not-an-ip\n;rm -rf /\n' > "$NTP_DHCP"
[ -z "$(peers)" ] && ok "a tampered store yields no peers" || bad "tampered: '$(peers)'"

# launch/stop: ntpd wanted or not; launch appends the peers to its command
reset; dhcp "192.0.2.1"
sh "$S" launch sh -c 'echo "$*" > "$0"; exit 1' "$T/cmd"; rc=$?
[ "$rc" = 1 ] && [ "$(cat "$T/cmd")" = "-p 192.0.2.1 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "launch runs the command with the peers, its status kept" || bad "launch: rc $rc '$(cat "$T/cmd")'"
sh "$S" wanted && ok "wanted after launch" || bad "not wanted after launch"
sh "$S" stop; sh "$S" wanted && bad "wanted after stop" || ok "not wanted after stop"
PATH="$T/nopidof:$PATH"; mkdir -p "$T/nopidof"; printf '#!/bin/sh\nexit 1\n' > "$T/nopidof/pidof"; chmod +x "$T/nopidof/pidof"
sh "$S" changed && ok "no daemon: changed" || bad "no daemon reported unchanged"
sh "$S" running && bad "running without a daemon" || ok "not running without a daemon"
# a list being written, or left by an interrupted write, is not read
reset; mkdir -p "$NTP_DHCP_D"; echo 192.0.2.77 > "$NTP_DHCP_D/.wlan0.123"
[ -z "$(peers)" ] && ok "a staged list is not used" || bad "staged: '$(peers)'"
dhcp "192.0.2.1"; [ "$(ls -A "$NTP_DHCP_D" | sort | tr '\n' ' ')" = ".wlan0.123 wlan0 " ] &&
	ok "store leaves no staged file of its own" || bad "staged files: $(ls -A "$NTP_DHCP_D")"

# one list per interface (dual mode)
reset; dhcp "192.0.2.1" eth0; dhcp "192.0.2.2 192.0.2.1" wlan0
[ "$(peers)" = "-p 192.0.2.1 -p 192.0.2.2 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "two interfaces: both lists, in name order, duplicates dropped" || bad "two: '$(peers)'"
interface=wlan0 sh "$S" clear
[ "$(peers)" = "-p 192.0.2.1 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "wlan0 loses its lease: eth0's servers stay" || bad "one lost: '$(peers)'"
reset; dhcp "1.1.1.1 2.2.2.2 3.3.3.3" eth0; dhcp "4.4.4.4 5.5.5.5" wlan0
[ "$(peers)" = "-p 1.1.1.1 -p 2.2.2.2 -p 3.3.3.3 -p 4.4.4.4 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "at most four lease servers over all interfaces" || bad "max two: '$(peers)'"
reset; dhcp "192.0.2.1" "../x"
[ -e "$NTP_DHCP_D/default" ] && [ ! -e "$T/run/x" ] && ok "an odd interface name is not a path" || bad "iface name"

[ "$fails" -eq 0 ] && echo "All ntp-peers checks passed." || { echo "$fails failed"; exit 1; }
