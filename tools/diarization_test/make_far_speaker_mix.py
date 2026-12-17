#!/usr/bin/env python3
"""Adds a quiet, reverberant "someone on the phone across the room" to the AMI excerpts.

The foreground is a real meeting excerpt (prepare_ami_excerpts.py). The far speaker is a macOS
system voice reading an invented one-sided phone call (no real person), put through a simple
Schroeder reverberator and mixed in so that its speech is LEVEL dB quieter than the meeting's
speech. A first stand-in: a synthetic voice with synthetic reverberation is not a real far talker.

    python3 tools/diarization_test/make_far_speaker_mix.py

Writes to data/test_signals/diarization_v1/ (not in Git), per excerpt and level:
  <excerpt>_far<level>.wav          16 kHz mono 16-bit
  <excerpt>_far<level>.turns.json   reference turns; the far speaker is speaker 9
"""
from __future__ import annotations

import array
import json
import math
import subprocess
import tempfile
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
FOLDER = ROOT / "data/test_signals/diarization_v1"
RATE = 16000
FAR_SPEAKER = 9
VOICE = "Daniel"
LEVELS = (10, 20)
CALL = [
    "Hi, it's me. Yes, I just got out of the lecture.",
    "No, the bus was late again, so I walked the last part.",
    "Can you tell grandma that I will call her on Sunday afternoon?",
    "I left my blue jacket in your car, I think. Could you check the back seat?",
    "The dentist moved my appointment to the fourteenth, at half past ten.",
    "Okay. And the parcel, did it arrive? It should be two boxes.",
    "Right. I will pick up bread and some milk on the way home.",
    "No, don't wait for me with dinner, I will be there around eight.",
    "Yes. Yes, I know. I already paid that bill last week.",
    "Tell him the charger is in the top drawer of my desk.",
    "All right, I have to go now. Talk to you later. Bye.",
]


def read(path: Path) -> array.array:
    with wave.open(str(path), "rb") as file:
        assert file.getframerate() == RATE and file.getnchannels() == 1 and file.getsampwidth() == 2, path
        return array.array("h", file.readframes(file.getnframes()))


def say(text: str, folder: Path, index: int) -> array.array:
    aiff, wav = folder / f"{index}.aiff", folder / f"{index}.wav"
    subprocess.run(["say", "-v", VOICE, "-o", str(aiff), text], check=True)
    subprocess.run(["afconvert", "-f", "WAVE", "-d", f"LEI16@{RATE}", "-c", "1", str(aiff), str(wav)], check=True)
    return read(wav)


def reverberate(dry: list[float]) -> list[float]:
    """Four parallel combs and two all-passes (Schroeder), about 0.7 s decay, mostly wet."""
    wet = [0.0] * len(dry)
    for delay, gain in ((1116, 0.84), (1188, 0.83), (1277, 0.82), (1356, 0.81)):
        line = [0.0] * delay
        position = 0
        for index, sample in enumerate(dry):
            out = line[position]
            line[position] = sample + out * gain
            position = (position + 1) % delay
            wet[index] += out * 0.25
    for delay, gain in ((225, 0.5), (556, 0.5)):
        line = [0.0] * delay
        position = 0
        for index, sample in enumerate(wet):
            delayed = line[position]
            line[position] = sample + delayed * gain
            wet[index] = delayed - sample * gain
            position = (position + 1) % delay
    return [0.25 * d + w for d, w in zip(dry, wet)]


def speech_rms(samples, spans) -> float:
    total, count = 0.0, 0
    for start, end in spans:
        for sample in samples[int(start * RATE):int(end * RATE)]:
            total += float(sample) * sample
            count += 1
    return math.sqrt(total / max(count, 1))


def main() -> None:
    with tempfile.TemporaryDirectory() as temporary:
        lines = [say(text, Path(temporary), index) for index, text in enumerate(CALL)]
    for excerpt in ("ami_calm", "ami_crosstalk"):
        meeting = read(FOLDER / f"{excerpt}.wav")
        turns = json.loads((FOLDER / f"{excerpt}.turns.json").read_text())
        # The call's lines, with the pauses of listening to the other end, over the excerpt.
        far = [0.0] * len(meeting)
        spans = []
        position = int(4.0 * RATE)
        index = 0
        while True:
            line = lines[index % len(lines)]
            if position + len(line) >= len(meeting):
                break
            for offset, sample in enumerate(line):
                far[position + offset] = float(sample)
            spans.append((position / RATE, (position + len(line)) / RATE))
            position += len(line) + int((3.0 + 2.5 * (index % 3)) * RATE)
            index += 1
        far = reverberate(far)
        foreground = speech_rms(meeting, [(t["start"], t["end"]) for t in turns])
        background = speech_rms(far, spans)
        for level in LEVELS:
            gain = foreground / background * 10 ** (-level / 20)
            mixed = array.array("h", (max(-32768, min(32767, round(m + f * gain))) for m, f in zip(meeting, far)))
            name = f"{excerpt}_far{level}"
            with wave.open(str(FOLDER / f"{name}.wav"), "wb") as file:
                file.setnchannels(1)
                file.setsampwidth(2)
                file.setframerate(RATE)
                file.writeframes(mixed.tobytes())
            reference = turns + [{"speaker": FAR_SPEAKER, "start": round(s, 3), "end": round(e, 3)} for s, e in spans]
            (FOLDER / f"{name}.turns.json").write_text(json.dumps(sorted(reference, key=lambda t: t["start"]), indent=1))
            print(f"{name}: far speaker {sum(e - s for s, e in spans):.1f} s in {len(spans)} lines, {level} dB below the meeting's speech")


if __name__ == "__main__":
    main()
