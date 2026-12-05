#!/bin/sh
# status-led against a fake LED class tree and a two-LED test map; the boot's
# first state from S01status-led; the lease states from the udhcpc hook.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SRC=${SRC:-$ROOT/general/overlay/usr/sbin/status-led}
INIT=${INIT:-$ROOT/general/overlay/etc/init.d/S01status-led}
HOOK=${HOOK:-$ROOT/general/overlay/usr/share/udhcpc/default.script.d/status-led}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }

# a board map in the format a device profile ships as /etc/default/status-led
cat > "$T/map" <<'EOF'
LEDS="blue:status red:status"
STATE_booting="red:status=on"
STATE_provisioning="blue:status=blink:200:200"
STATE_connecting="red:status=blink:200:200"
STATE_online="blue:status=on"
STATE_offline="red:status=blink:1000:1000"
STATE_upgrade="blue:status=blink:1000:1000"
STATE_button_reboot="red:status=blink:100:100"
STATE_button_reset="blue:status=blink:100:100 red:status=blink:100:100"
STATE_upgrade_writing="red:status=on blue:status=blink:100:100"
STATE_upgrade_done="blue:status=on"
EOF
for l in blue:status red:status; do
	mkdir -p "$T/leds/$l"; echo none > "$T/leds/$l/trigger"
	echo 0 > "$T/leds/$l/brightness"; echo 1 > "$T/leds/$l/max_brightness"
done
export STATUS_LED_SYSFS="$T/leds" STATUS_LED_STATE="$T/state" STATUS_LED_HOLD="$T/hold" STATUS_LED_CONF="$T/map"
rd() { cat "$T/leds/$1:status/$2"; }
# is LED trigger brightness|on/off
is() {
	[ "$(rd "$1" trigger)" = "$2" ] || return 1
	if [ "$2" = none ]; then [ "$(rd "$1" brightness)" = "$3" ]
	else [ "$(rd "$1" delay_on)/$(rd "$1" delay_off)" = "$3" ]; fi
}
led() { sh "$SRC" "$@"; }

led booting; is red none 1 && is blue none 0 && ok "booting: red on, blue off" || bad "booting"
led connecting; is red timer 200/200 && is blue none 0 && ok "connecting: red blinks" || bad "connecting"
led online; is blue none 1 && is red none 0 && ok "online: blue on, red off" || bad "online"
led offline; is red timer 1000/1000 && is blue none 0 && ok "offline: red blinks slowly" || bad "offline"

led online; led button-reboot
is red timer 100/100 && [ "$(cat "$T/state")" = online ] && ok "a cue is shown but not remembered" || bad "cue"
led restore; is blue none 1 && is red none 0 && ok "restore shows the last state again" || bad "restore"

led online; led no-such-state; is blue none 1 && ok "a state the map does not name changes nothing" || bad "undefined"
led 'x;touch /tmp/status-led-pwned' 2>/dev/null && bad "bad state name accepted" || ok "bad state name refused"
[ ! -e /tmp/status-led-pwned ] && ok "no evaluation of the name" || bad "injection"
led "" 2>/dev/null && bad "empty name accepted" || ok "empty name refused"

rm -f "$T/hold"; led upgrade
[ -e "$T/hold" ] && ok "upgrade holds the LEDs" || bad "no hold"
led online; led offline; led restore
is blue timer 1000/1000 && ok "nothing else is shown during an update" || bad "hold broken"
led upgrade-writing; is red none 1 && is blue timer 100/100 && ok "the update's own states still show" || bad "upgrade-writing"
led upgrade-done; led online; is blue none 1 && is red none 0 && ok "done stays until the reboot" || bad "done"
rm -f "$T/hold"

STATUS_LED_CONF=$T/none led online && ok "no board map: nothing to do, success" || bad "no map"
mv "$T/leds/red:status" "$T/red.away"
led connecting && ok "a missing LED is skipped" || bad "missing LED"
mv "$T/red.away" "$T/leds/red:status"

# the boot's first state comes from S01status-led
printf '#!/bin/sh\nexec sh "%s" "$@"\n' "$SRC" > "$T/status-led"; chmod +x "$T/status-led"
led online; STATUS_LED="$T/status-led" sh "$INIT" start
is red none 1 && is blue none 0 && [ "$(cat "$T/state")" = booting ] && ok "S01status-led start: booting" || bad "init start"
STATUS_LED="$T/missing" sh "$INIT" start && ok "S01status-led without the tool: nothing, success" || bad "init without tool"
STATUS_LED="$T/status-led" sh "$INIT" stop && ok "S01status-led stop: success" || bad "init stop"

# the lease as a state (udhcpc hook; it runs status-led from PATH)
mkdir -p "$T/bin"; cp "$T/status-led" "$T/bin/status-led"
hook() { PATH="$T/bin:$PATH" sh "$HOOK" "$1"; }
hook deconfig; [ "$(cat "$T/state")" = connecting ] && ok "deconfig: connecting" || bad "deconfig"
hook bound; [ "$(cat "$T/state")" = online ] && ok "bound: online" || bad "bound"
hook leasefail; [ "$(cat "$T/state")" = offline ] && ok "leasefail: offline" || bad "leasefail"
hook renew; [ "$(cat "$T/state")" = online ] && ok "renew: online" || bad "renew"
hook nak; [ "$(cat "$T/state")" = offline ] && ok "nak: offline" || bad "nak"

[ "$fails" -eq 0 ] && echo "All status-led checks passed." || { echo "$fails status-led check(s) failed"; exit 1; }
