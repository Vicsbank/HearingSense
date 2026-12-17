#!/usr/bin/env python3
"""Enrollment recordings for the "listener's own voice" test, and the test itself.

For each evaluation window of prepare_ami_farfield.py and each of its speakers: ten seconds of that
person talking alone, taken from the headset mix of the same meeting outside the window (close and
clean, as a listener would record their own voice once), written as <window>_enroll<speaker>.wav.
Then hs-diarize is run on the table-microphone window with each enrollment in turn.

    python3 tools/diarization_test/make_enrollment.py [-- hs-diarize options…]

Printed per window and enrolled speaker: whether the voice was found, how many of that speaker's
utterances are recognized as theirs / given to another voice, and how many of the other people's
utterances are taken for theirs.
"""
from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import prepare_ami_farfield as ami  # noqa: E402

TOOL = ami.ROOT / "packages/SpeakerDiarizationRuntime/.build/release/hs-diarize"
SECONDS = 10.0


def main() -> int:
    extra = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    totals = {"mine": 0, "mine_as_me": 0, "mine_as_other": 0, "others": 0, "others_as_me": 0, "found": 0, "cases": 0}
    print(f"{'window':22} {'me':>3} {'found':>5} {'mine':>5} {'as me':>5} {'as other':>8} {'others':>6} {'as me':>5}")
    for meeting in ami.MEETINGS:
        head, rate = ami.read(ami.DOWNLOADS / f"{meeting}.Mix-Headset.wav")
        turns = ami.rttm(meeting)
        length = len(head) / rate
        for kind in ("calm", "busy"):
            name = f"{meeting}_{kind}_far"
            reference = json.loads((ami.OUTPUT / f"{name}.turns.json").read_text())
            # Find the window again: the start whose turns give this reference.
            start = next(s * ami.STEP for s in range(int(length / ami.STEP)) if ami.window_turns(turns, s * ami.STEP) == reference)
            numbers: dict[str, int] = {}
            for a, b, label in sorted((max(a, start), min(b, start + ami.WINDOW), label) for label, a, b in turns if a < start + ami.WINDOW and b > start):
                numbers.setdefault(label, len(numbers) + 1)
            for label, number in numbers.items():
                # This speaker alone, outside the window (with a margin).
                pieces, have = [], 0.0
                for who, a, b in sorted(turns, key=lambda t: t[1]):
                    if who != label or b - a < 1.5 or (a < start + ami.WINDOW + 5 and b > start - 5):
                        continue
                    if any(other != label and x < b + 0.3 and y > a - 0.3 for other, x, y in turns):
                        continue
                    pieces.append((a, b))
                    have += b - a
                    if have >= SECONDS:
                        break
                if have < 6:
                    continue
                enrollment = ami.array.array("h")
                for a, b in pieces:
                    enrollment.extend(head[int(a * rate):int(b * rate)])
                enrollment = enrollment[:int(SECONDS * rate)]
                path = ami.OUTPUT / f"{name}_enroll{number}.wav"
                ami.write(path, enrollment, rate)
                run = subprocess.run([str(TOOL), str(ami.OUTPUT / f"{name}.wav"), "--reference", str(ami.OUTPUT / f"{name}.turns.json"),
                                      "--enroll", str(path), "--me", str(number), "--json", *extra], capture_output=True, text=True)
                if run.returncode != 0:
                    print(f"{name:22} {number:3} FAILED")
                    continue
                me = json.loads(run.stdout[run.stdout.index("{"):])["me"]
                if me["mine"] == 0:
                    continue
                print(f"{name:22} {number:3} {'yes' if me['found'] else 'no':>5} {me['mine']:5} {me['mine_as_me']:5} {me['mine_as_other']:8} {me['others']:6} {me['others_as_me']:5}")
                for key in ("mine", "mine_as_me", "mine_as_other", "others", "others_as_me"):
                    totals[key] += me[key]
                totals["found"] += 1 if me["found"] else 0
                totals["cases"] += 1
    print(f"{'all':22} {'':3} {totals['found']:2}/{totals['cases']:<2} {totals['mine']:5} {totals['mine_as_me']:5} {totals['mine_as_other']:8} {totals['others']:6} {totals['others_as_me']:5}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
