#!/bin/sh
# Copy the app's diagnostics export from the iPhone every N seconds while a device test runs,
# so the event log (300 lines kept by the app) can be merged afterwards with
# `tools/analyze_alert_test.py --snapshots DIR`. Metadata only. Stops when the file named by $3 appears.
# Usage: tools/alert_test/snapshot_diagnostics.sh <UDID> <out dir> <stop-file> [interval s=60]
set -u
UDID=$1; OUT=$2; STOP=$3; INTERVAL=${4:-60}
mkdir -p "$OUT"
while [ ! -e "$STOP" ]; do
  xcrun devicectl device copy from --device "$UDID" --domain-type appDataContainer \
    --domain-identifier org.hearingsense.HearingSense --source Documents/hearing-sense-diagnostics.txt \
    --destination "$OUT/snapshot_$(date +%H%M%S).txt" >/dev/null 2>&1
  sleep "$INTERVAL"
done
