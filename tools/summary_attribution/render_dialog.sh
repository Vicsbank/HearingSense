#!/bin/bash
# Renders one Window 10 group D dialog (fictional, SYNTHETIC speech) one line per file with the macOS
# text-to-speech voices. Usage: render_dialog.sh w10f  ->  data/test_signals/window10f/<id>.aiff (not committed).
set -euo pipefail
name="${1:?usage: render_dialog.sh w10f}"
root="$(cd "$(dirname "$0")/../.." && pwd)"
out="$root/data/test_signals/window${name#w}"
mkdir -p "$out"
tail -n +2 "$root/tools/summary_attribution/dialog_$name.tsv" | while IFS=$'\t' read -r id voice text; do
    say -v "$voice" -o "$out/$id.aiff" "$text"
    echo "$id ($voice)"
done
