#!/bin/bash
# Summary benchmark v1: renders every dialog with macOS text-to-speech (SYNTHETIC, one file per line,
# data/test_signals/benchmark_v1/, not committed) and transcribes it with the production Apple
# recognizer through `hs-speech-eval transcribe-list` (results/summary_benchmark_v1/transcripts/).
# Usage: tools/summary_benchmark/render_and_transcribe.sh dev|test|dev2|test2|all [OUT_SUBDIR [--mix file:PATH --snr N]]
set -euo pipefail
split="${1:?usage: render_and_transcribe.sh SPLIT [OUT_SUBDIR [hs-speech-eval mix options]]}"
subdir="${2:-transcripts}"
shift $(( $# < 2 ? $# : 2 ))
root="$(cd "$(dirname "$0")/../.." && pwd)"
audio="$root/data/test_signals/benchmark_v1"
out="$root/results/summary_benchmark_v1/$subdir"
mkdir -p "$audio/tsv" "$out"
python3 "$root/tools/summary_benchmark/build.py" --split "$split" --emit-tsv "$audio/tsv" >/dev/null
(cd "$root/packages/HearingSenseKit" && swift build -c release --product hs-speech-eval >/dev/null)
eval_tool="$root/packages/HearingSenseKit/.build/release/hs-speech-eval"
for tsv in "$audio"/tsv/*.tsv; do
    id="$(basename "$tsv" .tsv)"
    case "$split" in dev) [[ "$id" == d* ]] || continue;; test) [[ "$id" == t* ]] || continue;;
        dev2) [[ "$id" == m* ]] || continue;; test2) [[ "$id" == n* ]] || continue;; esac
    mkdir -p "$audio/$id"
    if [ ! -f "$audio/$id/$(tail -n 1 "$tsv" | cut -f1).aiff" ]; then
        tail -n +2 "$tsv" | while IFS=$'\t' read -r line voice text; do
            say -v "$voice" -o "$audio/$id/$line.aiff" "$text"
        done
    fi
    "$eval_tool" transcribe-list --list "$tsv" --audio "$audio/$id" "$@" --out "$out/$id.json" | tail -1
done
