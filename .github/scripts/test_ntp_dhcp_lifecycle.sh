#!/bin/sh
# ntp-dhcp over a whole boot and lease life: the package's udhcpc hook,
# ntp-peers and the real S49ntpd, with busybox start-stop-daemon and pidof
# (as on the camera) and a stand-in ntpd that records its peers. The hook
# runs where default.script runs its drop-ins: after the one-shot ntpd -q
# has exited.
set -u
# The suite finds and stops ntpd by name, as S49ntpd does: in a PID
# namespace of its own it sees only its stand-ins. Without one it refuses
# to run beside another ntpd rather than stop it. The suite does not run as
# the namespace's init: a shell there reaps its orphans.
if [ -z "${NTP_TEST_NS:-}" ] && unshare -rpf --mount-proc true 2>/dev/null; then
	NTP_TEST_NS=1 exec unshare -rpf --mount-proc sh -c 'sh "$0" "$@"; exit $?' "$0" "$@"
fi
if [ -n "$(pidof ntpd 2>/dev/null)" ]; then
	echo "an ntpd runs here and no PID namespace is available: not run"
	exit 1
fi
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
for a in pidof timeout flock tr; do ln -s "$BB" "$T/bin/$a"; done
# start-stop-daemon, held back SSD_DELAY s when that file exists
printf '#!/bin/sh\n[ -e "$T/ssd_delay" ] && sleep "$(cat "$T/ssd_delay")"\nexec "%s" start-stop-daemon "$@"\n' "$BB" > "$T/bin/start-stop-daemon"
printf '#!/bin/sh\necho "$*" >> "$T/log"\n' > "$T/bin/logger"
chmod +x "$T/bin/start-stop-daemon" "$T/bin/logger"
# ntpd: -q sleeps ONESHOT s and exits (the one-shot); otherwise writes its
# arguments to $T/args.<pid> and waits (the daemon), or with $T/nostart
# exits at once (a daemon that fails)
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
	snprintf(path, sizeof(path), "%s/nostart", getenv("T"));
	if (!access(path, F_OK)) return 1;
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
# 4. the lease is lost: list removed, the daemon is not restarted (a new
#    lease's one-shot may follow at once); a second loss event neither
event deconfig
[ ! -e "$NTP_DHCP" ] && [ "$(daemon)" = "$d2" ] &&
	ok "deconfig: list removed, daemon left alone" || bad "deconfig: $(daemon) (was $d2) list $(cat "$NTP_DHCP" 2>/dev/null)"
event leasefail
[ "$(daemon)" = "$d2" ] && ok "leasefail after deconfig: no restart" || bad "leasefail: $(daemon) (was $d2)"
# 5. the same lease back: the daemon already has its servers
event bound 192.0.2.2 192.0.2.3
[ "$(daemon)" = "$d2" ] && [ "$(peers_of)" = "-p 192.0.2.2 -p 192.0.2.3 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "lease regained with the same servers: daemon left alone" || bad "regained: $(daemon) '$(peers_of)'"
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
# 9. the daemon dies while S49ntpd wants it: the next lease event starts it
for p in $(pidof ntpd); do kill "$p"; done; sleep 0.5
event renew 192.0.2.4
[ -n "$(daemon)" ] && [ "$(peers_of)" = "-p 192.0.2.4 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "daemon gone: the next lease starts it with its servers" || bad "gone: '$(daemon)' '$(peers_of)'"
# 10. the hook returns at once; the restart runs in the background
t0=$(date +%s%N); ntpsrv="192.0.2.5" interface=wlan0 "$T/hook" renew; t1=$(date +%s%N)
[ $(( (t1 - t0) / 1000000 )) -lt 1000 ] && ok "hook returns at once" || bad "hook took $(( (t1 - t0) / 1000000 )) ms"
sleep 2; [ -n "$(daemon)" ] && ok "and a daemon runs after the restart" || bad "no daemon after restart"
# 12. dual mode: wlan0 loses its lease while eth0's servers are in use:
#     eth0's list stays, wlan0's goes; the daemon drops wlan0's servers at
#     eth0's next lease event
sleep 1; IFACE=eth0 event bound 192.0.2.7; sleep 1
d4=$(daemon)
IFACE=wlan0 event leasefail; sleep 1
[ "$(daemon)" = "$d4" ] && [ -e "$T/run/ntp.dhcp.d/eth0" ] && [ ! -e "$NTP_DHCP" ] &&
	ok "dual: a leasefail on wlan0 keeps eth0's list, removes wlan0's, no restart" || bad "dual: $(daemon) (was $d4)"
IFACE=eth0 event renew 192.0.2.7
[ -n "$(daemon)" ] && [ "$(daemon)" != "$d4" ] && [ "$(peers_of)" = "-p 192.0.2.7 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "dual: eth0's renew restarts the daemon without wlan0's servers" || bad "dual renew: $(daemon) '$(peers_of)'"
# 13. both interfaces renew at the same moment with new lists: the two
#     background restarts end with exactly one daemon on the merged peers
IFACE=eth0 ntpsrv="192.0.2.21" interface=eth0 "$T/hook" renew &
IFACE=wlan0 ntpsrv="192.0.2.22" interface=wlan0 "$T/hook" renew &
wait; sleep 3
n=0; for p in $(daemon); do n=$((n + 1)); done
[ "$n" = 1 ] && [ "$(peers_of)" = "-p 192.0.2.21 -p 192.0.2.22 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "simultaneous renews: one daemon, eth0 then wlan0 servers" || bad "simultaneous: $n daemons '$(peers_of)'"
# 14. wlan0 loses its lease while eth0 keeps its own: no restart then;
#     eth0's next renew drops wlan0's servers; the one after changes nothing
d5=$(daemon)
IFACE=wlan0 event leasefail; sleep 1
[ "$(daemon)" = "$d5" ] && ok "leasefail on wlan0: no restart" || bad "after leasefail: $(daemon) (was $d5)"
IFACE=eth0 event renew 192.0.2.21
d6=$(daemon)
[ -n "$d6" ] && [ "$d6" != "$d5" ] && [ "$(peers_of)" = "-p 192.0.2.21 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "then eth0 renews: restarted without wlan0's servers" || bad "eth0 renew: '$(peers_of)'"
IFACE=eth0 event renew 192.0.2.21
[ "$(daemon)" = "$d6" ] && ok "and renews again with the same list: no restart" || bad "eth0 renew 2: $(daemon) (was $d6)"
# 15. timing as on the camera (CP3, 2026-12-13): udhcpc sends deconfig and
#     less than a second later the new lease, whose one-shot ntpd -q (10 s
#     there, unreachable pool; 2 s here) has the daemon's name. A restart
#     started on deconfig met it: S49ntpd's start took the one-shot for the
#     daemon ("already running"), and once it exited no ntpd was left.
stopall() { for p in $(pidof ntpd); do kill "$p"; done; sleep 0.5; }
cycle() { ntpsrv= interface=wlan0 "$T/hook" deconfig; sleep 0.3; ONESHOT=2 event bound "$@"; sleep 2; }
count() { n=0; for p in $(daemon); do n=$((n + 1)); done; echo $n; }
stopall; rm -f "$T"/run/ntp.dhcp.d/* "$NTP_ACTIVE"
# boot without option 42: no list, the hook starts nothing, ntpd on ntp.conf
event deconfig; event bound
[ ! -e "$NTP_DHCP" ] && [ -z "$(daemon)" ] && ok "boot without option 42: no list, no daemon from the hook" || bad "boot no 42: $(daemon)"
sh "$T/S49ntpd" start >/dev/null 2>&1; sleep 0.5
[ -n "$(daemon)" ] && [ -z "$(peers_of)" ] && ok "boot without option 42: S49ntpd starts ntpd on ntp.conf" || bad "boot no 42 start: '$(peers_of)'"
# the first lease only after S49ntpd (the CP3 cold boot): restarted with it
ONESHOT=2 event bound 192.0.2.161; sleep 2
[ "$(count)" = 1 ] && [ "$(peers_of)" = "-p 192.0.2.161 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "lease after S49ntpd: one daemon with its server" || bad "late lease: $(count) '$(peers_of)'"
d7=$(daemon)
cycle 192.0.2.161
[ "$(count)" = 1 ] && [ "$(daemon)" = "$d7" ] &&
	ok "deconfig and the same lease at once: the daemon survives" || bad "same-lease cycle: $(count) daemons, active '$(cat "$NTP_ACTIVE")'"
cycle 192.0.2.162
[ "$(count)" = 1 ] && [ "$(peers_of)" = "-p 192.0.2.162 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "deconfig and a changed lease at once: one daemon with the new server" || bad "changed cycle: $(count) '$(peers_of)'"
cycle
[ "$(count)" = 1 ] && [ -z "$(peers_of)" ] &&
	ok "deconfig and a lease without option 42 at once: one daemon on ntp.conf" || bad "no-42 cycle: $(count) '$(peers_of)'"
# 16. the daemon gone for another reason: the next lease starts it with
#     the current servers, and the next same-list renew leaves it alone
stopall
ONESHOT=0.2 event renew 192.0.2.163; sleep 1
d8=$(daemon)
[ -n "$d8" ] && [ "$(peers_of)" = "-p 192.0.2.163 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "daemon gone: a lease brings it back with the current servers" || bad "recovered: '$(peers_of)'"
ONESHOT=0.2 event renew 192.0.2.163
[ "$(daemon)" = "$d8" ] && ok "then a renew with the same list: no restart" || bad "after recovery: $(daemon) (was $d8)"
# 17. two interfaces: eth0's restart for a new server, and 0.3 s later
#     wlan0's lease with its one-shot (2 s), which S49ntpd's start takes for
#     the daemon: the restart waits it out and starts again; one daemon on
#     both interfaces' servers
rm -f "$T"/run/ntp.dhcp.d/*; ntpsrv=192.0.2.161 interface=wlan0 ntp-peers dhcp
stopall; sh "$T/S49ntpd" start >/dev/null 2>&1; sleep 0.5
ntpsrv=192.0.2.7 interface=eth0 "$T/hook" renew; sleep 0.3
ONESHOT=2 event bound 192.0.2.161; sleep 6
[ "$(count)" = 1 ] && [ "$(peers_of)" = "-p 192.0.2.7 -p 192.0.2.161 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "eth0 restart meets wlan0's one-shot: one daemon on both servers" || bad "dual overlap: $(count) '$(peers_of)'"
# 18. boot with two interfaces: wlan0's one-shot runs while eth0's lease
#     comes in, before S49ntpd: the one-shot is not taken for a daemon to
#     restart, so the hook starts none
stopall; rm -f "$T"/run/ntp.dhcp.d/* "$NTP_ACTIVE"
ONESHOT=2 timeout -k 2 10 ntpd -q -N -n & sleep 0.3
ntpsrv=192.0.2.7 interface=eth0 "$T/hook" bound; wait; sleep 3
[ -z "$(daemon)" ] && ok "boot, another interface's one-shot running: the hook starts no daemon" || bad "boot dual: $(daemon)"
# 19. S49ntpd stop is the owner's: later leases, changed or not, start none
sh "$T/S49ntpd" start >/dev/null 2>&1; sleep 0.5
sh "$T/S49ntpd" stop >/dev/null 2>&1
IFACE=eth0 ONESHOT=0.2 event renew 192.0.2.8; sleep 1
IFACE=eth0 ONESHOT=0.2 event renew 192.0.2.8; sleep 1
[ -z "$(daemon)" ] && ok "after S49ntpd stop: leases start no daemon" || bad "stopped: $(daemon)"
# 20. boot: S49ntpd starts while a late lease's one-shot runs and takes it
#     for the daemon; that lease's hook, after the one-shot, starts it
rm -f "$T"/run/ntp.dhcp.d/*
ONESHOT=2 timeout -k 2 10 ntpd -q -N -n & sleep 0.3
sh "$T/S49ntpd" start >/dev/null 2>&1; wait
[ -z "$(daemon)" ] && ntpsrv=192.0.2.8 interface=eth0 "$T/hook" bound; sleep 2
[ "$(count)" = 1 ] && [ "$(peers_of)" = "-p 192.0.2.8 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "S49ntpd start fooled by a one-shot: the lease's hook starts the daemon" || bad "fooled start: $(count) '$(peers_of)'"
# 21. a redundant S49ntpd start between a stored lease and the hook's check
#     does not hide the change: the daemon's own arguments are compared
d9=$(daemon)
ntpsrv=192.0.2.9 interface=eth0 ntp-peers dhcp
sh "$T/S49ntpd" start >/dev/null 2>&1
IFACE=eth0 ONESHOT=0.2 event renew 192.0.2.9; sleep 1
[ -n "$d9" ] && [ "$(count)" = 1 ] && [ "$(daemon)" != "$d9" ] && [ "$(peers_of)" = "-p 192.0.2.9 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "redundant start before the hook: restarted with the new servers" || bad "redundant start: '$(peers_of)'"
# 22. a lease stored while S49ntpd start has chosen its peers and not yet
#     started ntpd: the hook waits for the start, then restarts
stopall; sh "$T/S49ntpd" stop >/dev/null 2>&1
echo 1 > "$T/ssd_delay"
sh "$T/S49ntpd" start >/dev/null 2>&1 & sleep 0.3
ntpsrv=192.0.2.10 interface=eth0 "$T/hook" renew; wait; rm -f "$T/ssd_delay"; sleep 3
[ "$(count)" = 1 ] && [ "$(peers_of)" = "-p 192.0.2.10 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] &&
	ok "lease during S49ntpd start: one daemon with the new servers" || bad "start race: $(count) '$(peers_of)'"
# 23. ntpd fails to start: the hook gives up after its attempts and logs it
: > "$T/log"; touch "$T/nostart"
ntpsrv=192.0.2.11 interface=eth0 "$T/hook" renew; sleep 28
[ -z "$(daemon)" ] && grep -q "ntpd did not start" "$T/log" &&
	ok "restart that cannot start ntpd: one log line" || bad "no start: '$(daemon)' log '$(cat "$T/log")'"
# 24. S49ntpd stop while the hook is still trying: the stop holds, no log
: > "$T/log"
ntpsrv=192.0.2.12 interface=eth0 "$T/hook" renew; sleep 3
sh "$T/S49ntpd" stop >/dev/null 2>&1; rm -f "$T/nostart"; sleep 8
[ -z "$(daemon)" ] && [ ! -s "$T/log" ] && ! ntp-peers wanted &&
	ok "stop during the hook's attempts: ntpd stays stopped" || bad "stop race: '$(daemon)' log '$(cat "$T/log")'"
# 11. without the package: S49ntpd starts ntpd on ntp.conf as before
for p in $(pidof ntpd); do kill "$p"; done; sleep 0.5
sed "s#$T/bin/ntp-peers#/nonexistent/ntp-peers#g" "$T/S49ntpd" > "$T/S49ntpd.nopkg"
sh "$T/S49ntpd.nopkg" start >/dev/null 2>&1; sleep 0.5
[ -n "$(daemon)" ] && [ -z "$(peers_of)" ] && ok "without the package: ntpd on ntp.conf" || bad "nopkg: '$(args)'"

for p in $(pidof ntpd); do kill "$p" 2>/dev/null; done; sleep 0.3
rm -rf "$T"
[ "$fails" -eq 0 ] && echo "All ntp-dhcp lifecycle checks passed." || { echo "$fails ntp-dhcp lifecycle check(s) failed"; exit 1; }
