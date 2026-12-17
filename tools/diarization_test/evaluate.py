#!/usr/bin/env python3
"""Runs hs-diarize over a folder of test recordings and prints one table (Mac, forward only).

    python3 tools/diarization_test/evaluate.py [folder] [--match text] [--label text] [-- hs-diarize options…]

Per recording: speakers found, DER, and how the reference turns of a second or more ("utterances";
these recordings have no transcript) come out of the alignment. Where `<name>.background.json`
lists the reference speakers that are not part of the conversation:

  leak   of the seconds in which only background speakers talk: those the diarizer gives to a
         voice not marked as background (speech there would be summarized as the conversation's)
  lost   of the seconds in which only the conversation talks: those given only to voices marked
         as background
"""
from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
TOOL = ROOT / "packages/SpeakerDiarizationRuntime/.build/release/hs-diarize"


def main() -> int:
    arguments = sys.argv[1:]
    extra: list[str] = []
    if "--" in arguments:
        extra = arguments[arguments.index("--") + 1:]
        arguments = arguments[:arguments.index("--")]
    match = label = ""
    if "--match" in arguments:
        match = arguments.pop(arguments.index("--match") + 1)
        arguments.remove("--match")
    if "--label" in arguments:
        label = arguments.pop(arguments.index("--label") + 1)
        arguments.remove("--label")
    folder = Path(arguments[0]) if arguments else ROOT / "data/test_signals/diarization_v2"
    print(f"{'recording':28} {'found':>6} {'DER':>6} {'right':>5} {'wrong':>5} {'none':>5} {'leak':>9} {'lost':>9} {'sec':>5}  {label}")
    totals = {"right": 0, "wrong": 0, "none": 0, "error": 0.0, "speech": 0.0}
    for audio in sorted(folder.glob("*.wav")):
        name = audio.stem
        reference = folder / f"{name}.turns.json"
        if match not in name or not reference.exists():
            continue
        background_file = folder / f"{name}.background.json"
        known = ["--background", str(background_file)] if background_file.exists() else []
        run = subprocess.run([str(TOOL), str(audio), "--reference", str(reference), "--json", *known, *extra], capture_output=True, text=True)
        if run.returncode != 0:
            print(f"{name:28} FAILED: {run.stderr.strip().splitlines()[-1] if run.stderr.strip() else run.returncode}")
            continue
        report = json.loads(run.stdout[run.stdout.index("{"):])
        tally = report["turn_tally"]
        leak = lost = ""
        if "background_time" in report:
            time = report["background_time"]
            leak = f"{time['back_as_front']:.0f}/{time['back_only']:.0f}s"
            lost = f"{time['front_as_back']:.0f}/{time['front_only']:.0f}s"
        totals["right"] += tally["right"]
        totals["wrong"] += tally["wrong"]
        totals["none"] += tally["unassigned"]
        totals["error"] += report["der"] * report["reference_speech_seconds"]
        totals["speech"] += report["reference_speech_seconds"]
        print(f"{name:28} {report['speakers']:>3}/{report['reference_speakers']:<2} {report['der'] * 100:5.1f}% {tally['right']:5} {tally['wrong']:5} "
              f"{tally['unassigned']:5} {leak:>9} {lost:>9} {report['diarization_seconds']:5.2f}")
    if totals["speech"]:
        print(f"{'all':28} {'':6} {totals['error'] / totals['speech'] * 100:5.1f}% {totals['right']:5} {totals['wrong']:5} {totals['none']:5}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
