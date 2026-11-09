#!/bin/bash
# Renders the Window 10 group D held-out dialog (fictional, SYNTHETIC speech) one line per file with the
# macOS text-to-speech voices. Output: data/test_signals/window10e/<id>.aiff (not committed).
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
out="$root/data/test_signals/window10e"
mkdir -p "$out"
tail -n +2 "$root/tools/summary_attribution/dialog_w10e.tsv" | while IFS=$'\t' read -r id voice text; do
    say -v "$voice" -o "$out/$id.aiff" "$text"
    echo "$id ($voice)"
done
