#!/bin/sh
# ntp-peers: NTP server precedence (owner's ntp.conf, DHCP option 42 with the
# image's servers as fallback, image default) and the stored lease list.
set -u
S=${SRC:-$(cd "$(dirname "$0")/../.." && pwd)/general/overlay/usr/sbin/ntp-peers}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }
export NTP_CONF="$T/etc/ntp.conf" NTP_ROM_CONF="$T/rom/ntp.conf" NTP_DHCP="$T/run/ntp.dhcp"
reset() {
	rm -rf "$T/etc" "$T/rom" "$T/run"; mkdir -p "$T/etc" "$T/rom" "$T/run"
	printf 'server 0.pool.ntp.org iburst\nserver 1.pool.ntp.org iburst\n' > "$NTP_ROM_CONF"
	cp "$NTP_ROM_CONF" "$NTP_CONF"
}
peers() { sh "$S"; }
dhcp() { ntpsrv="$1" sh "$S" dhcp; }

reset; [ -z "$(peers)" ] && ok "image default, no lease: ntpd reads ntp.conf" || bad "default: '$(peers)'"

reset; dhcp "192.168.1.1 192.168.1.2"
[ "$(peers)" = "-p 192.168.1.1 -p 192.168.1.2 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "lease servers first, image servers as fallback" || bad "lease: '$(peers)'"

reset; printf 'server 10.0.0.5\n' > "$NTP_CONF"; dhcp "192.168.1.1"
[ -z "$(peers)" ] && ok "an owner-changed ntp.conf wins over the lease" || bad "manual: '$(peers)'"

reset; rm -f "$NTP_ROM_CONF"; dhcp "192.168.1.1"
[ -z "$(peers)" ] && ok "no image copy (rw root): ntp.conf as before" || bad "no rom: '$(peers)'"

reset; rm -f "$NTP_CONF"; dhcp "192.168.1.1"
[ "$(peers)" = "-p 192.168.1.1 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "a missing ntp.conf is not an owner's choice" || bad "missing conf: '$(peers)'"

reset; dhcp "192.168.1.1;reboot 300.1.1.1 1.2.3 1.2.3.4.5 ntp.example.com 01.2.3.4 1..2.3 10.0.0.9"
[ "$(cat "$NTP_DHCP")" = "$(printf '01.2.3.4\n10.0.0.9')" ] &&
	ok "only dotted IPv4 addresses are stored" || bad "validation: $(tr '\n' ' ' < "$NTP_DHCP")"

reset; dhcp "1.1.1.1 2.2.2.2 3.3.3.3 4.4.4.4 5.5.5.5 1.1.1.1"
[ "$(wc -l < "$NTP_DHCP")" -eq 4 ] && ok "at most four servers" || bad "max: $(wc -l < "$NTP_DHCP")"

reset; dhcp "192.168.1.1 192.168.1.1"
[ "$(wc -l < "$NTP_DHCP")" -eq 1 ] && ok "duplicates dropped" || bad "dup"

reset
dhcp "192.168.1.1" && ok "a new lease list reports a change" || bad "new list not reported"
dhcp "192.168.1.1" && bad "an unchanged list reported a change" || ok "an unchanged renew is no change"
dhcp "192.168.1.9" && ok "a different list reports a change" || bad "changed list not reported"
dhcp "" && ok "a lease without option 42 clears the stored list" || bad "empty list"
[ -e "$NTP_DHCP" ] && bad "file kept" || ok "nothing stored without option 42"
[ -z "$(peers)" ] && ok "and ntpd falls back to ntp.conf" || bad "fallback: '$(peers)'"

reset; dhcp "192.168.1.1"
sh "$S" clear && ok "clear after a lease reports a change" || bad "clear"
sh "$S" clear && bad "clear with nothing stored reported a change" || ok "clear twice is no change"

reset; printf 'not-an-ip\n;rm -rf /\n' > "$NTP_DHCP"
[ -z "$(peers)" ] && ok "a tampered store yields no peers" || bad "tampered: '$(peers)'"

[ "$fails" -eq 0 ] && echo "All ntp-peers checks passed." || { echo "$fails failed"; exit 1; }
