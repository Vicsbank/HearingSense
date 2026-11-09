"""Play the clips of a manifest from the Mac's speakers and write the playback log that
`tools/analyze_alert_test.py` matches against the iPhone diagnostics export.

Usage: python3 -I tools/alert_test/play_clips.py --manifest tools/alert_test/clips_window10.tsv
       --audio <ESC-50 folder>/audio [--gap 25] [--lead-in 8] [--log results/<run>/playback.log]
       [--dry-run]

A manifest row may carry an optional `gap` column: seconds from this clip's start to the next
clip (overrides `--gap` for that row; group B of the Window 10 plan uses 13 s after the siren).

Log format (Mac local time), one line per clip, as the earlier device sessions wrote it:
    HH:MM:SS.mmm play <name> <file> onset+<seconds>
`onset+` is the sound's onset inside the file: the first 10 ms frame whose RMS is within 20 dB
of the clip's loudest frame (ESC-50 clips are padded with silence, up to several seconds).
Playback uses `afplay`; the clip time is taken right before `afplay` starts, so the launch
delay of `afplay` (a few tens of milliseconds, not measured) is inside every latency.
Standard library only (`wave`, `struct`); 16-bit PCM WAV, mono or stereo.
"""
import argparse
import csv
import math
import struct
import subprocess
import sys
import time
import wave
from datetime import datetime
from pathlib import Path

FRAME_SECONDS = 0.01
ONSET_DB_BELOW_PEAK = 20.0


def onset_seconds(path):
    with wave.open(str(path), "rb") as w:
        rate, channels, width, frames = w.getframerate(), w.getnchannels(), w.getsampwidth(), w.getnframes()
        if width != 2:
            raise ValueError(f"{path.name}: {width * 8}-bit samples are not supported (16-bit PCM expected)")
        data = w.readframes(frames)
    samples = struct.unpack(f"<{len(data) // 2}h", data)
    if channels > 1:
        samples = samples[::channels]
    frame = max(int(rate * FRAME_SECONDS), 1)
    rms = []
    for start in range(0, len(samples) - frame + 1, frame):
        chunk = samples[start:start + frame]
        rms.append(math.sqrt(sum(s * s for s in chunk) / frame))
    peak = max(rms) if rms else 0
    if peak <= 0:
        return 0.0
    threshold = peak / (10 ** (ONSET_DB_BELOW_PEAK / 20))
    for index, value in enumerate(rms):
        if value >= threshold:
            return index * frame / rate
    return 0.0


def stamp():
    return datetime.now().strftime("%H:%M:%S.%f")[:-3]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--manifest", required=True)
    ap.add_argument("--audio", required=True, help="folder holding the clips named in the manifest")
    ap.add_argument("--gap", type=float, default=25.0, help="seconds from one clip start to the next")
    ap.add_argument("--lead-in", type=float, default=8.0, help="quiet seconds before the first clip")
    ap.add_argument("--log", default=None, help="playback log path (default: stdout only)")
    ap.add_argument("--dry-run", action="store_true", help="compute onsets and print the schedule; play nothing")
    args = ap.parse_args()

    audio = Path(args.audio)
    with open(args.manifest, newline="") as fh:
        rows = list(csv.DictReader(fh, delimiter="\t"))
    missing = [r["file"] for r in rows if not (audio / r["file"]).exists()]
    if missing:
        raise SystemExit(f"{len(missing)} clip(s) missing under {audio}: {', '.join(missing[:5])} …")
    onsets = {r["file"]: onset_seconds(audio / r["file"]) for r in rows}

    out = open(args.log, "a") if args.log else None

    def log(line):
        print(line)
        sys.stdout.flush()
        if out:
            out.write(line + "\n")
            out.flush()

    utc_offset = -time.timezone / 3600 + (1 if time.localtime().tm_isdst else 0)
    log(f"{stamp()} session {len(rows)} clips, gap {args.gap:g} s, Mac local time (UTC{utc_offset:+g})"
        + (" DRY RUN" if args.dry_run else ""))
    if args.dry_run:
        for r in rows:
            print(f"  {r['name']:<20} {r['file']:<22} {r['class']:<16} {r['expected']:<5} onset+{onsets[r['file']]:.2f}")
        return
    log(f"{stamp()} lead-in {args.lead_in:g} s")
    time.sleep(args.lead_in)
    for r in rows:
        started = time.monotonic()
        log(f"{stamp()} play {r['name']} {r['file']} onset+{onsets[r['file']]:.2f}")
        subprocess.run(["afplay", str(audio / r["file"])], check=False)
        gap = float(r["gap"]) if r.get("gap") else args.gap
        remaining = gap - (time.monotonic() - started)
        if remaining > 0:
            time.sleep(remaining)
    log(f"{stamp()} done")
    if out:
        out.close()


if __name__ == "__main__":
    main()
