#!/bin/sh
# qrscan.sh: where a network that joined through QR onboarding is saved, and
# when the saved network is brought back after a failed attempt.
set -u
SRC=${SRC:-$(cd "$(dirname "$0")/../.." && pwd)/general/package/quirc-openipc/files/qrscan.sh}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=$((fails + 1)); }

QRSCAN_LIB=1
QRSCAN_WLAN_CONF="$T/wlan.conf"
. "$SRC"
STATE="$T/state"; mkdir -p "$STATE"
printf 'network={\n\tssid=6c6162\n\tscan_ssid=1\n\tpsk=%s\n}\n' \
	0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef > "$STATE/wpa.conf"

# stubs: the environment is writable when ENV_RW=1; calls are logged
fw_setenv() { echo "setenv $1" >> "$T/log"; [ "${ENV_RW:-0}" = 1 ]; }
fw_printenv() { [ -n "${ENV_SSID:-}" ] && [ "$2" = wlanssid ] && echo "$ENV_SSID"; return 0; }
ifup() { echo "ifup $*" >> "$T/log"; }
sync() { :; }
reset() { rm -f "$T/log" "$T/wlan.conf" "$T/wlan.conf.new"; ENV_RW=0; ENV_SSID=; }

reset; ENV_RW=1
qr_wifi_save lab secretsecret && [ "$(cat "$T/log")" = "$(printf 'setenv wlanssid\nsetenv wlanpass')" ] &&
	[ ! -e "$T/wlan.conf" ] && ok "writable environment: saved there, no wlan.conf" || bad "writable env"

reset
qr_wifi_save lab secretsecret && cmp -s "$STATE/wpa.conf" "$T/wlan.conf" &&
	ok "read-only environment: the joined configuration is saved as wlan.conf" || bad "read-only env"
[ "$(stat -c %a "$T/wlan.conf" 2>/dev/null)" = 600 ] && ok "wlan.conf is readable by root only" ||
	bad "mode $(stat -c %a "$T/wlan.conf" 2>/dev/null)"
[ ! -e "$T/wlan.conf.new" ] && ok "no temporary file left" || bad "temporary file left"

reset; mv "$STATE/wpa.conf" "$STATE/wpa.keep"
qr_wifi_save lab secretsecret && bad "save reported success without a configuration" ||
	ok "a failed save is reported, not taken for saved"
[ ! -e "$T/wlan.conf" ] && ok "and leaves no wlan.conf" || bad "partial wlan.conf"
mv "$STATE/wpa.keep" "$STATE/wpa.conf"

reset; printf 'old\n' > "$T/wlan.conf"; chmod 600 "$T/wlan.conf"
qr_wifi_save lab secretsecret && cmp -s "$STATE/wpa.conf" "$T/wlan.conf" &&
	ok "a new network replaces the saved one" || bad "replace"

reset; qr_wifi_restore; [ ! -e "$T/log" ] && ok "nothing saved: no ifup" || bad "ifup without a saved network"
reset; printf 'x\n' > "$T/wlan.conf"; qr_wifi_restore
grep -q "^ifup -f wlan0" "$T/log" 2>/dev/null && ok "saved wlan.conf: back onto it" || bad "restore from wlan.conf"
reset; ENV_SSID=lab; qr_wifi_restore
grep -q "^ifup -f wlan0" "$T/log" 2>/dev/null && ok "network in the environment: back onto it" || bad "restore from env"

[ "$fails" -eq 0 ] && echo "All qrscan save checks passed." || { echo "$fails failed"; exit 1; }
