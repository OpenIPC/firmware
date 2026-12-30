#!/bin/bash
# Regression tests for S95majestic's supervisor: majestic started again after
# a crash, and the camera never held in a restart loop.
#
# Everything it gets wrong is silent, and on a camera nobody is watching: a
# majestic left dead after a crash (no video until a power cycle), one that
# dies at every start restarted forever, one stopped on purpose -- by
# `S95majestic stop`, by sysupgrade -- started again behind the stopper's
# back, or a stop that returns while a restart is still on its way. None of
# it happens on demand without a majestic that crashes.
#
# Run the real script in a sandbox: its paths are rewritten under $SB, its
# waits shortened, and majestic and start-stop-daemon are stubs. The stub
# start-stop-daemon does what busybox's does with the flags the script uses:
# -S runs the daemon in place, -K signals it, -t -K says whether it runs.
#
# Lightweight: pure shell, no root, runs in a few seconds.

set -u

SRC=${SRC:-general/package/majestic/files/S95majestic}
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=$((fail + 1)); }

[ -f "$SRC" ] || { echo "FAIL cannot find $SRC — run me from the repo root"; exit 1; }

SB=$(mktemp -d)
# The "stuck" majestic ignores SIGTERM, so it needs a SIGKILL to go.
trap 'pkill -f "$SB/" 2>/dev/null; pkill -KILL -f "^sleep 1000" 2>/dev/null; rm -rf "$SB"' EXIT
mkdir -p "$SB/bin" "$SB/run" "$SB/crash"

sed -e "s|DAEMON_PATH=\"/usr/bin/\$DAEMON\"|DAEMON_PATH=\"$SB/bin/majestic\"|" \
    -e "s|/var/run/|$SB/run/|g" \
    -e "s|CRASH=/etc/crash|CRASH=$SB/crash|" \
    -e "s|UPGRADE_LOCK=/tmp/sysupgrade.lock|UPGRADE_LOCK=$SB/sysupgrade.lock|" \
    -e "s|RUN_MARKER=/tmp/majestic-running|RUN_MARKER=$SB/majestic-running|" \
    -e "s|BACKOFF=\"5 30 120\"|BACKOFF=\"\${TEST_BACKOFF:-0 0 0}\"|" \
    "$SRC" > "$SB/S95majestic"
for p in 'DAEMON_PATH="/usr/bin/$DAEMON"' /var/run/ CRASH=/etc/crash UPGRADE_LOCK=/tmp/sysupgrade.lock 'BACKOFF="5 30 120"'; do
    grep -qF "$p" "$SRC" || bad "$p is gone from S95majestic; this test is testing nothing there"
done
chmod +x "$SB/S95majestic"

# majestic: counts its starts, then does what $SB/mode says -- dies of a
# signal, exits, or runs until it is stopped.
cat > "$SB/bin/majestic" <<EOF
#!/bin/sh
echo start >> "$SB/starts"
case "\$(cat "$SB/mode")" in
    segv) kill -SEGV \$\$ ;;
    abrt) kill -ABRT \$\$ ;;
    term) kill -TERM \$\$ ;;
    exit) exit 0 ;;
    exit1) exit 1 ;;
    usr2) kill -USR2 \$\$ ;;
    run) exec sleep 1000 ;;
    stuck) trap "" TERM; exec sleep 1000 ;;
esac
EOF
cat > "$SB/bin/start-stop-daemon" <<'EOF'
#!/bin/sh
mode= test= sig=TERM exe=
while [ $# -gt 0 ]; do
    case "$1" in
        -S) mode=start ;; -K) mode=stop ;; -t) test=1 ;; -q) ;;
        -s) shift; sig=$1 ;; -x) shift; exe=$1 ;; -a) shift ;;
        --) shift; break ;;
    esac
    shift
done
case "$mode" in
    start) [ -f "${SB_DIR}/slowstart" ] && sleep 1; exec "$exe" "$@" ;;
    stop)
        pids=$(pgrep -f "^/bin/sh $exe|^sleep 1000" 2>/dev/null)
        [ -n "$pids" ] || exit 1
        [ -n "$test" ] && exit 0
        kill -s "$sig" $pids 2>/dev/null
        exit 0 ;;
esac
EOF
printf '#!/bin/sh\necho "$*" >> "%s/log"\n' "$SB" > "$SB/bin/logger"
chmod +x "$SB/bin"/*
export PATH="$SB/bin:$PATH" SB_DIR="$SB"

starts() { [ -f "$SB/starts" ] && wc -l < "$SB/starts" | tr -d ' ' || echo 0; }
reset() { rm -f "$SB/starts" "$SB/log" "$SB/crash"/* "$SB/sysupgrade.lock" "$SB/run"/*; echo "$1" > "$SB/mode"; }
supervise() { timeout 20 sh "$SB/S95majestic" supervise; }

# 1. A majestic that dies at every start: started again, then given up on.
reset segv
supervise
if [ "$(starts)" = 5 ] && [ -f "$SB/crash/majestic.loop" ]; then
    ok "a majestic that crashes at every start is run five times, then left stopped"
else
    bad "crash loop: $(starts) starts, loop note: $(ls "$SB/crash")"
fi
grep -q '^signal=11$' "$SB/crash/majestic.loop" 2>/dev/null && grep -q '^crashes=5$' "$SB/crash/majestic.loop" \
    && grep -q '^utc=' "$SB/crash/majestic.loop" \
    && ok "the loop note says how often, by what signal and when" || bad "loop note: $(cat "$SB/crash/majestic.loop" 2>/dev/null)"
grep -q 'not starting it again' "$SB/log" 2>/dev/null && ok "and the log says so" || bad "log: $(cat "$SB/log" 2>/dev/null)"
[ ! -f "$SB/run/majestic-supervise.pid" ] && ok "the supervisor leaves no pid behind" || bad "pid file left"

# 2. An abort is a crash too.
reset abrt
supervise
[ "$(starts)" = 5 ] && grep -q '^signal=6$' "$SB/crash/majestic.loop" && ok "SIGABRT is restarted like SIGSEGV" \
    || bad "abort: $(starts) starts"

# 3. Stopped on purpose, or ending by itself: never started again.
for m in term exit; do
    reset $m
    supervise
    [ "$(starts)" = 1 ] && [ ! -f "$SB/crash/majestic.loop" ] && ok "a majestic that ends with '$m' is not started again" \
        || bad "$m: $(starts) starts"
done

# 3b. ...and an end that is not restarted says so, unless it was a stop.
for m in exit:'exited with status 0' exit1:'exited with status 1' usr2:'ended by signal 12'; do
    reset "${m%%:*}"
    supervise
    grep -q "${m#*:}; not starting it again" "$SB/log" 2>/dev/null \
        && ok "a majestic that ends with '${m%%:*}' leaves '${m#*:}' in the log" || bad "${m%%:*}: log: $(cat "$SB/log" 2>/dev/null)"
done
reset term
supervise
[ ! -s "$SB/log" ] && ok "an end by SIGTERM, someone stopping it, logs nothing" || bad "term logged: $(cat "$SB/log")"

# 4. An upgrade has the camera: a crash then is left to it.
reset segv
touch "$SB/sysupgrade.lock"
supervise
[ "$(starts)" = 0 ] && [ ! -f "$SB/crash/majestic.loop" ] && ok "during an upgrade majestic is not started" \
    || bad "upgrade: $(starts) starts"
# ...nor when the upgrade begins while the supervisor waits after a crash.
reset segv
(sleep 1; touch "$SB/sysupgrade.lock") &
TEST_BACKOFF="2" supervise
[ "$(starts)" = 1 ] && ok "an upgrade that begins during the wait is not started over" || bad "upgrade in the wait: $(starts) starts"

# 5. start and stop: the supervisor goes with majestic, and the pid with it.
reset run
echo "utc=2026-01-01 00:00:00" > "$SB/crash/majestic.loop"
sh "$SB/S95majestic" start > /dev/null
for _ in $(seq 50); do [ "$(starts)" -ge 1 ] && break; sleep 0.1; done
sleep 0.3
[ ! -f "$SB/crash/majestic.loop" ] && ok "a start clears the note that the last run was given up on" || bad "loop note survived a start"
pgrep -f "$SB/S95majestic supervise" > /dev/null && ok "start leaves a supervisor running majestic" || bad "no supervisor after start"
out=$(sh "$SB/S95majestic" start)
[ "$out" = "Starting majestic: OK (already running)" ] && ok "a second start starts nothing" || bad "second start: $out"
sh "$SB/S95majestic" stop > /dev/null
sleep 0.5
if ! pgrep -f "$SB/S95majestic supervise" > /dev/null && ! pgrep -f "^sleep 1000" > /dev/null && [ "$(starts)" = 1 ]; then
    ok "stop ends the supervisor and majestic, and nothing starts it again"
else
    bad "after stop: supervisor $(pgrep -f "$SB/S95majestic supervise"), starts $(starts)"
fi
[ ! -f "$SB/run/majestic-supervise.pid" ] && ok "stop removes the supervisor's pid" || bad "pid file left after stop"
[ ! -s "$SB/log" ] && ok "and a stop leaves nothing in the log" || bad "stop logged: $(cat "$SB/log")"

# 6. A stop while it waits to start majestic again ends the wait.
reset segv
TEST_BACKOFF="30" sh "$SB/S95majestic" start > /dev/null
for _ in $(seq 50); do [ "$(starts)" -ge 1 ] && break; sleep 0.1; done
sleep 0.3
t0=$(date +%s)
sh "$SB/S95majestic" stop > /dev/null
sleep 0.5
if ! pgrep -f "$SB/S95majestic supervise" > /dev/null && [ $(( $(date +%s) - t0 )) -lt 5 ] && [ "$(starts)" = 1 ]; then
    ok "a stop during the wait after a crash ends it at once"
else
    bad "stop during the wait: supervisor $(pgrep -f "$SB/S95majestic supervise"), starts $(starts)"
fi

# 7. A pid file left by something else is not the supervisor.
reset run
sleep 999 &
other=$!
echo "$other" > "$SB/run/majestic-supervise.pid"
sh "$SB/S95majestic" stop > /dev/null
kill -0 "$other" 2>/dev/null && ok "stop does not kill whatever reused the supervisor's pid" || bad "stop killed pid $other"
kill "$other" 2>/dev/null

# 8. Nor whatever reused it with "supervise" at the end of its arguments.
sh -c 'sleep 998; :' other supervise &
other=$!
echo "$other" > "$SB/run/majestic-supervise.pid"
sh "$SB/S95majestic" stop > /dev/null
kill -0 "$other" 2>/dev/null && ok "nor one whose last argument is supervise" || bad "stop killed pid $other"
# Its sleep too: left behind, it would hold this script's output open.
pkill -P "$other" 2>/dev/null
kill "$other" 2>/dev/null

# 9. Two starts at once, then a stop: nothing is left to start majestic.
reset run
sh "$SB/S95majestic" start > /dev/null &
sh "$SB/S95majestic" start > /dev/null &
wait
sh "$SB/S95majestic" stop > /dev/null
sleep 0.5
if ! pgrep -f "$SB/S95majestic supervise" > /dev/null && ! pgrep -f "^sleep 1000" > /dev/null; then
    ok "two starts at once leave one supervisor, which a stop ends"
else
    bad "after two starts and a stop: supervisors $(pgrep -f "$SB/S95majestic supervise" | tr '\n' ' ')"
fi

# 10. A stop at once after a start finds the supervisor.
reset run
sh "$SB/S95majestic" start > /dev/null; sh "$SB/S95majestic" stop > /dev/null
sleep 1
! pgrep -f "$SB/S95majestic supervise" > /dev/null && ! pgrep -f "^sleep 1000" > /dev/null \
    && ok "a stop right after a start leaves nothing running" || bad "start then stop left something running"

# 11. A lock left with no pid -- its start or stop killed between mkdir and
#     writing its pid -- is taken over after a short grace, not waited on
#     forever (#2630).
reset run
mkdir -p "$SB/run/majestic-supervise.pid.lock"
if timeout 15 sh "$SB/S95majestic" start > /dev/null; then
    ok "a lock its owner never wrote a pid into is taken over"
else
    bad "start waited on a pid-less lock"
    rm -rf "$SB/run/majestic-supervise.pid.lock"      # or the stop below waits on it too
fi
timeout 30 sh "$SB/S95majestic" stop > /dev/null
sleep 0.5

# 12. A stop that lands while the supervisor is launching majestic, then a start
#     at once: one supervisor, one majestic, and the pid file names the live
#     supervisor -- the old one neither leaves majestic unwatched nor removes
#     the new one's pid file (#2630).
reset run
touch "$SB/slowstart"
sh "$SB/S95majestic" start > /dev/null
sleep 0.3                       # inside the slowed launch
sh "$SB/S95majestic" stop > /dev/null
sh "$SB/S95majestic" start > /dev/null
rm -f "$SB/slowstart"
sleep 2
sups=$(pgrep -f "$SB/S95majestic supervise" | wc -l)
daemons=$(pgrep -f "^sleep 1000" | wc -l)
named=$(cat "$SB/run/majestic-supervise.pid" 2>/dev/null)
if [ "$sups" = 1 ] && [ "$daemons" = 1 ] && [ -n "$named" ] && kill -0 "$named" 2>/dev/null &&
    pgrep -f "$SB/S95majestic supervise" | grep -qx "$named"; then
    ok "a stop during a launch, then a start: one supervisor, one majestic, and its pid file"
else
    bad "stop during launch then start: supervisors $sups, daemons $daemons, pid file '$named'"
fi
sh "$SB/S95majestic" stop > /dev/null
sleep 0.5

# 13. A majestic that ignores SIGTERM -- stopped, or wedged in its own code --
#     is killed, and nothing starts it again: also when the pid file no longer
#     names the supervisor, which would otherwise read the SIGKILL as a crash.
for lose in no yes; do
    reset stuck
    sh "$SB/S95majestic" start > /dev/null
    for _ in $(seq 50); do [ "$(starts)" -ge 1 ] && break; sleep 0.1; done
    sleep 0.3
    [ $lose = yes ] && rm -f "$SB/run/majestic-supervise.pid"
    out=$(sh "$SB/S95majestic" stop)
    sleep 3
    if [ "$out" = "Stopping majestic: OK" ] && ! pgrep -f "^sleep 1000" > /dev/null \
        && ! pgrep -f "$SB/S95majestic supervise" > /dev/null && [ "$(starts)" = 1 ] \
        && grep -q 'sending SIGKILL' "$SB/log" 2>/dev/null; then
        ok "a majestic that ignores SIGTERM is killed and not started again (pid file lost: $lose)"
    else
        bad "stuck, pid file lost $lose: '$out', starts $(starts), supervisors $(pgrep -f "$SB/S95majestic supervise" | tr '\n' ' ')"
    fi
done

# 14. ...and a restart of it ends with one supervisor and one majestic.
reset stuck
sh "$SB/S95majestic" start > /dev/null
for _ in $(seq 50); do [ "$(starts)" -ge 1 ] && break; sleep 0.1; done
sleep 0.3
echo run > "$SB/mode"             # the majestic restart starts behaves
sh "$SB/S95majestic" restart > /dev/null
sleep 2
sups=$(pgrep -f "$SB/S95majestic supervise" | wc -l)
daemons=$(pgrep -f "^sleep 1000" | wc -l)
[ "$sups" = 1 ] && [ "$daemons" = 1 ] && [ "$(starts)" = 2 ] \
    && ok "a restart of a majestic that ignores SIGTERM leaves one supervisor and one majestic" \
    || bad "restart of a stuck majestic: supervisors $sups, daemons $daemons, starts $(starts)"
sh "$SB/S95majestic" stop > /dev/null
sleep 0.5

# 15. A restart typed in the WebUI's console, which majestic serves: the stop
#     takes the terminal away, so SIGHUP arrives and every echo fails after it.
#     /dev/full stands for that terminal.
reset run
sh "$SB/S95majestic" start > /dev/null
for _ in $(seq 50); do [ "$(starts)" -ge 1 ] && break; sleep 0.1; done
sh "$SB/S95majestic" restart > /dev/full 2>&1 &
restart=$!
sleep 0.5
kill -HUP "$restart" 2>/dev/null || bad "the restart was over before the hangup; this tests nothing"
wait "$restart"
sleep 1
daemons=$(pgrep -f "^sleep 1000" | wc -l)
[ "$daemons" = 1 ] && [ "$(starts)" = 2 ] \
    && ok "a restart whose terminal goes away with majestic still starts it again" \
    || bad "restart after a hangup: daemons $daemons, starts $(starts)"
sh "$SB/S95majestic" stop > /dev/null
sleep 0.5

[ "$fail" -eq 0 ] && echo "all passed" || echo "$fail failed"
exit "$fail"
