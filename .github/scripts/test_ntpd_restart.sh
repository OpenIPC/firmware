#!/bin/sh
# The NTP part of udhcpc's renew/bound hook against the real S49ntpd and
# busybox start-stop-daemon, with a stand-in ntpd: a changed server list
# must leave a running daemon behind, an unchanged one must leave the old
# daemon alone, and at boot (no daemon yet) nothing is started.
# The one-shot's start is delayed as on a slow camera: with the restart
# begun beside the one-shot, S49ntpd took the one-shot for its daemon and
# none was left once it exited.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
HOOK=${HOOK:-$ROOT/general/overlay/usr/share/udhcpc/default.script}
INIT=${INIT:-$ROOT/general/overlay/etc/init.d/S49ntpd}
BB=$(command -v busybox) || { echo "busybox needed"; exit 1; }
T=$(mktemp -d)
fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }

mkdir -p "$T/bin"
for a in start-stop-daemon pidof timeout sleep; do ln -s "$BB" "$T/bin/$a"; done
# ntpd: -q sleeps ONESHOT seconds (the one-shot), anything else waits (the daemon)
cat > "$T/ntpd.c" <<'EOF'
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
int main(int argc, char **argv) {
	for (int i = 1; i < argc; i++)
		if (!strcmp(argv[i], "-q")) {
			double s = atof(getenv("ONESHOT") ? getenv("ONESHOT") : "1");
			struct timespec t = { (time_t)s, (long)((s - (time_t)s) * 1e9) };
			nanosleep(&t, 0);
			return 0;
		}
	for (;;) pause();
}
EOF
${CC:-cc} -O1 -o "$T/bin/ntpd" "$T/ntpd.c" || { echo "cc needed"; exit 1; }
# ntp-peers: "dhcp" reports a changed (0) or unchanged (1) list; the peer
# list itself comes late, as from the shell script on a slow camera
cat > "$T/bin/ntp-peers" <<'EOF'
#!/bin/sh
[ "${1:-}" = dhcp ] && exit "$CHANGED"
sleep 0.5
echo "-p 192.0.2.1"
EOF
chmod +x "$T/bin/ntp-peers"
sed "s#^CONF=.*#CONF=$T/ntp.conf#; s#^ROM_CONF=.*#ROM_CONF=$T/rom.conf#" "$INIT" > "$T/S49ntpd"
chmod +x "$T/S49ntpd"
# the hook's NTP lines: from the first (change detection) to the one-shot
# and the restart's fi, in whichever order the hook has them
awk '!on && (/^[[:space:]]*ntp_changed=$/ || /ntp-peers dhcp/) { on = 1 }
	on { print }
	on && /timeout -k 2 10 ntpd -q/ { q = 1 }
	on && /S49ntpd restart/ { r = 1; next }
	on && r && /^[[:space:]]*fi$/ { f = 1 }
	q && f { exit }' "$HOOK" |
	sed "s#/etc/init.d/S49ntpd#$T/S49ntpd#" > "$T/hook.sh"
grep -q 'timeout -k 2 10 ntpd -q' "$T/hook.sh" && grep -q 'S49ntpd restart' "$T/hook.sh" ||
	{ echo "FAIL hook lines not found in $HOOK"; exit 1; }
awk '/timeout -k 2 10 ntpd -q/ { q = NR } /S49ntpd restart/ { r = NR } END { exit !(q && r && q < r) }' "$T/hook.sh" &&
	ok "the restart comes after the one-shot" || bad "the restart comes before the one-shot"

export PATH="$T/bin:$PATH"
daemons() { for p in $(pidof ntpd); do grep -q -- '-q' "/proc/$p/cmdline" 2>/dev/null || echo "$p"; done; }
cleanup() { for p in $(pidof ntpd); do kill "$p" 2>/dev/null; done; sleep 1; }
# run the hook lines as the hook shell would, then wait out the background restart
renew() { CHANGED=$1 ONESHOT=$2 sh "$T/hook.sh" >/dev/null 2>&1; sleep 4; }

for oneshot in 0.2 2; do
	cleanup; sh "$T/S49ntpd" start >/dev/null 2>&1; sleep 1; old=$(daemons)
	renew 0 "$oneshot"; new=$(daemons)
	[ -n "$new" ] && [ "$new" != "$old" ] && ok "changed list, ${oneshot}s one-shot: a new daemon runs" ||
		bad "changed list, ${oneshot}s one-shot: daemon '$new' (was $old)"
done

cleanup; sh "$T/S49ntpd" start >/dev/null 2>&1; sleep 1; old=$(daemons)
renew 1 0.2; new=$(daemons)
[ -n "$old" ] && [ "$new" = "$old" ] && ok "unchanged list: the daemon is left alone" || bad "unchanged: '$new' (was $old)"

cleanup
renew 0 0.2; new=$(daemons)
[ -z "$new" ] && ok "no daemon yet (boot): none started here" || bad "boot: daemon '$new' started"

cleanup
rm -rf "$T"
[ "$fails" -eq 0 ] && echo "All ntpd restart checks passed." || { echo "$fails ntpd restart check(s) failed"; exit 1; }
