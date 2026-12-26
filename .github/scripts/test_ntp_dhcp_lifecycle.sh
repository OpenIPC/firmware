#!/bin/sh
# ntp-dhcp over a whole boot and lease life: the package's udhcpc hook,
# ntp-peers and the real S49ntpd, with busybox start-stop-daemon and pidof
# (as on the camera) and a stand-in ntpd that records its peers. The hook
# runs where default.script runs its drop-ins: after the one-shot ntpd -q
# has exited.
set -u
# The suite stops ntpd by name, as S49ntpd does, and S49ntpd removes
# /var/run/ntpd.pid. So it runs only in a PID namespace with a /proc of its
# own and a mount namespace with tmpfs over /run and /var/run; where it
# cannot have them it runs nothing. Unprivileged with a user namespace,
# else as root. It does not run as the namespace's init: a shell there
# reaps the orphans.
if [ -z "${NTP_TEST_NS:-}" ]; then
	hostns=$(readlink /proc/self/ns/pid)
	for u in "unshare -rpfm --mount-proc" "unshare -pfm --mount-proc"; do
		$u true 2>/dev/null || continue
		# shellcheck disable=SC2093 # on failure, the next way
		NTP_TEST_NS=$hostns exec $u sh -c 'sh "$0" "$@"; exit $?' "$0" "$@"
	done
	echo "no PID and mount namespace available: not run"
	exit 1
fi
read -r self _ < /proc/self/stat
if [ "$(readlink /proc/self/ns/pid)" = "$NTP_TEST_NS" ] || [ "$self" != "$$" ]; then
	echo "no PID namespace with its own /proc: not run"
	exit 1
fi
for d in /run /var/run; do
	[ -L "$d" ] || mount -t tmpfs tmpfs "$d" || { echo "no tmpfs over $d: not run"; exit 1; }
done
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
# start-stop-daemon; a start (-S) is held back $(cat $T/ssd_delay) s when
# that file exists, with $T/ssd_held there meanwhile
printf '#!/bin/sh\ncase " $* " in *" -S "*) [ -e "$T/ssd_delay" ] && { : > "$T/ssd_held"; sleep "$(cat "$T/ssd_delay")"; rm -f "$T/ssd_held"; } ;; esac\nexec "%s" start-stop-daemon "$@"\n' "$BB" > "$T/bin/start-stop-daemon"
printf '#!/bin/sh\necho "$*" >> "$T/log"\n' > "$T/bin/logger"
chmod +x "$T/bin/start-stop-daemon" "$T/bin/logger"
# ntpd: -q sleeps ONESHOT s and exits (the one-shot; with REEXEC it then
# becomes sleep REEXEC under the same pid); otherwise writes its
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
			/* REEXEC: the pid goes on as another program */
			if (getenv("REEXEC")) execlp("sleep", "sleep", getenv("REEXEC"), (char *)0);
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
	NTP_DHCP_D="$T/run/ntp.dhcp.d" NTP_DHCP_LOCK="$T/run/ntp-dhcp.lock" NTP_DHCP_FENCE="$T/run/ntp-dhcp.fence" NTP_ACTIVE="$T/run/ntp.active"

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
# From here every case starts from a clean state of its own (fresh): an
# earlier failure cannot decide its result. Preconditions are checked and
# reported as failures of their own.
fresh() {
	sh "$T/S49ntpd" stop >/dev/null 2>&1; stopall
	rm -f "$T"/run/ntp.dhcp.d/* "$T"/run/ntp.dhcp.d/.[!.]* "$NTP_ACTIVE" "$T/ssd_delay" "$T/nostart" "$T/hold"
	: > "$T/log"
	[ -n "${1:-}" ] || return 0
	ntpsrv="$1" interface=eth0 ntp-peers dhcp
	sh "$T/S49ntpd" start >/dev/null 2>&1; sleep 0.5
	[ "$(count)" = 1 ] && [ "$(peers_of)" = "-p $1 -p 0.pool.ntp.org -p 1.pool.ntp.org" ] ||
		bad "precondition: no daemon on $1 ('$(peers_of)')"
}
on() { [ "$(count)" = 1 ] && [ "$(peers_of)" = "-p $1 -p 0.pool.ntp.org -p 1.pool.ntp.org" ]; }
# a stand-in for a restart that holds the lock until $T/hold goes
hold() { touch "$T/hold"; ( flock 9; while [ -e "$T/hold" ]; do sleep 0.1; done ) 9>"$NTP_DHCP_LOCK" & sleep 0.3; }
lockfree() { ( flock -n 9 ) 9>"$NTP_DHCP_LOCK"; }

# 20. boot: S49ntpd starts while a late lease's one-shot runs and takes it
#     for the daemon; that lease's hook, after the one-shot, starts it
fresh
ONESHOT=2 timeout -k 2 10 ntpd -q -N -n & sleep 0.3
sh "$T/S49ntpd" start >/dev/null 2>&1; wait
[ -z "$(daemon)" ] || bad "precondition: S49ntpd start not fooled by the one-shot"
ntpsrv=192.0.2.8 interface=eth0 "$T/hook" bound; sleep 2
on 192.0.2.8 && ok "S49ntpd start fooled by a one-shot: the lease's hook starts the daemon" || bad "fooled start: $(count) '$(peers_of)'"
# 21. (finding 5) a redundant S49ntpd start between a stored lease and the
#     hook's check does not hide the change: the daemon's own arguments are
#     compared, not what the redundant start recorded
fresh 192.0.2.30
d=$(daemon)
ntpsrv=192.0.2.31 interface=eth0 ntp-peers dhcp
sh "$T/S49ntpd" start >/dev/null 2>&1; sleep 0.5
[ "$(daemon)" = "$d" ] && grep -q 192.0.2.31 "$NTP_ACTIVE" || bad "precondition: the redundant start changed the daemon or did not record"
IFACE=eth0 ONESHOT=0.2 event renew 192.0.2.31; sleep 1
on 192.0.2.31 && [ "$(daemon)" != "$d" ] &&
	ok "redundant start before the hook: restarted with the new servers" || bad "redundant start: '$(peers_of)'"
# 22. (finding 6) a lease stored while S49ntpd start has chosen its peers
#     and not yet started ntpd: the hook waits for the start, then restarts
fresh
echo 1 > "$T/ssd_delay"
sh "$T/S49ntpd" start >/dev/null 2>&1 & sleep 0.3
ntpsrv=192.0.2.10 interface=eth0 "$T/hook" renew; wait; rm -f "$T/ssd_delay"; sleep 3
on 192.0.2.10 && ok "lease during S49ntpd start: one daemon with the new servers" || bad "start race: $(count) '$(peers_of)'"
# 23. (finding 10) ntpd fails to start: the hook gives up after its attempts
#     and logs it once
fresh 192.0.2.11
touch "$T/nostart"
ntpsrv=192.0.2.12 interface=eth0 "$T/hook" renew; sleep 28
[ -z "$(daemon)" ] && [ "$(grep -c "ntpd did not start" "$T/log")" = 1 ] && lockfree &&
	ok "restart that cannot start ntpd: one log line" || bad "no start: '$(daemon)' log '$(cat "$T/log")'"
# 24. (finding 8) S49ntpd stop while the hook is still trying: the stop
#     waits for it, holds, and nothing is logged
fresh 192.0.2.11
touch "$T/nostart"
ntpsrv=192.0.2.12 interface=eth0 "$T/hook" renew; sleep 3
sh "$T/S49ntpd" stop >/dev/null 2>&1; rm -f "$T/nostart"; sleep 8
[ -z "$(daemon)" ] && [ ! -s "$T/log" ] && ! ntp-peers wanted &&
	ok "stop during the hook's attempts: ntpd stays stopped" || bad "stop race: '$(daemon)' log '$(cat "$T/log")'"
# 25. (finding 8) a restart queued behind the lock and a stop queued with
#     it: whichever runs first, no ntpd once both are done
fresh 192.0.2.40
hold
ntpsrv=192.0.2.41 interface=eth0 "$T/hook" renew
sh "$T/S49ntpd" stop >/dev/null 2>&1 & s=$!
sleep 0.5; rm -f "$T/hold"; wait $s; sleep 6
[ -z "$(daemon)" ] && ! ntp-peers wanted && lockfree &&
	ok "restart and stop queued together: ntpd stopped afterwards" || bad "queued: '$(daemon)'"
# 26. a stop after which a lease arrives: no restart, no start
fresh 192.0.2.42
sh "$T/S49ntpd" stop >/dev/null 2>&1
IFACE=eth0 ONESHOT=0.2 event renew 192.0.2.43; sleep 2
[ -z "$(daemon)" ] && ok "lease after a completed stop: ntpd stays stopped" || bad "after stop: '$(daemon)'"
# 27. a restart stuck holding the lock does not hold up a stop (sysupgrade):
#     the stop goes on after NTP_DHCP_WAIT, and the stuck restart, when it
#     goes on, is refused its start
fresh 192.0.2.44
hold
t0=$(date +%s); NTP_DHCP_WAIT=2 sh "$T/S49ntpd" stop >/dev/null 2>&1; t1=$(date +%s)
[ $((t1 - t0)) -le 5 ] && [ -z "$(daemon)" ] && grep -q "stopping without waiting" "$T/log" &&
	ok "stuck restart: the stop goes on after its wait, logged" || bad "stuck: $((t1 - t0)) s '$(daemon)' log '$(cat "$T/log")'"
NTP_DHCP_LOCKED=1 sh "$T/S49ntpd" start >/dev/null 2>&1; sleep 1
[ -z "$(daemon)" ] && ok "the stuck restart going on after the stop: no start" || bad "stuck start: '$(daemon)'"
rm -f "$T/hold"; sleep 0.5
# 31. the timeout path itself: a restart stuck holding the lock has checked
#     the marker and is inside its start (held back 2 s) when the stop
#     comes; the stop gives up waiting for the lock after 1 s, yet ntpd is
#     not running once the stop returns, nor later
fresh 192.0.2.48; stopall
hold
echo 2 > "$T/ssd_delay"
NTP_DHCP_LOCKED=1 sh "$T/S49ntpd" start >/dev/null 2>&1 & w=$!
# the start has passed its marker check and is in start-stop-daemon
i=0; while [ ! -e "$T/ssd_held" ] && [ $i -lt 50 ]; do sleep 0.05; i=$((i + 1)); done
[ -e "$T/ssd_held" ] || bad "precondition: the start never reached start-stop-daemon"
NTP_DHCP_WAIT=1 sh "$T/S49ntpd" stop >/dev/null 2>&1
a=$(count); wait $w; rm -f "$T/ssd_delay"; sleep 3
[ "$a" = 0 ] && [ "$(count)" = 0 ] && ! ntp-peers wanted && grep -q "stopping without waiting" "$T/log" &&
	ok "stop past its wait while a stuck restart starts ntpd: stopped, stays stopped" ||
	bad "timeout path: at return $a, later $(count) daemon(s), log '$(cat "$T/log")'"
rm -f "$T/hold"; sleep 0.5
# 28. a one-shot that turns zombie while the restart waits for it: no wait
#     on the zombie
fresh 192.0.2.45; stopall
ONESHOT=1 sh -c 'ntpd -q -N -n & exec sleep 20' & z=$!
sleep 0.3; ntpsrv=192.0.2.45 interface=eth0 "$T/hook" renew; sleep 4
on 192.0.2.45 && ok "one-shot turned zombie: the daemon starts at once" || bad "zombie: $(count) '$(peers_of)'"
kill $z 2>/dev/null; wait $z 2>/dev/null
# 29. a one-shot whose pid goes on as another program: not waited for
fresh 192.0.2.46; stopall
ONESHOT=1 REEXEC=20 ntpd -q -N -n & r=$!
sleep 0.3; ntpsrv=192.0.2.46 interface=eth0 "$T/hook" renew; sleep 4
on 192.0.2.46 && ok "pid of a one-shot reused: the daemon starts at once" || bad "pid reuse: $(count) '$(peers_of)'"
kill $r 2>/dev/null; wait $r 2>/dev/null
# 30. a one-shot that does not end: each wait for it is bounded; the hook
#     gives up, logs once and frees the lock
fresh 192.0.2.47; stopall
ONESHOT=120 ntpd -q -N -n & q=$!
sleep 0.3; NTP_DHCP_ONESHOT_WAIT=2 ntpsrv=192.0.2.47 interface=eth0 "$T/hook" renew; sleep 34
lockfree && [ "$(grep -c "ntpd did not start" "$T/log")" = 1 ] &&
	ok "one-shot that never ends: bounded, one log line" || bad "endless one-shot: lock $(lockfree && echo free || echo held) log '$(cat "$T/log")'"
kill $q 2>/dev/null; wait $q 2>/dev/null
# 11. without the package: S49ntpd starts ntpd on ntp.conf as before
for p in $(pidof ntpd); do kill "$p"; done; sleep 0.5
sed "s#$T/bin/ntp-peers#/nonexistent/ntp-peers#g" "$T/S49ntpd" > "$T/S49ntpd.nopkg"
sh "$T/S49ntpd.nopkg" start >/dev/null 2>&1; sleep 0.5
[ -n "$(daemon)" ] && [ -z "$(peers_of)" ] && ok "without the package: ntpd on ntp.conf" || bad "nopkg: '$(args)'"

for p in $(pidof ntpd); do kill "$p" 2>/dev/null; done; sleep 0.3
rm -f "$T/hold"; rm -rf "$T"
[ "$fails" -eq 0 ] && echo "All ntp-dhcp lifecycle checks passed." || { echo "$fails ntp-dhcp lifecycle check(s) failed"; exit 1; }
