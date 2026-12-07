#!/bin/sh
# ntp-dhcp over a whole boot and lease life: the package's udhcpc hook,
# ntp-peers and the real S49ntpd, with busybox start-stop-daemon and pidof
# (as on the camera) and a stand-in ntpd that records its peers. The hook
# runs where default.script runs its drop-ins: after the one-shot ntpd -q
# has exited.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
PKG=$ROOT/general/package/ntp-dhcp/files
HOOK=${HOOK:-$PKG/ntp-dhcp}
PEERS=${PEERS:-$PKG/ntp-peers}
INIT=${INIT:-$ROOT/general/overlay/etc/init.d/S49ntpd}
BB=${BUSYBOX:-$(command -v busybox)} || { echo "busybox needed"; exit 1; }
T=$(mktemp -d)
fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }

mkdir -p "$T/bin" "$T/etc" "$T/rom" "$T/run"
for a in start-stop-daemon pidof timeout flock; do ln -s "$BB" "$T/bin/$a"; done
# ntpd: -q sleeps ONESHOT s and exits (the one-shot); otherwise writes its
# arguments to $T/args.<pid> and waits (the daemon)
cat > "$T/ntpd.c" <<'EOF'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
int main(int argc, char **argv) {
	char path[512];
	for (int i = 1; i < argc; i++)
		if (!strcmp(argv[i], "-q")) {
			double s = atof(getenv("ONESHOT") ? getenv("ONESHOT") : "0.2");
			struct timespec t = { (time_t)s, (long)((s - (time_t)s) * 1e9) };
			nanosleep(&t, 0);
			return 0;
		}
	snprintf(path, sizeof(path), "%s/args.%d", getenv("T"), (int)getpid());
	FILE *f = fopen(path, "w");
	for (int i = 1; i < argc; i++) fprintf(f, "%s%s", i > 1 ? " " : "", argv[i]);
	fprintf(f, "\n");
	fclose(f);
	for (;;) pause();
}
EOF
${CC:-cc} -O1 -o "$T/bin/ntpd" "$T/ntpd.c" || { echo "cc needed"; exit 1; }
cp "$PEERS" "$T/bin/ntp-peers"; chmod +x "$T/bin/ntp-peers"
sed "s#^CONF=.*#CONF=$T/etc/ntp.conf#; s#^ROM_CONF=.*#ROM_CONF=$T/rom/ntp.conf#; s#/usr/sbin/ntp-peers#$T/bin/ntp-peers#g" "$INIT" > "$T/S49ntpd"
sed "s#/etc/init.d/S49ntpd#$T/S49ntpd#" "$HOOK" > "$T/hook"
chmod +x "$T/S49ntpd" "$T/hook"
grep -q "$T/bin/ntp-peers" "$T/S49ntpd" || { echo "FAIL S49ntpd has no ntp-peers line"; exit 1; }
printf 'server 0.pool.ntp.org iburst\nserver 1.pool.ntp.org iburst\n' > "$T/rom/ntp.conf"
cp "$T/rom/ntp.conf" "$T/etc/ntp.conf"
export T PATH="$T/bin:$PATH" NTP_CONF="$T/etc/ntp.conf" NTP_ROM_CONF="$T/rom/ntp.conf" \
	NTP_DHCP_D="$T/run/ntp.dhcp.d" NTP_DHCP_LOCK="$T/run/ntp-dhcp.lock" NTP_ACTIVE="$T/run/ntp.active"

# a killed ntpd stays visible to pidof until it is reaped; count live ones
daemon() { for p in $(pidof ntpd); do [ -e "$T/args.$p" ] && ! grep -q '^State:.*Z' "/proc/$p/status" 2>/dev/null && echo "$p"; done; }
args() { p=$(daemon); [ -n "$p" ] && cat "$T/args.$p"; }
peers_of() { args | sed 's/^-n -S [^ ]*//; s/^ //'; }
# udhcpc event: what default.script does for NTP (one-shot first), then
# the drop-in; then time for a background restart
NTP_DHCP="$T/run/ntp.dhcp.d/wlan0"
event() { ev=$1; shift
	case $ev in bound | renew) ONESHOT=${ONESHOT:-0.2} timeout -k 2 10 ntpd -q -N -n ;; esac
	ntpsrv="$*" interface=${IFACE:-wlan0} "$T/hook" "$ev"; sleep 1.5; }

# 1. boot: deconfig, lease with option 42 (no daemon yet: none started by
#    the hook), then S49ntpd starts the daemon with the lease's servers
event deconfig
event bound 192.0.2.1
[ -z "$(daemon)" ] && ok "boot: the hook starts no daemon" || bad "boot: daemon $(daemon) started by the hook"
sh "$T/S49ntpd" start >/dev/null 2>&1; sleep 0.5
[ "$(peers_of)" = "-p 192.0.2.1 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "S49ntpd: lease server first, image servers as fallback" || bad "start peers: '$(peers_of)'"
d1=$(daemon)
# 2. renew, same list: daemon left alone
event renew 192.0.2.1
[ "$(daemon)" = "$d1" ] && ok "renew, same list: same daemon" || bad "renew same: $(daemon) (was $d1)"
# 3. renew, changed list: restarted with it, after the one-shot (2 s here)
ONESHOT=2 event renew 192.0.2.2 192.0.2.3; sleep 1
d2=$(daemon)
[ -n "$d2" ] && [ "$d2" != "$d1" ] && [ "$(peers_of)" = "-p 192.0.2.2 -p 192.0.2.3 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "renew, changed list: a new daemon with the new servers" || bad "changed: '$(daemon)' '$(peers_of)'"
# 4. the lease is lost: list removed and the daemon restarted at once
#    without the obsolete servers (on ntp.conf); a second loss event
#    changes nothing more
event deconfig
d2b=$(daemon)
[ ! -e "$NTP_DHCP" ] && [ -n "$d2b" ] && [ "$d2b" != "$d2" ] && [ -z "$(peers_of)" ] &&
	ok "deconfig: list removed, daemon restarted without the lease's servers" || bad "deconfig: $(daemon) '$(peers_of)'"
event leasefail
[ "$(daemon)" = "$d2b" ] && ok "leasefail after deconfig: nothing left to change, no restart" || bad "leasefail: $(daemon) (was $d2b)"
# 5. the lease back: restarted with its servers again
event bound 192.0.2.2 192.0.2.3
d2=$(daemon)
[ -n "$d2" ] && [ "$d2" != "$d2b" ] && [ "$(peers_of)" = "-p 192.0.2.2 -p 192.0.2.3 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "lease regained: restarted with its servers" || bad "regained: '$(peers_of)'"
event renew 192.0.2.2 192.0.2.3
[ "$(daemon)" = "$d2" ] && ok "renew with the same list: no restart" || bad "same renew: $(daemon) (was $d2)"
# 6. renew without option 42: restarted on ntp.conf
event renew
d3=$(daemon)
[ -n "$d3" ] && [ "$d3" != "$d2" ] && [ -z "$(peers_of)" ] && ok "option 42 removed: daemon back on ntp.conf" || bad "removed: '$(peers_of)'"
# 7. malformed addresses only: as without option 42, no restart
event renew "300.1.1.1 ntp.example.com 01.2.3.4 ;reboot"
[ "$(daemon)" = "$d3" ] && [ ! -e "$NTP_DHCP" ] && ok "malformed addresses only: ignored" || bad "malformed: $(daemon)"
# 8. the owner's ntp.conf wins: servers from the lease, no peers, no restart
printf 'server 198.51.100.5\n' > "$NTP_CONF"
event bound 192.0.2.9
[ "$(daemon)" = "$d3" ] && [ -z "$(peers_of)" ] && ok "owner's ntp.conf: lease ignored, no restart" || bad "owner: '$(peers_of)'"
cp "$NTP_ROM_CONF" "$NTP_CONF"
# 9. the daemon dies: the next lease change starts none (S49ntpd's job)
for p in $(pidof ntpd); do kill "$p"; done; sleep 0.5
event renew 192.0.2.4
[ -z "$(daemon)" ] && ok "no daemon running: the hook starts none" || bad "started $(daemon)"
# 10. the hook returns at once; the restart runs in the background
sh "$T/S49ntpd" start >/dev/null 2>&1; sleep 0.5
t0=$(date +%s%N); ntpsrv="192.0.2.5" interface=wlan0 "$T/hook" renew; t1=$(date +%s%N)
[ $(( (t1 - t0) / 1000000 )) -lt 1000 ] && ok "hook returns at once" || bad "hook took $(( (t1 - t0) / 1000000 )) ms"
sleep 2; [ -n "$(daemon)" ] && ok "and a daemon runs after the restart" || bad "no daemon after restart"
# 12. dual mode: wlan0 loses its lease while eth0's servers are in use:
#     eth0's list stays; the daemon is restarted on eth0's servers only
sleep 1; IFACE=eth0 event bound 192.0.2.7; sleep 1
d4=$(daemon)
IFACE=wlan0 event leasefail; sleep 1
[ -n "$(daemon)" ] && [ "$(daemon)" != "$d4" ] && [ -e "$T/run/ntp.dhcp.d/eth0" ] &&
	[ "$(peers_of)" = "-p 192.0.2.7 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "dual: a leasefail on wlan0 keeps eth0's servers, drops wlan0's at once" || bad "dual: $(daemon) '$(peers_of)'"
# 13. both interfaces renew at the same moment with new lists: the two
#     background restarts end with exactly one daemon on the merged peers
IFACE=eth0 ntpsrv="192.0.2.21" interface=eth0 "$T/hook" renew &
IFACE=wlan0 ntpsrv="192.0.2.22" interface=wlan0 "$T/hook" renew &
wait; sleep 3
n=0; for p in $(daemon); do n=$((n + 1)); done
[ "$n" = 1 ] && [ "$(peers_of)" = "-p 192.0.2.21 -p 192.0.2.22 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "simultaneous renews: one daemon, eth0 then wlan0 servers" || bad "simultaneous: $n daemons '$(peers_of)'"
# 14. wlan0 loses its lease while eth0 keeps its own: the daemon stops
#     using wlan0's servers at once, not at the next lease event
d5=$(daemon)
IFACE=wlan0 event leasefail; sleep 1
[ -n "$(daemon)" ] && [ "$(daemon)" != "$d5" ] && [ "$(peers_of)" = "-p 192.0.2.21 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "leasefail on wlan0: restarted at once without wlan0's servers" || bad "after leasefail: '$(peers_of)'"
d6=$(daemon)
IFACE=eth0 event renew 192.0.2.21
[ "$(daemon)" = "$d6" ] && ok "then eth0 renews with the same list: no restart" || bad "eth0 renew: $(daemon) (was $d6)"
# 11. without the package: S49ntpd starts ntpd on ntp.conf as before
for p in $(pidof ntpd); do kill "$p"; done; sleep 0.5
sed "s#$T/bin/ntp-peers#/nonexistent/ntp-peers#g" "$T/S49ntpd" > "$T/S49ntpd.nopkg"
sh "$T/S49ntpd.nopkg" start >/dev/null 2>&1; sleep 0.5
[ -n "$(daemon)" ] && [ -z "$(peers_of)" ] && ok "without the package: ntpd on ntp.conf" || bad "nopkg: '$(args)'"

for p in $(pidof ntpd); do kill "$p" 2>/dev/null; done; sleep 0.3
rm -rf "$T"
[ "$fails" -eq 0 ] && echo "All ntp-dhcp lifecycle checks passed." || { echo "$fails ntp-dhcp lifecycle check(s) failed"; exit 1; }
