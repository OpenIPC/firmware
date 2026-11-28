#!/bin/sh
# The NVR image keeps no kernel debug lines in its log.
#
# SigmaStar's display module (mi_disp) prints a debug line for every display
# interrupt, many a second; kept, they push every other line out of syslogd's
# RAM ring within seconds, vigild's included. /etc/default/syslogd comes from
# the common overlay, copied over the target after the packages, so the
# setting is added here, once.
set -eu

TARGET_DIR="${1:?target dir required}"
f="${TARGET_DIR}/etc/default/syslogd"

grep -qs '^SYSLOG_LEVEL=' "$f" && exit 0
mkdir -p "$(dirname "$f")"
printf '\n# NVR image (vigil): drop kernel debug lines (mi_disp prints one per\n# display interrupt).\nSYSLOG_LEVEL=7\n' >> "$f"
