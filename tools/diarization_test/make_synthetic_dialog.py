#!/usr/bin/env python3
"""Builds synthetic multi-speaker test audio for the speaker-diarization feature.

Three macOS system voices read an invented planning conversation (no real person, no recording).
Two mixes of the same script are written, each with the exact time of every utterance:

  turns       the speakers take turns, with short pauses between them
  crosstalk   people cut in: about every second turn starts before the one before has ended,
              and short agreements ("Right.") are said while someone else is talking

Output, per mix, in data/test_signals/diarization_v1/ (not in Git, regenerable):
  <mix>.wav            16 kHz mono 16-bit
  <mix>.turns.json     reference turns: [{"speaker": 1, "start": 0.31, "end": 4.02}, ...]
  <mix>.script.json    the utterances: speaker, start, end, text

    python3 tools/diarization_test/make_synthetic_dialog.py

Another dialogue (summary fact score, tools/summary_facts/dialogs/*.json: name, voices, script):

    python3 tools/diarization_test/make_synthetic_dialog.py --dialog tools/summary_facts/dialogs/clinic.json

writes <name>_turns.* and <name>_crosstalk.* to data/test_signals/summary_facts_v1/. With --dialog
(also `--dialog science_fair` for the built-in script) a recording of each voice alone is written
too, <name>_enroll_<speaker>.wav: about ten seconds of other sentences, for the test of recognizing
the listener's own voice.

Needs macOS (`say`, `afconvert`). Deterministic apart from the system voices themselves.
"""
from __future__ import annotations

import array
import json
import os
import random
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

RATE = 16000
VOICES = {1: "Samantha", 2: "Daniel", 3: "Karen"}
OUTPUT = Path(__file__).resolve().parent.parent.parent / "data/test_signals/diarization_v1"
# For trying other voices: HS_DIARIZATION_VOICES="Samantha,Daniel,Moira" HS_DIARIZATION_OUTPUT=/some/folder
if os.environ.get("HS_DIARIZATION_VOICES"):
    VOICES = dict(enumerate(os.environ["HS_DIARIZATION_VOICES"].split(","), start=1))
if os.environ.get("HS_DIARIZATION_OUTPUT"):
    OUTPUT = Path(os.environ["HS_DIARIZATION_OUTPUT"])

# (speaker, text). Invented: a group planning a science fair stand.
SCRIPT: list[tuple[int, str]] = [
    (1, "Okay, let's go through the plan for the science fair on Saturday."),
    (2, "Sure. The doors open at nine, so we should be there by eight fifteen to set up."),
    (3, "I can bring the poster boards, but I need someone to help me carry the table."),
    (1, "I'll help with the table. My dad is driving us, and the car has room for all of it."),
    (2, "Great. Did anyone print the consent forms yet?"),
    (3, "Not yet. The library printer is broken, so I'll print them at home tonight."),
    (1, "We need forty copies, not thirty. Mister Alvarez said more classes are coming."),
    (2, "Forty, got it. I'll also bring the extension cord and two power strips."),
    (3, "Our stand is number seventeen, next to the gym entrance."),
    (1, "Wait, I thought it was moved. Let me check the email again."),
    (2, "It was moved. We're at stand twenty three now, by the cafeteria doors."),
    (3, "Okay, twenty three. That's actually better, there's more light there."),
    (1, "Now the demo. The microphone test takes about four minutes per visitor."),
    (2, "That's too long. If we cut the second sound sample we get it down to two and a half."),
    (3, "I'd rather keep both samples and shorten the explanation instead."),
    (1, "Let's try it your way first, and time it on Friday after school."),
    (2, "Friday works for me, but only until four thirty. I have practice after that."),
    (3, "Then we meet at three fifteen in room two oh four."),
    (1, "Room two oh four is taken on Fridays. The physics lab is free, though."),
    (2, "Physics lab at three fifteen, then. I'll bring the laptop and the charger."),
    (3, "Don't forget the headphones. Last time we only had one pair."),
    (1, "I ordered three more pairs. They arrive on Thursday, they cost eighteen dollars each."),
    (2, "Who is paying for those? We only have sixty dollars left in the budget."),
    (3, "Fifty four dollars for headphones leaves six. That's enough for tape and markers."),
    (1, "Good. I'll keep the receipt and give it to Miss Chen on Monday."),
    (2, "One more thing. The judges come by between eleven and noon."),
    (3, "So nobody goes to lunch before twelve. We eat in shifts after that."),
    (1, "I'll take the first shift at the stand, from twelve to twelve thirty."),
    (2, "Then I'll take twelve thirty to one, and Karen's group covers us after that."),
    (3, "My cousin might come too. She wants to try the hearing test."),
    (1, "That's fine, as long as she signs the form like everyone else."),
    (2, "About the slides. I changed the title and fixed the chart on page five."),
    (3, "The colors on that chart were hard to read. Did you make the lines thicker?"),
    (2, "Yes, and I switched to blue and orange so it works on the projector."),
    (1, "Send me the file tonight and I'll check the spelling."),
    (3, "And the list of sources. We still need the page numbers for two of the books."),
    (1, "I have one of them at home. The other one is due back at the library tomorrow."),
    (2, "I'll go to the library at lunch and write the page numbers down."),
    (3, "Perfect. So Friday at three fifteen in the physics lab, and Saturday at eight fifteen at the school."),
    (1, "And everyone wears the blue team shirt on Saturday."),
    (2, "Mine has a paint stain, but I'll wear it anyway."),
    (3, "Nobody will notice. Okay, I think that's everything."),
    (1, "Thanks, both of you. See you on Friday."),
]

PREFIX = ""
# Read by each voice alone as the listener's enrollment (none of it is in a dialogue).
ENROLLMENT = ("The quick brown fox jumps over the lazy dog. I usually take the early train, and I read on the way. "
              "On weekends I like to walk along the river with a cup of coffee and watch the boats go by.")

BACKCHANNELS = ["Right.", "Yeah, exactly.", "Okay.", "Mm, sure.", "Good idea.", "Oh, okay."]


def synthesize(text: str, voice: str, scratch: Path, name: str) -> array.array:
    aiff = scratch / f"{name}.aiff"
    wav = scratch / f"{name}.wav"
    subprocess.run(["say", "-v", voice, "-o", str(aiff), text], check=True)
    subprocess.run(["afconvert", "-f", "WAVE", "-d", f"LEI16@{RATE}", "-c", "1", str(aiff), str(wav)], check=True)
    with wave.open(str(wav)) as handle:
        samples = array.array("h", handle.readframes(handle.getnframes()))
    return trimmed(samples)


def trimmed(samples: array.array, threshold: int = 250) -> array.array:
    """Without the silence before the first and after the last audible sample."""
    first = next((i for i, value in enumerate(samples) if abs(value) > threshold), 0)
    last = next((i for i in range(len(samples) - 1, -1, -1) if abs(samples[i]) > threshold), len(samples) - 1)
    return samples[first : last + 1]


def build(mix: str, clips: list[array.array], extras: dict[str, array.array]) -> None:
    random.seed({"turns": 11, "crosstalk": 23}[mix])
    placed: list[dict] = []
    position = 0.4
    previous_end = 0.0
    for index, ((speaker, text), clip) in enumerate(zip(SCRIPT, clips)):
        duration = len(clip) / RATE
        if mix == "crosstalk" and index > 0 and random.random() < 0.55:
            # Cuts in before the previous speaker has finished.
            start = max(previous_end - random.uniform(0.6, 1.6), placed[-1]["start"] + 0.5)
        else:
            start = previous_end + random.uniform(0.25, 0.6) if index else position
        placed.append({"speaker": speaker, "start": start, "end": start + duration, "text": text, "clip": clip})
        previous_end = start + duration
        if mix == "crosstalk" and duration > 3.5 and random.random() < 0.4:
            # A short agreement from someone else, said in the middle of this utterance.
            other = random.choice([s for s in VOICES if s != speaker])
            word = random.choice(BACKCHANNELS)
            extra = extras[f"{other}:{word}"]
            at = start + random.uniform(1.0, duration - 1.5)
            placed.append({"speaker": other, "start": at, "end": at + len(extra) / RATE, "text": word, "clip": extra})
    total = int((max(item["end"] for item in placed) + 0.5) * RATE)
    mixed = [0] * total
    for item in placed:
        offset = int(item["start"] * RATE)
        for i, value in enumerate(item["clip"]):
            mixed[offset + i] += value
    peak = max(1, max(abs(value) for value in mixed))
    scale = min(1.0, 30000 / peak)
    out = array.array("h", (int(value * scale) for value in mixed))
    OUTPUT.mkdir(parents=True, exist_ok=True)
    with wave.open(str(OUTPUT / f"{PREFIX}{mix}.wav"), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(RATE)
        handle.writeframes(out.tobytes())
    placed.sort(key=lambda item: item["start"])
    turns = [{"speaker": item["speaker"], "start": round(item["start"], 3), "end": round(item["end"], 3)} for item in placed]
    script = [dict(turn, text=item["text"]) for turn, item in zip(turns, placed)]
    (OUTPUT / f"{PREFIX}{mix}.turns.json").write_text(json.dumps(turns, indent=1))
    (OUTPUT / f"{PREFIX}{mix}.script.json").write_text(json.dumps(script, indent=1))
    overlap = overlap_seconds(turns)
    speech = sum(turn["end"] - turn["start"] for turn in turns)
    print(f"{PREFIX}{mix}: {total / RATE:.1f} s, {len(turns)} utterances, {overlap:.1f} s with two or more speakers "
          f"({100 * overlap / (total / RATE):.0f}% of the time, {speech:.0f} speaker-seconds)")


def overlap_seconds(turns: list[dict]) -> float:
    cuts = sorted({t for turn in turns for t in (turn["start"], turn["end"])})
    seconds = 0.0
    for a, b in zip(cuts, cuts[1:]):
        active = {turn["speaker"] for turn in turns if turn["start"] < b and turn["end"] > a}
        if len(active) >= 2:
            seconds += b - a
    return seconds


def main() -> int:
    global SCRIPT, VOICES, OUTPUT, PREFIX
    if sys.platform != "darwin":
        print("Needs macOS (say, afconvert).", file=sys.stderr)
        return 1
    dialog = sys.argv[sys.argv.index("--dialog") + 1] if "--dialog" in sys.argv[1:-1] else None
    if dialog:
        PREFIX = "science_fair_"
        if dialog != "science_fair":
            loaded = json.loads(Path(dialog).read_text())
            SCRIPT = [(int(speaker), text) for speaker, text in loaded["script"]]
            VOICES = dict(enumerate(loaded["voices"], start=1))
            PREFIX = loaded["name"] + "_"
        if not os.environ.get("HS_DIARIZATION_OUTPUT"):
            OUTPUT = OUTPUT.parent / "summary_facts_v1"
    with tempfile.TemporaryDirectory() as folder:
        scratch = Path(folder)
        clips = [synthesize(text, VOICES[speaker], scratch, f"line{index}") for index, (speaker, text) in enumerate(SCRIPT)]
        extras = {f"{speaker}:{word}": synthesize(word, voice, scratch, f"extra{speaker}{n}")
                  for speaker, voice in VOICES.items() for n, word in enumerate(BACKCHANNELS)}
        for mix in ("turns", "crosstalk"):
            build(mix, clips, extras)
        if dialog:
            for speaker, voice in VOICES.items():
                samples = synthesize(ENROLLMENT, voice, scratch, f"enroll{speaker}")
                with wave.open(str(OUTPUT / f"{PREFIX}enroll_{speaker}.wav"), "wb") as handle:
                    handle.setnchannels(1)
                    handle.setsampwidth(2)
                    handle.setframerate(RATE)
                    handle.writeframes(samples.tobytes())
    print(f"Written to {OUTPUT}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
