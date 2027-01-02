#!/bin/bash
# Sandbox regression tests for S41wlanap (automatic Wi-Fi SoftAP onboarding
# and opt-in STA-loss fallback, single-interface wlan0 and concurrent wlan1).
# Pure shell, no root, runs against both the tree copy and the comment-stripped
# form that ships in firmware images.

set -u

SRC=${SRC:-general/package/openipc-wifi-ap/files/S41wlanap}
SHELL_UNDER_TEST=${SHELL_UNDER_TEST:-dash}
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=$((fail + 1)); }

[ -f "$SRC" ] || { echo "FAIL cannot find $SRC"; exit 1; }

SB=$(mktemp -d)
cleanup() {
    pkill -f "$SB/" 2>/dev/null || true
    rm -rf "$SB"
}
trap cleanup EXIT

mkdir -p "$SB/bin" "$SB/run" "$SB/tmp" "$SB/env" "$SB/etc" \
    "$SB/sys/class/net/wlan0" "$SB/sys/class/net/eth0"

echo "48:8f:4c:d0:8f:ea" > "$SB/sys/class/net/wlan0/address"
echo "0" > "$SB/sys/class/net/wlan0/carrier"
echo "0" > "$SB/sys/class/net/eth0/carrier"

rewrite() {
    sed -e "s|/tmp/|$SB/tmp/|g" \
        -e "s|/var/run/|$SB/run/|g" \
        -e "s|/sys/class/net|$SB/sys/class/net|g" \
        -e "s|/etc/wlan.conf|$SB/etc/wlan.conf|g" \
        -e "s|/etc/wlanap.pass|$SB/etc/wlanap.pass|g" \
        -e "s|/etc/wlanap.pending|$SB/etc/wlanap.pending|g" \
        -e "s|/etc/shadow|$SB/etc/shadow|g" \
        -e "s|^POLL=5$|POLL=1|" \
        -e "s|^ENV_REFRESH=30$|ENV_REFRESH=1|" \
        -e "s|^SETUP_ENV_REFRESH=5$|SETUP_ENV_REFRESH=1|" \
        -e "s|^STA_WAIT=60$|STA_WAIT=2|" \
        -e "s|^STA_PROBE=30$|STA_PROBE=2|" \
        -e "s|^AP_RETRY=180$|AP_RETRY=2|" \
        -e "s|^AP_UP_WAIT=6$|AP_UP_WAIT=3|" \
        -e "s|^SETUP_TIMEOUT=900$|SETUP_TIMEOUT=5|" \
        -e "s|^CLAIM_GRACE=180$|CLAIM_GRACE=5|" \
        "$1" > "$2"
    chmod +x "$2"
}
rewrite "$SRC" "$SB/S41wlanap"

RUN="$SB/run/wlanap"
LOG="$SB/log"
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$SB/bin/$1"; chmod +x "$SB/bin/$1"; }

stub fw_printenv 'if [ $# -eq 0 ]; then
    for f in "'"$SB"'/env/"*; do
        [ -f "$f" ] || continue
        printf "%s=%s\n" "${f##*/}" "$(cat "$f")"
    done
    exit 0
fi
[ "$1" = -n ] && shift
[ -f "'"$SB"'/env/$1" ] && { cat "'"$SB"'/env/$1"; exit 0; }
exit 1'

stub fw_setenv 'if [ $# -ge 2 ]; then
    printf "%s" "$2" > "'"$SB"'/env/$1"
else
    rm -f "'"$SB"'/env/$1"
fi
exit 0'

stub logger 'echo "LOG: $*" >> "'"$LOG"'"'
stub ip 'echo "IP: $*" >> "'"$LOG"'"
if [ "$1" = "-4" ] && [ "$2" = "addr" ] && [ "$3" = "show" ]; then
    [ -f "'"$SB"'/sta_ip" ] && echo "    inet $(cat "'"$SB"'/sta_ip")/24 scope global wlan0"
fi
exit 0'

stub ifdown 'echo "IFDOWN: $*" >> "'"$LOG"'"'
stub ifup 'echo "IFUP: $*" >> "'"$LOG"'"
if [ -f "'"$SB"'/sta_will_connect" ]; then
    echo 1 > "'"$SB"'/sys/class/net/wlan0/carrier"
    echo 10.10.40.175 > "'"$SB"'/sta_ip"
fi'

stub wpa_passphrase 'printf "network={\n\tpsk=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\n}\n"'

# Real long-lived stub binaries so /proc/$pid/comm and /proc/$pid/cmdline match
# wpa_supplicant / udhcpd with their config path and SIGTERM exits immediately.
cat > "$SB/bin/wpa_supplicant" <<STUB
#!/bin/sh
if [ "\$1" = "--daemon" ]; then
    trap 'kill \$sp 2>/dev/null; exit 0' TERM INT
    sleep 60 & sp=\$!
    wait \$sp
    exit 0
fi
echo "WPA: \$*" >> "$LOG"
[ -f "$SB/ap_unsupported" ] && exit 1
pfile=""
cfile=""
while [ \$# -gt 0 ]; do
    case "\$1" in
        -P) pfile="\$2"; shift 2 ;;
        -c) cfile="\$2"; shift 2 ;;
        *) shift ;;
    esac
done
"$SB/bin/wpa_supplicant" --daemon "\$cfile" </dev/null >/dev/null 2>&1 &
[ -n "\$pfile" ] && echo "\$!" > "\$pfile"
exit 0
STUB
chmod +x "$SB/bin/wpa_supplicant"

cat > "$SB/bin/udhcpd" <<STUB
#!/bin/sh
echo "UDHCPD: \$*" >> "$LOG"
[ -f "$SB/dhcp_fail" ] && exit 1
if [ "\$1" = "-f" ]; then
    trap 'kill \$sp 2>/dev/null; exit 0' TERM INT
    sleep 60 & sp=\$!
    wait \$sp
    exit 0
fi
exit 0
STUB
chmod +x "$SB/bin/udhcpd"

stub wpa_cli 'if [ "$3" = "status" ]; then
    [ -f "'"$SB"'/ap_unsupported" ] && exit 1
    printf "mode=AP\nwpa_state=COMPLETED\n"
elif [ "$3" = "raw" ] && [ "$4" = "STA-FIRST" ]; then
    [ -f "'"$SB"'/ap_client" ] && cat "'"$SB"'/ap_client"
fi'

export PATH="$SB/bin:$PATH"

set_unclaimed() { printf 'root::0:0:99999:7:::\n' > "$SB/etc/shadow"; }
set_claimed()   { printf 'root:$5$salt$hash:0:0:99999:7:::\n' > "$SB/etc/shadow"; }

reset_state() {
    "$SHELL_UNDER_TEST" "$SB/S41wlanap" stop >/dev/null 2>&1 || true
    rm -rf "$SB/sys/class/net/wlan1" "$RUN"
    rm -f "$LOG" "$SB/env/"* "$SB/etc/wlan.conf" "$SB/etc/wlanap.pass" "$SB/etc/wlanap.pending" \
          "$SB/sta_ip" "$SB/sta_will_connect" "$SB/ap_client" "$SB/ap_unsupported" "$SB/dhcp_fail" \
          "$SB/tmp/"* "$SB/run/"*
    echo 0 > "$SB/sys/class/net/wlan0/carrier"
    echo 0 > "$SB/sys/class/net/eth0/carrier"
    set_claimed
}

enable_wlan1() {
    mkdir -p "$SB/sys/class/net/wlan1"
    echo "4a:8f:4c:d0:8f:ea" > "$SB/sys/class/net/wlan1/address"
}

wait_for() {
    local secs=$1
    shift
    local i=0
    local max=$((secs * 5))
    while [ "$i" -lt "$max" ]; do
        if "$@" 2>/dev/null; then
            return 0
        fi
        sleep 0.2
        i=$((i + 1))
    done
    return 1
}

# Case 1: Existing configured + claimed camera with wlanap unset -> NEVER starts AP
reset_state
echo "HomeWiFi" > "$SB/env/wlanssid"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
sleep 2
if [ ! -f "$SB/run/wlanap-watch.pid" ] && [ ! -f "$RUN/wpa_ap.conf" ]; then
    ok "existing configured camera with wlanap unset stays completely off"
else
    bad "existing configured camera started AP uninvited"; cat "$LOG" 2>/dev/null || true
fi

# Case 2: Already-claimed camera without Wi-Fi creds and wlanap unset -> NEVER starts AP
reset_state
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
sleep 2
if [ ! -f "$SB/run/wlanap-watch.pid" ] && [ ! -f "$RUN/wpa_ap.conf" ]; then
    ok "already-claimed camera without Wi-Fi creds stays off when wlanap unset"
else
    bad "claimed camera started open AP uninvited"; cat "$LOG" 2>/dev/null || true
fi

# Case 3: Fresh unclaimed camera -> open setup AP, stays up briefly after claim, then expires after CLAIM_GRACE even with client attached
reset_state
set_unclaimed
echo "aa:bb:cc:dd:ee:ff" > "$SB/ap_client"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 6 test -f "$RUN/udhcpd_ap.pid" && \
   grep -q "ssid=4f70656e4950435f38666561" "$RUN/wpa_ap.conf" && \
   grep -q "key_mgmt=NONE" "$RUN/wpa_ap.conf"; then
    ok "unclaimed camera starts temporary open setup AP OpenIPC_8fea"
else
    bad "unclaimed camera did not start expected open setup AP"; cat "$LOG" 2>/dev/null || true
fi
set_claimed
if wait_for 12 grep -q "open setup AP grace expired after claim" "$LOG" && \
   wait_for 6 test ! -f "$SB/run/wlanap-watch.pid" && \
   [ ! -f "$RUN/wpa_ap.pid" ] && [ -f "$SB/etc/wlanap.pending" ]; then
    ok "open setup AP expires after claim grace and keeps pending marker"
else
    bad "open setup AP did not expire cleanly with pending marker"; cat "$LOG" 2>/dev/null || true
fi
# Simulated reboot after claim without Wi-Fi creds -> pending marker brings setup AP back
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 6 test -f "$RUN/udhcpd_ap.pid"; then
    ok "reboot after claim without Wi-Fi creds resumes setup AP via pending marker"
else
    bad "camera stranded after claim without Wi-Fi creds"; cat "$LOG" 2>/dev/null || true
fi

# Case 3b (single-iface): Wrong Wi-Fi creds during setup -> probes STA, fails, restarts setup AP (never strands!)
reset_state
set_unclaimed
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 6 test -f "$RUN/udhcpd_ap.pid"; then
    set_claimed
    echo "WrongWiFi" > "$SB/env/wlanssid"
    if wait_for 10 grep -q "restarting setup AP" "$LOG" && wait_for 6 test -f "$RUN/udhcpd_ap.pid" && \
       [ -f "$SB/etc/wlanap.pending" ]; then
        ok "single-iface setup: failed STA probe restarts setup AP instead of stranding"
    else
        bad "single-iface setup: failed STA probe did not restart setup AP"; cat "$LOG" 2>/dev/null || true
    fi
else
    bad "single-iface setup: unclaimed did not start setup AP"
fi

# Case 4: Unclaimed camera with invalid preset wlanappass refuses to start open AP
reset_state
set_unclaimed
echo "short" > "$SB/env/wlanappass"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 6 grep -q "refusing to start open setup AP" "$LOG" && [ ! -f "$RUN/wpa_ap.conf" ]; then
    ok "invalid preset wlanappass refuses to fall back to open AP"
else
    bad "invalid preset wlanappass did not refuse open AP"; cat "$LOG" 2>/dev/null || true
fi

# Case 5: Unclaimed camera with valid preset wlanappass + 32-byte repeated SSID + custom IP inside .10..50
reset_state
set_unclaimed
echo "presetpass12" > "$SB/env/wlanappass"
printf '0123456789abcdef0123456789abcdef' > "$SB/env/wlanapssid"
echo "192.168.50.25" > "$SB/env/wlanapip"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 6 test -f "$RUN/udhcpd_ap.pid" && \
   grep -q "key_mgmt=WPA-PSK" "$RUN/wpa_ap.conf" && \
   grep -q "ssid=3031323334353637383961626364656630313233343536373839616263646566" "$RUN/wpa_ap.conf" && \
   grep -q "start 192.168.50.100" "$RUN/udhcpd_ap.conf"; then
    ok "preset pass + 32-byte repeated SSID (od -v) + non-overlapping DHCP pool work"
else
    bad "preset pass / 32-byte SSID / custom IP check failed"; cat "$RUN/wpa_ap.conf" "$RUN/udhcpd_ap.conf" "$LOG" 2>/dev/null || true
fi

# Case 6: Invalid wlanapip falls back to 192.168.42.1
reset_state
set_unclaimed
echo "999.1.2.3" > "$SB/env/wlanapip"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 6 test -f "$RUN/udhcpd_ap.pid" && grep -q "start 192.168.42.10" "$RUN/udhcpd_ap.conf"; then
    ok "invalid wlanapip falls back to 192.168.42.1"
else
    bad "invalid wlanapip did not fall back"; cat "$LOG" 2>/dev/null || true
fi

# Case 7: Unclaimed camera WITH eth0 carrier -> does NOT start AP; exits once claimed
reset_state
set_unclaimed
echo 1 > "$SB/sys/class/net/eth0/carrier"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
sleep 2
if [ ! -f "$RUN/wpa_ap.conf" ]; then
    set_claimed
    if wait_for 4 test ! -f "$SB/run/wlanap-watch.pid"; then
        ok "unclaimed with eth0 link skips AP and exits once claimed"
    else
        bad "watcher did not exit after claim over eth0"
    fi
else
    bad "unclaimed with eth0 link unexpectedly started AP"
fi

# Case 8: ensure-pass generates 12-char unambiguous random password and persists it
reset_state
p1=$("$SHELL_UNDER_TEST" "$SB/S41wlanap" ensure-pass)
p2=$("$SHELL_UNDER_TEST" "$SB/S41wlanap" ensure-pass)
if printf '%s' "$p1" | grep -Eq '^[abcdefghjkmnpqrstuvwxyz23456789]{12}$' && \
   [ "$p1" = "$p2" ] && [ "$(cat "$SB/env/wlanappass")" = "$p1" ]; then
    ok "ensure-pass generates and persists 12-char unambiguous password ($p1)"
else
    bad "ensure-pass produced invalid or unpersisted password: p1='$p1' p2='$p2'"
fi

# Case 9 (single-iface, wlanap=auto): STA failure -> WPA2-PSK AP, defers while client attached, reconnects
reset_state
echo "auto" > "$SB/env/wlanap"
echo "HomeWiFi" > "$SB/env/wlanssid"
echo "secretpass" > "$SB/env/wlanpass"
echo "aa:bb:cc:dd:ee:ff" > "$SB/ap_client"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 8 test -f "$RUN/udhcpd_ap.pid" && grep -q "key_mgmt=WPA-PSK" "$RUN/wpa_ap.conf" && \
   [ -f "$SB/env/wlanappass" ] && \
   grep -Eq '^[abcdefghjkmnpqrstuvwxyz23456789]{12}$' "$SB/env/wlanappass"; then
    ok "single-iface auto: STA failure falls back to WPA2-PSK AP with generated 12-char pass"
else
    bad "single-iface auto: STA failure did not fall back to secured AP"; cat "$LOG" 2>/dev/null || true
fi
if wait_for 6 grep -q "deferring STA retry" "$LOG" && [ -f "$RUN/wpa_ap.pid" ]; then
    ok "single-iface auto: AP retry deferred while client is connected"
else
    bad "single-iface auto: AP retry was not deferred while client connected"; cat "$LOG" 2>/dev/null || true
fi
rm -f "$SB/ap_client"
touch "$SB/sta_will_connect"
if wait_for 8 grep -q "reconnected to saved Wi-Fi" "$LOG" && [ ! -f "$RUN/wpa_ap.pid" ]; then
    ok "single-iface auto: reconnected to STA after client left and router returned"
else
    bad "single-iface auto: did not reconnect to STA after client left"; cat "$LOG" 2>/dev/null || true
fi

# Case 10 (single-iface): Live wlanap=off while in fallback AP restores STA via ifup
reset_state
echo "auto" > "$SB/env/wlanap"
echo "HomeWiFi" > "$SB/env/wlanssid"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 8 test -f "$RUN/udhcpd_ap.pid"; then
    echo "off" > "$SB/env/wlanap"
    if wait_for 6 grep -q "IFUP: wlan0" "$LOG" && wait_for 4 test ! -f "$SB/run/wlanap-watch.pid"; then
        ok "single-iface: live wlanap=off stops AP and restores STA"
    else
        bad "single-iface: live wlanap=off did not restore STA"; cat "$LOG" 2>/dev/null || true
    fi
else
    bad "single-iface: did not enter AP before testing live off"
fi

# Case 11: udhcpd failure rolls back AP cleanly
reset_state
echo "auto" > "$SB/env/wlanap"
echo "HomeWiFi" > "$SB/env/wlanssid"
touch "$SB/dhcp_fail"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 8 grep -q "udhcpd failed to start" "$LOG" && wait_for 6 grep -q "IFUP: wlan0" "$LOG" && \
   [ ! -f "$RUN/wpa_ap.pid" ]; then
    ok "udhcpd failure tears down AP and restores STA"
else
    bad "udhcpd failure did not roll back AP cleanly"; cat "$LOG" 2>/dev/null || true
fi

# Case 12 (single-iface, wlanap=auto): stop while STA is connected does not flush wlan0
reset_state
echo "auto" > "$SB/env/wlanap"
echo "HomeWiFi" > "$SB/env/wlanssid"
echo 1 > "$SB/sys/class/net/wlan0/carrier"
echo 10.10.40.175 > "$SB/sta_ip"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
sleep 2
"$SHELL_UNDER_TEST" "$SB/S41wlanap" stop
if ! grep -q "IP: addr flush dev wlan0" "$LOG"; then
    ok "single-iface auto: stop does not flush active STA when AP is inactive"
else
    bad "single-iface auto: stop unexpectedly flushed wlan0"; cat "$LOG" 2>/dev/null || true
fi

# Case 13 (concurrent wlan1): wlan1 disappearing before stop does NOT flush wlan0
reset_state
enable_wlan1
echo "always" > "$SB/env/wlanap"
echo "HomeWiFi" > "$SB/env/wlanssid"
echo 1 > "$SB/sys/class/net/wlan0/carrier"
echo 10.10.40.175 > "$SB/sta_ip"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 6 test -f "$RUN/udhcpd_ap.pid"; then
    rm -rf "$SB/sys/class/net/wlan1"
    "$SHELL_UNDER_TEST" "$SB/S41wlanap" stop
    if ! grep -q "IP: addr flush dev wlan0" "$LOG"; then
        ok "concurrent: wlan1 removal before stop does not flush wlan0"
    else
        bad "concurrent: wlan1 removal caused stop to flush wlan0"; cat "$LOG" 2>/dev/null || true
    fi
else
    bad "concurrent: always did not start wlan1 AP"
fi

# Case 14 (concurrent wlan1, wlanap=auto): STA failure starts secured AP on wlan1 without touching wlan0
reset_state
enable_wlan1
echo "auto" > "$SB/env/wlanap"
echo "HomeWiFi" > "$SB/env/wlanssid"
echo "aa:bb:cc:dd:ee:ff" > "$SB/ap_client"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 8 test -f "$RUN/udhcpd_ap.pid" && grep -q "interface wlan1" "$RUN/udhcpd_ap.conf" && \
   grep -q "key_mgmt=WPA-PSK" "$RUN/wpa_ap.conf" && ! grep -q "IFDOWN:" "$LOG"; then
    ok "concurrent auto: STA failure starts WPA2-PSK AP on wlan1 without stopping wlan0"
else
    bad "concurrent auto: STA failure did not start AP on wlan1 cleanly"; cat "$LOG" 2>/dev/null || true
fi
echo 1 > "$SB/sys/class/net/wlan0/carrier"
echo 10.10.40.175 > "$SB/sta_ip"
if wait_for 6 grep -q "keeping AP until clients disconnect" "$LOG" && [ -f "$RUN/wpa_ap.pid" ]; then
    ok "concurrent auto: keeps wlan1 AP up while client attached after STA reconnect"
else
    bad "concurrent auto: did not keep wlan1 AP for attached client"; cat "$LOG" 2>/dev/null || true
fi
rm -f "$SB/ap_client"
if wait_for 6 grep -q "IP: link set wlan1 down" "$LOG" && [ ! -f "$RUN/wpa_ap.pid" ]; then
    ok "concurrent auto: stops wlan1 AP once STA connected and client left"
else
    bad "concurrent auto: did not stop wlan1 AP after client left"; cat "$LOG" 2>/dev/null || true
fi

# Case 15 (concurrent wlan1, unclaimed): setup AP -> claim + save creds -> external killall wpa_supplicant
# (simulating wlan0 post-down) recovers wlan1 AP -> once STA connects, retires AP, clears pending & exits
reset_state
set_unclaimed
enable_wlan1
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 6 test -f "$RUN/udhcpd_ap.pid"; then
    set_claimed
    echo "HomeWiFi" > "$SB/env/wlanssid"
    wait_for 6 grep -q "IFUP: wlan0" "$LOG"
    # Simulate wlan0 post-down `killall -q wpa_supplicant` killing wlan1's AP supplicant
    old_wpa=$(cat "$RUN/wpa_ap.pid" 2>/dev/null)
    [ -n "$old_wpa" ] && kill "$old_wpa" 2>/dev/null || true
    ap_restarted() { [ "$(grep -c 'setup AP started on wlan1' "$LOG" 2>/dev/null || echo 0)" -ge 2 ]; }
    if wait_for 10 ap_restarted && \
       wait_for 6 test -f "$RUN/udhcpd_ap.pid"; then
        ok "concurrent setup: recovers wlan1 AP after external wpa_supplicant kill"
    else
        bad "concurrent setup: did not recover wlan1 AP after killall"; cat "$LOG" 2>/dev/null || true
    fi
    # Now STA actually connects -> retires AP, clears pending marker, exits
    echo 1 > "$SB/sys/class/net/wlan0/carrier"
    echo 10.10.40.175 > "$SB/sta_ip"
    if wait_for 8 grep -q "STA connected; retiring setup AP" "$LOG" && \
       wait_for 6 test ! -f "$SB/run/wlanap-watch.pid" && \
       [ ! -f "$RUN/wpa_ap.pid" ] && [ ! -f "$SB/etc/wlanap.pending" ]; then
        ok "concurrent setup: retires setup AP and clears pending marker once STA connects"
    else
        bad "concurrent setup: did not retire AP cleanly after STA connected"; cat "$LOG" 2>/dev/null || true
    fi
else
    bad "concurrent setup: unclaimed did not start wlan1 AP"; cat "$LOG" 2>/dev/null || true
fi

# Case 16: /var/run/wlanap/state file + managed mode stays WPA2-PSK CCMP
reset_state
enable_wlan1
echo "always" > "$SB/env/wlanap"
echo "HomeWiFi" > "$SB/env/wlanssid"
echo "open" > "$SB/env/wlanapsec"
echo "tkip" > "$SB/env/wlanapcipher"
echo 1 > "$SB/sys/class/net/wlan0/carrier"
echo 10.10.40.175 > "$SB/sta_ip"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 6 test -f "$RUN/state" && \
   grep -q "proto=RSN$" "$RUN/wpa_ap.conf" && \
   grep -q "pairwise=CCMP$" "$RUN/wpa_ap.conf" && \
   grep -q "^mode=always$" "$RUN/state" && \
   grep -q "^sec=wpa2$" "$RUN/state"; then
    ok "managed AP enforces WPA2-PSK CCMP and writes runtime state file"
else
    bad "managed WPA2-PSK/state check failed"; cat "$RUN/wpa_ap.conf" "$RUN/state" "$LOG" 2>/dev/null || true
fi

# Case 17: shared WLAN_LOCK protects QR onboarding across pre-supplicant,
# active-trial, and post-supplicant restore phases, and AP daemons never leak it.
reset_state
set_unclaimed
(
    exec 9>"$SB/run/wlan0.lock"
    flock 9
    touch "$SB/qr_locked"
    while [ ! -f "$SB/qr_release" ]; do sleep 0.1; done
) &
qr_lock_pid=$!
wait_for 5 test -f "$SB/qr_locked"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
# Phase A: locked BEFORE any QR wpa_supplicant starts (ifdown/setup gap)
sleep 2
if [ ! -f "$RUN/wpa_ap.pid" ] && ! grep -q "IFDOWN:" "$LOG" 2>/dev/null; then
    ok "QR lock: watcher yields before QR supplicant launches"
else
    bad "QR lock: watcher interfered before QR supplicant launched"; cat "$LOG" 2>/dev/null || true
fi
# Phase B: QR supplicant runs and exits, lock still held (chime + restore gap)
"$SB/bin/wpa_supplicant" --daemon "$SB/tmp/qrscan.abc123/wpa.conf" </dev/null >/dev/null 2>&1 &
qr_pid=$!
sleep 1
kill "$qr_pid" 2>/dev/null || true
wait "$qr_pid" 2>/dev/null || true
sleep 2
if [ ! -f "$RUN/wpa_ap.pid" ] && ! grep -q "IFDOWN:" "$LOG" 2>/dev/null; then
    ok "QR lock: watcher stays yielded after QR supplicant exits until restore releases lock"
else
    bad "QR lock: watcher interfered during post-supplicant restore gap"; cat "$LOG" 2>/dev/null || true
fi
touch "$SB/qr_release"
wait "$qr_lock_pid" 2>/dev/null || true
if wait_for 6 test -f "$RUN/udhcpd_ap.pid"; then
    ok "QR lock: watcher resumes once lock is released"
else
    bad "QR lock: watcher did not resume after lock release"; cat "$LOG" 2>/dev/null || true
fi
# Phase C: running AP daemons (wpa_supplicant/udhcpd) must not inherit the lock fd
if wait_for 5 flock -n "$SB/run/wlan0.lock" true; then
    ok "QR lock: AP daemons do not inherit WLAN_LOCK fd"
else
    bad "QR lock: WLAN_LOCK remained held after AP start"; cat "$LOG" 2>/dev/null || true
fi
rm -f "$SB/qr_locked" "$SB/qr_release"

# Case 18: releasing WLAN_LOCK refreshes U-Boot env (picks up QR-saved creds)
reset_state
set_unclaimed
(
    exec 9>"$SB/run/wlan0.lock"
    flock 9
    touch "$SB/qr_locked"
    while [ ! -f "$SB/qr_release" ]; do sleep 0.1; done
) &
qr_lock_pid=$!
wait_for 5 test -f "$SB/qr_locked"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
sleep 2
echo "HomeWiFi" > "$SB/env/wlanssid"
echo 1 > "$SB/sys/class/net/wlan0/carrier"
echo 10.10.40.175 > "$SB/sta_ip"
touch "$SB/qr_release"
wait "$qr_lock_pid" 2>/dev/null || true
if wait_for 6 test ! -f "$SB/run/wlanap-watch.pid" && [ ! -f "$RUN/wpa_ap.pid" ] && \
   grep -q "onboarding complete" "$LOG"; then
    ok "QR lock: watcher refreshes env after lock release and retires on joined STA"
else
    bad "QR lock: watcher did not refresh env / retire after QR handoff"; cat "$LOG" 2>/dev/null || true
fi
rm -f "$SB/qr_locked" "$SB/qr_release"

# Case 19: single-iface pending setup retry with failed AP startup restores STA
reset_state
set_claimed
echo "HomeWiFi" > "$SB/env/wlanssid"
touch "$SB/etc/wlanap.pending"
touch "$SB/ap_unsupported"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 10 test ! -f "$SB/run/wlanap-watch.pid" && \
   [ "$(grep -c 'IFUP: wlan0' "$LOG" 2>/dev/null || echo 0)" -ge 2 ] && \
   grep -q "restoring STA and stopping" "$LOG"; then
    ok "single-iface setup retry: failed ap_start restores STA before exit"
else
    bad "single-iface setup retry did not restore STA on ap_start failure"; cat "$LOG" 2>/dev/null || true
fi

# Case 20 (wlanap=always onboarding): unclaimed, no creds -> open setup AP,
# and eth0 carrier does not stop it (eth0 may be a NAT'd 4G uplink, not proof
# the camera is reachable).
reset_state
set_unclaimed
echo "always" > "$SB/env/wlanap"
echo 1 > "$SB/sys/class/net/eth0/carrier"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 6 test -f "$RUN/udhcpd_ap.pid" && grep -q "key_mgmt=NONE" "$RUN/wpa_ap.conf"; then
    sleep 1
    if [ -f "$RUN/udhcpd_ap.pid" ] && [ -f "$RUN/wpa_ap.pid" ] && \
       ! grep -q "eth0 link up" "$LOG" 2>/dev/null; then
        ok "always onboarding: unclaimed no-creds open setup AP survives eth0 carrier"
    else
        bad "always onboarding: eth0 carrier stopped the open setup AP"; cat "$LOG" 2>/dev/null || true
    fi
else
    bad "always onboarding: unclaimed no-creds did not start open setup AP"; cat "$LOG" 2>/dev/null || true
fi

# Case 21 (wlanap=always): claimed camera without creds and without the marker
# is not onboarding -> managed WPA2-PSK AP straight away, no open AP, watcher alive
reset_state
set_claimed
echo "always" > "$SB/env/wlanap"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 8 test -f "$RUN/udhcpd_ap.pid" && grep -q "key_mgmt=WPA-PSK" "$RUN/wpa_ap.conf" && \
   [ ! -f "$SB/etc/wlanap.pending" ] && [ -f "$SB/run/wlanap-watch.pid" ] && \
   ! grep -q "key_mgmt=NONE" "$RUN/wpa_ap.conf" && ! grep -q "setup AP started" "$LOG" 2>/dev/null; then
    ok "always: claimed camera without creds or marker serves WPA2-PSK directly"
else
    bad "always: claimed no-creds no-marker camera did not go straight to WPA2-PSK"; cat "$LOG" 2>/dev/null || true
fi

# Case 22 (wlanap=always): claimed camera without creds but with the marker ->
# open setup AP ends at the claim grace, marker cleared, managed WPA2-PSK takes
# over, watcher stays alive
reset_state
set_claimed
echo "always" > "$SB/env/wlanap"
touch "$SB/etc/wlanap.pending"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 6 test -f "$RUN/udhcpd_ap.pid" && grep -q "key_mgmt=NONE" "$RUN/wpa_ap.conf"; then
    if wait_for 12 grep -q "grace expired; switching to managed" "$LOG" && \
       wait_for 10 grep -q "^sec=wpa2$" "$RUN/state" && \
       [ -f "$RUN/wpa_ap.pid" ] && [ -f "$RUN/udhcpd_ap.pid" ] && \
       [ -f "$SB/run/wlanap-watch.pid" ] && [ ! -f "$SB/etc/wlanap.pending" ]; then
        ok "always: marker camera hands off from open AP to WPA2-PSK at grace, watcher alive"
    else
        bad "always: marker camera did not hand off from open AP to WPA2-PSK"; cat "$LOG" 2>/dev/null || true
    fi
else
    bad "always: claimed camera with marker did not start open setup AP"; cat "$LOG" 2>/dev/null || true
fi

# Case 23 (wlanap=always): STA connects during onboarding -> watcher stays alive
# (hands over to managed), and the secured AP comes back when the STA is lost
reset_state
set_claimed
echo "always" > "$SB/env/wlanap"
echo "HomeWiFi" > "$SB/env/wlanssid"
touch "$SB/etc/wlanap.pending"
touch "$SB/sta_will_connect"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 6 grep -q "STA connected; onboarding complete" "$LOG" && \
   [ -f "$SB/run/wlanap-watch.pid" ] && [ ! -f "$SB/etc/wlanap.pending" ]; then
    ok "always: STA connect during onboarding keeps the watcher alive"
else
    bad "always: watcher exited or hung on STA connect during onboarding"; cat "$LOG" 2>/dev/null || true
fi
# Clear the STA fixture BEFORE dropping the link: a later ifup (e.g. from
# to_managed) must not be able to silently reconnect and undo the loss.
rm -f "$SB/sta_will_connect"
echo 0 > "$SB/sys/class/net/wlan0/carrier"
rm -f "$SB/sta_ip"
if wait_for 12 grep -q "starting fallback AP" "$LOG" && \
   wait_for 6 grep -q "^sec=wpa2$" "$RUN/state" && \
   [ -f "$RUN/wpa_ap.pid" ] && [ -f "$RUN/udhcpd_ap.pid" ] && \
   [ -f "$SB/run/wlanap-watch.pid" ]; then
    ok "always: secured AP returns on STA loss after onboarding"
else
    bad "always: secured AP did not return on STA loss"; cat "$LOG" 2>/dev/null || true
fi

# Case 24 (wlanap=always, review blocker 1 / Qodo 3): unclaimed camera, no
# creds, nobody joins within SETUP_TIMEOUT -> the open AP is closed for the
# rest of the boot with the marker kept and NOTHING persisted to U-Boot env
# (no generated wlanappass); the next boot reopens the OPEN setup AP, never
# a WPA2 AP with an unknown generated key.
reset_state
set_unclaimed
echo "always" > "$SB/env/wlanap"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 15 grep -q "unclaimed; closing the AP until the next boot" "$LOG" && \
   wait_for 6 test ! -f "$RUN/wpa_ap.conf" && \
   [ -f "$SB/etc/wlanap.pending" ] && [ -f "$SB/run/wlanap-watch.pid" ] && \
   [ ! -f "$SB/env/wlanappass" ]; then
    ok "always: unclaimed window expiry closes the AP, keeps the marker, persists nothing"
else
    bad "always: unclaimed window expiry mishandled"; cat "$LOG" 2>/dev/null || true
fi
sleep 3
if [ ! -f "$RUN/wpa_ap.conf" ] && [ -f "$SB/run/wlanap-watch.pid" ] && \
   [ ! -f "$SB/env/wlanappass" ]; then
    ok "always: closed setup AP stays closed for the rest of the boot"
else
    bad "always: setup AP came back or watcher exited after unclaimed expiry"
fi
# Simulated reboot: the setup AP must return OPEN (no leaked managed key)
"$SHELL_UNDER_TEST" "$SB/S41wlanap" stop
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 8 test -f "$RUN/udhcpd_ap.pid" && grep -q "key_mgmt=NONE" "$RUN/wpa_ap.conf" && \
   [ ! -f "$SB/env/wlanappass" ] && [ -f "$SB/etc/wlanap.pending" ]; then
    ok "always: next boot after unclaimed expiry reopens the open setup AP"
else
    bad "always: next boot after unclaimed expiry did not reopen the open AP"; cat "$LOG" 2>/dev/null || true
fi

# Case 25 (wlanap=always, review blocker 2 / Qodo 2+6): claimed camera with
# saved creds that never join and the marker present. Repeated failed STA
# probes must not cycle the open setup AP forever: once claimed, the first
# failed probe hands the watcher to the managed WPA2-PSK branch.
reset_state
set_unclaimed
echo "always" > "$SB/env/wlanap"
echo "HomeWiFi" > "$SB/env/wlanssid"
touch "$SB/etc/wlanap.pending"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 10 grep -q "restarting setup AP" "$LOG" && wait_for 6 test -f "$RUN/udhcpd_ap.pid"; then
    set_claimed
    if wait_for 15 grep -q "claimed camera with failed STA probe" "$LOG" && \
       wait_for 10 grep -q "^sec=wpa2$" "$RUN/state" && \
       [ -f "$RUN/wpa_ap.pid" ] && [ -f "$RUN/udhcpd_ap.pid" ] && \
       [ ! -f "$SB/etc/wlanap.pending" ] && [ -f "$SB/run/wlanap-watch.pid" ] && \
       [ "$(grep -c "STA did not connect within" "$LOG" 2>/dev/null || echo 0)" -ge 2 ]; then
        ok "always: claimed camera with bad creds reaches WPA2-PSK after failed probes"
    else
        bad "always: claimed camera with bad creds stayed on the open AP"; cat "$LOG" 2>/dev/null || true
    fi
    sleep 3
    if grep -q "^sec=wpa2$" "$RUN/state" && \
       [ "$(grep -c "setup AP started" "$LOG" 2>/dev/null || echo 0)" -eq 1 ]; then
        ok "always: open setup AP never returns after the claim handoff"
    else
        bad "always: open setup AP returned after the claim handoff"; cat "$LOG" 2>/dev/null || true
    fi
else
    bad "always: unclaimed probe cycle did not restart the setup AP"; cat "$LOG" 2>/dev/null || true
fi

# Case 26 (wlanap=always, review blocker 3 / Qodo 1): eth0 carrier is a NAT'd
# 4G uplink, not reachability. STA loss with eth0 carrier up must still bring
# the secured fallback AP, and the carrier must never tear the fallback AP
# down on an always camera.
reset_state
set_claimed
echo "always" > "$SB/env/wlanap"
echo "HomeWiFi" > "$SB/env/wlanssid"
echo 1 > "$SB/sys/class/net/eth0/carrier"
touch "$SB/sta_will_connect"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 6 grep -q "retrying saved Wi-Fi" "$LOG" && \
   wait_for 4 grep -q "^1$" "$SB/sys/class/net/wlan0/carrier" && \
   wait_for 2 test -f "$SB/sta_ip"; then
    # STA is now connected with eth0 carrier up; drop the STA link for real
    rm -f "$SB/sta_will_connect"
    sleep 1
    echo 0 > "$SB/sys/class/net/wlan0/carrier"
    rm -f "$SB/sta_ip"
    if wait_for 15 grep -q "starting fallback AP" "$LOG" && \
       wait_for 6 grep -q "^sec=wpa2$" "$RUN/state" && \
       [ -f "$RUN/wpa_ap.pid" ] && [ -f "$RUN/udhcpd_ap.pid" ] && \
       [ -f "$SB/run/wlanap-watch.pid" ]; then
        ok "always: secured fallback AP returns on STA loss with eth0 carrier up"
    else
        bad "always: eth0 carrier suppressed the fallback AP on STA loss"; cat "$LOG" 2>/dev/null || true
    fi
    sleep 3
    if ! grep -q "eth0 link up; leaving fallback AP" "$LOG" 2>/dev/null; then
        ok "always: eth0 carrier never tears the fallback AP down"
    else
        bad "always: eth0 carrier shortcut left the fallback AP"; cat "$LOG" 2>/dev/null || true
    fi
else
    bad "always: STA never connected before the STA-loss test"; cat "$LOG" 2>/dev/null || true
fi

# Case 27 (wlanap=always, Qodo 7): a setup start failure (invalid preset
# wlanappass) must not kill the watcher. An unclaimed camera keeps retrying
# the setup AP -- and a preset fixed in U-Boot env lands without a reboot;
# nothing is persisted behind the user's back while retrying.
reset_state
set_unclaimed
echo "always" > "$SB/env/wlanap"
echo "short" > "$SB/env/wlanappass"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 8 grep -q "refusing to start open setup AP" "$LOG" && \
   wait_for 8 grep -q "failed to start setup AP; retrying" "$LOG" && \
   [ -f "$SB/run/wlanap-watch.pid" ] && [ ! -f "$RUN/wpa_ap.conf" ]; then
    ok "always: unclaimed setup start failure retries instead of exiting"
else
    bad "always: setup start failure exited the watcher"; cat "$LOG" 2>/dev/null || true
fi
echo "fixedpass12" > "$SB/env/wlanappass"
if wait_for 10 test -f "$RUN/udhcpd_ap.pid" && grep -q "key_mgmt=WPA-PSK" "$RUN/wpa_ap.conf" && \
   [ -f "$SB/run/wlanap-watch.pid" ] && [ "$(cat "$SB/env/wlanappass")" = "fixedpass12" ]; then
    ok "always: fixed preset wlanappass lands via the setup retry, watcher alive"
else
    bad "always: fixed preset did not bring the setup AP up"; cat "$LOG" 2>/dev/null || true
fi

# Case 27b (wlanap=always, Qodo 7): a claimed camera whose setup start fails
# falls through to the managed branch, which regenerates a usable key.
reset_state
set_claimed
echo "always" > "$SB/env/wlanap"
touch "$SB/etc/wlanap.pending"
echo "short" > "$SB/env/wlanappass"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 15 grep -q "refusing to start open setup AP" "$LOG" && \
   wait_for 10 grep -q "^sec=wpa2$" "$RUN/state" && \
   [ -f "$SB/run/wlanap-watch.pid" ] && \
   grep -Eq "^[abcdefghjkmnpqrstuvwxyz23456789]{12}$" "$SB/env/wlanappass"; then
    ok "always: claimed setup start failure falls through to managed WPA2-PSK"
else
    bad "always: claimed setup start failure exited the watcher or served no AP"; cat "$LOG" 2>/dev/null || true
fi

# Case 28 (wlanap=always, Qodo review 2: open setup AP reopening all boot):
# unclaimed camera with saved creds and the marker on a single-interface
# camera cycles failed STA probes and setup AP restarts. The probe/restart
# cycle time must count toward the per-boot SETUP_TIMEOUT window: after it,
# the open AP closes for the rest of the boot with the marker kept and
# nothing persisted; the next boot reopens the OPEN setup AP.
reset_state
set_unclaimed
echo "always" > "$SB/env/wlanap"
echo "HomeWiFi" > "$SB/env/wlanssid"
touch "$SB/etc/wlanap.pending"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 25 grep -q "closing the AP until the next boot" "$LOG" && \
   wait_for 6 test ! -f "$RUN/wpa_ap.conf" && \
   wait_for 5 test -f "$SB/etc/wlanap.pending" && \
   [ -f "$SB/run/wlanap-watch.pid" ] && \
   [ ! -f "$SB/env/wlanappass" ]; then
    ok "always: probe/restart cycle time expires the setup window while unclaimed"
else
    bad "always: unclaimed probe cycle never expired the setup window"; cat "$LOG" 2>/dev/null || true
fi
restarts=$(grep -c "restarting setup AP" "$LOG" 2>/dev/null || echo 0)
sleep 4
if [ ! -f "$RUN/wpa_ap.conf" ] && [ -f "$SB/run/wlanap-watch.pid" ] && \
   [ "$(grep -c "restarting setup AP" "$LOG" 2>/dev/null || echo 0)" = "$restarts" ]; then
    ok "always: closed setup AP stays closed after the probe-cycle expiry"
else
    bad "always: setup AP reopened or watcher exited after probe-cycle expiry"
fi
"$SHELL_UNDER_TEST" "$SB/S41wlanap" stop
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 10 test -f "$RUN/udhcpd_ap.pid" && grep -q "key_mgmt=NONE" "$RUN/wpa_ap.conf" && \
   [ ! -f "$SB/env/wlanappass" ] && [ -f "$SB/etc/wlanap.pending" ]; then
    ok "always: next boot after probe-cycle expiry reopens the open setup AP"
else
    bad "always: next boot after probe-cycle expiry did not reopen the open AP"; cat "$LOG" 2>/dev/null || true
fi

# Case 29 (wlanap=always): a camera claimed AFTER the setup window closed in
# the same boot (e.g. the root password set over eth0) must still reach the
# managed branch: WPA2-PSK AP comes up, the marker is cleared, the watcher
# stays alive.
reset_state
set_unclaimed
echo "always" > "$SB/env/wlanap"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 15 grep -q "closing the AP until the next boot" "$LOG"; then
    set_claimed
    if wait_for 15 grep -q "claimed after the setup window closed" "$LOG" && \
       wait_for 10 grep -q "^sec=wpa2$" "$RUN/state" && \
       wait_for 5 test -f "$RUN/wpa_ap.pid" && wait_for 5 test -f "$RUN/udhcpd_ap.pid" && \
       wait_for 5 test ! -f "$SB/etc/wlanap.pending" && [ -f "$SB/run/wlanap-watch.pid" ]; then
        ok "always: late claim after setup-closed switches to managed WPA2-PSK"
    else
        bad "always: late claim after setup-closed did not reach managed WPA2-PSK"; cat "$LOG" 2>/dev/null || true
    fi
else
    bad "always: setup window did not close before the late-claim test"; cat "$LOG" 2>/dev/null || true
fi

# Case 30 (wlanap=always): credentials appearing after the setup window
# closed still get exactly one STA try; the connect completes onboarding and
# hands the watcher to the managed branch (STA stays connected, so the
# secured AP is not needed while the STA holds).
reset_state
set_unclaimed
echo "always" > "$SB/env/wlanap"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 15 grep -q "closing the AP until the next boot" "$LOG"; then
    echo "HomeWiFi" > "$SB/env/wlanssid"
    touch "$SB/sta_will_connect"
    if wait_for 15 grep -q "credentials appeared after the setup window closed" "$LOG" && \
       wait_for 15 grep -q "STA connected; onboarding complete" "$LOG" && \
       [ "$(grep -c "credentials appeared after the setup window closed" "$LOG" 2>/dev/null || echo 0)" = 1 ] && \
       wait_for 5 test ! -f "$SB/etc/wlanap.pending" && [ -f "$SB/run/wlanap-watch.pid" ]; then
        ok "always: creds after setup-closed get one STA try and complete onboarding"
    else
        bad "always: creds after setup-closed did not complete onboarding cleanly"; cat "$LOG" 2>/dev/null || true
    fi
else
    bad "always: setup window did not close before the late-creds test"; cat "$LOG" 2>/dev/null || true
fi

# Case 31 (wlanap=always, Qodo review: unclaimed must never reach managed):
# an unclaimed camera with saved creds but NO pending marker still onboards
# on the open setup AP (after its saved credentials fail to join). The
# managed branch -- which would generate and persist a wlanappass -- is
# never entered while the camera is unclaimed.
reset_state
set_unclaimed
echo "always" > "$SB/env/wlanap"
echo "HomeWiFi" > "$SB/env/wlanssid"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 15 grep -q "restarting setup AP" "$LOG" && \
   wait_for 10 grep -q "setup AP started on wlan0 (open" "$LOG" && \
   wait_for 20 grep -q "closing the AP until the next boot" "$LOG" && \
   wait_for 10 test -f "$SB/etc/wlanap.pending" && [ ! -f "$SB/env/wlanappass" ] && \
   [ -f "$SB/run/wlanap-watch.pid" ]; then
    ok "always: unclaimed+creds no-marker onboards via the open setup AP, persists nothing"
else
    bad "always: unclaimed+creds no-marker missed the onboarding open AP"; cat "$LOG" 2>/dev/null || true
fi

# Case 32 (wlanap=always, Qodo review: closed window ignores corrected
# credentials): a watcher started on dead saved credentials has had_creds=1,
# so an unclaimed camera that burns the whole setup window on them used to
# ignore wlanssid/wlanpass corrected over the wire until the next boot. The
# closed window must react to the VALUES of the saved credentials: unchanged
# dead ones are never re-tried, corrected ones get exactly one STA try that
# can still complete the onboarding in the same boot.
reset_state
set_unclaimed
echo "always" > "$SB/env/wlanap"
echo "BadWiFi" > "$SB/env/wlanssid"
echo "badpass" > "$SB/env/wlanpass"
"$SHELL_UNDER_TEST" "$SB/S41wlanap" start
if wait_for 25 grep -q "closing the AP until the next boot" "$LOG" && \
   wait_for 5 test ! -f "$RUN/wpa_ap.conf" && \
   [ -f "$SB/etc/wlanap.pending" ] && [ -f "$SB/run/wlanap-watch.pid" ]; then
    ok "always: bad-creds unclaimed camera burns the window and closes the AP"
else
    bad "always: bad-creds camera never reached the closed window"; cat "$LOG" 2>/dev/null || true
fi
ifups=$(grep -c "IFUP: wlan0" "$LOG" 2>/dev/null || echo 0)
sleep 4
if [ "$(grep -c "IFUP: wlan0" "$LOG" 2>/dev/null || echo 0)" = "$ifups" ] && \
   ! grep -q "trying STA once" "$LOG" 2>/dev/null; then
    ok "always: unchanged dead credentials are not re-tried in the closed window"
else
    bad "always: closed window keeps re-trying unchanged credentials"; cat "$LOG" 2>/dev/null || true
fi
# Correct the SSID only (pass still dead, no STA fixture): exactly one try.
echo "GoodWiFi" > "$SB/env/wlanssid"
if wait_for 12 grep -q "credentials changed after the setup window closed; trying STA once" "$LOG" && \
   wait_for 5 [ "$(grep -c "IFUP: wlan0" "$LOG" 2>/dev/null || echo 0)" -gt "$ifups" ]; then
    ifups2=$(grep -c "IFUP: wlan0" "$LOG" 2>/dev/null || echo 0)
    sleep 3
    if [ "$(grep -c "credentials changed after the setup window closed" "$LOG" 2>/dev/null || echo 0)" = 1 ] && \
       [ "$(grep -c "IFUP: wlan0" "$LOG" 2>/dev/null || echo 0)" = "$ifups2" ] && \
       ! grep -q "STA connected" "$LOG" 2>/dev/null; then
        ok "always: corrected SSID alone gets exactly one STA try, no polling retries"
    else
        bad "always: corrected credentials were retried or connected spuriously"; cat "$LOG" 2>/dev/null || true
    fi
else
    bad "always: corrected SSID after the window closed got no STA try"; cat "$LOG" 2>/dev/null || true
fi
# Now correct the passphrase too and let the STA join: onboarding completes
# in the same boot, the marker is cleared and the watcher stays alive.
echo "goodpass123" > "$SB/env/wlanpass"
touch "$SB/sta_will_connect"
if wait_for 15 grep -q "STA connected; onboarding complete" "$LOG" && \
   [ "$(grep -c "credentials changed after the setup window closed" "$LOG" 2>/dev/null || echo 0)" = 2 ] && \
   wait_for 5 test ! -f "$SB/etc/wlanap.pending" && [ -f "$SB/run/wlanap-watch.pid" ]; then
    ok "always: corrected credentials complete onboarding in the same boot, watcher alive"
else
    bad "always: corrected credentials did not complete onboarding"; cat "$LOG" 2>/dev/null || true
fi

reset_state
[ "$fail" -eq 0 ] || exit 1
echo "ALL PASS"
