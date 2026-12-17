#!/usr/bin/env python3
"""Three-minute evaluation windows of real far-field English conversation, for diarization v2.

AMI Meeting Corpus (CC BY 4.0, https://groups.inf.ed.ac.uk/ami/corpus/), meetings ES2004a, IS1009a
and TS3003a (three rooms, four speakers each): the first channel of the table microphone array
(`Array1-01`, one distant microphone, as a phone lying on the table hears a conversation) and the
headset mix, with the reference turns of https://github.com/pyannote/AMI-diarization-setup
(only_words). The files are expected in data/downloads/ami (see docs/DIARIZATION_V2_NOTES.md for
the URLs and sizes); nothing is downloaded here and nothing of it is committed.

    python3 tools/diarization_test/prepare_ami_farfield.py

Per meeting, two windows are chosen from the reference turns: `calm` (least talking at the same
time) and `busy` (most). Writes to data/test_signals/diarization_v2/:

  <meeting>_<calm|busy>_far.wav     the array microphone
  <meeting>_<calm|busy>_head.wav    the headset mix of the same window
  <meeting>_<kind>_far_bg<N>.wav    the array window with another meeting's array audio mixed in
                                    N dB below its speech: real people in a real room, further
                                    away (their speakers are numbered from 11)
  *.turns.json                      reference turns: [{"speaker", "start", "end"}]
  *.background.json                 the reference speakers that are background
"""
from __future__ import annotations

import array
import json
import math
import sys
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
DOWNLOADS = ROOT / "data/downloads/ami"
OUTPUT = ROOT / "data/test_signals/diarization_v2"
MEETINGS = ("ES2004a", "IS1009a", "TS3003a")
WINDOW = 180.0
STEP = 30.0
MERGE_GAP = 0.25
BACKGROUND_LEVELS = (10, 20)


def read(path: Path) -> tuple[array.array, int]:
    with wave.open(str(path), "rb") as file:
        assert file.getnchannels() == 1 and file.getsampwidth() == 2, path
        return array.array("h", file.readframes(file.getnframes())), file.getframerate()


def write(path: Path, samples: array.array, rate: int) -> None:
    with wave.open(str(path), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(rate)
        file.writeframes(samples.tobytes())


def rttm(meeting: str) -> list[tuple[str, float, float]]:
    turns = []
    for line in (DOWNLOADS / f"{meeting}.rttm").read_text().splitlines():
        fields = line.split()
        turns.append((fields[7], float(fields[3]), float(fields[3]) + float(fields[4])))
    return turns


def window_turns(turns, start: float, first_number: int = 1) -> list[dict]:
    end = start + WINDOW
    numbers: dict[str, int] = {}
    merged: list[dict] = []
    for a, b, label in sorted((max(a, start) - start, min(b, end) - start, label) for label, a, b in turns if a < end and b > start):
        number = numbers.setdefault(label, len(numbers) + first_number)
        last = next((item for item in reversed(merged) if item["speaker"] == number), None)
        if last is not None and a - last["end"] <= MERGE_GAP:
            last["end"] = max(last["end"], round(b, 3))
        else:
            merged.append({"speaker": number, "start": round(a, 3), "end": round(b, 3)})
    return sorted(merged, key=lambda item: item["start"])


def overlap_and_speech(turns: list[dict]) -> tuple[float, float, int]:
    cuts = sorted({t["start"] for t in turns} | {t["end"] for t in turns})
    overlap = speech = 0.0
    for a, b in zip(cuts, cuts[1:]):
        active = sum(1 for t in turns if t["start"] < b and t["end"] > a)
        speech += (b - a) * active
        if active >= 2:
            overlap += b - a
    seconds: dict[int, float] = {}
    for t in turns:
        seconds[t["speaker"]] = seconds.get(t["speaker"], 0) + t["end"] - t["start"]
    return overlap, speech, sum(1 for value in seconds.values() if value >= 5)


def speech_rms(samples, rate: int, turns: list[dict]) -> float:
    total, count = 0.0, 0
    for turn in turns:
        piece = samples[int(turn["start"] * rate):int(turn["end"] * rate)]
        total += sum(float(s) * s for s in piece)
        count += len(piece)
    return math.sqrt(total / max(count, 1))


def main() -> int:
    missing = [name for meeting in MEETINGS for name in (f"{meeting}.Array1-01.wav", f"{meeting}.Mix-Headset.wav", f"{meeting}.rttm")
               if not (DOWNLOADS / name).exists()]
    if missing:
        print("Missing in data/downloads/ami: " + ", ".join(missing))
        return 1
    OUTPUT.mkdir(parents=True, exist_ok=True)
    chosen: dict[str, dict[str, float]] = {}
    audio: dict[str, tuple[array.array, int]] = {}
    for meeting in MEETINGS:
        far, rate = read(DOWNLOADS / f"{meeting}.Array1-01.wav")
        head, head_rate = read(DOWNLOADS / f"{meeting}.Mix-Headset.wav")
        assert rate == head_rate
        audio[meeting] = (far, rate)
        turns = rttm(meeting)
        length = min(len(far), len(head)) / rate
        candidates = []
        start = 0.0
        while start + WINDOW <= length:
            inside = window_turns(turns, start)
            overlap, speech, speakers = overlap_and_speech(inside)
            # Windows with a real conversation: several people, mostly talk.
            if speakers >= 3 and speech >= 100:
                candidates.append((overlap, start))
            start += STEP
        calm, busy = min(candidates), max(candidates)
        chosen[meeting] = {"calm": calm[1], "busy": busy[1]}
        for kind, start in chosen[meeting].items():
            inside = window_turns(turns, start)
            overlap, speech, speakers = overlap_and_speech(inside)
            a, b = int(start * rate), int((start + WINDOW) * rate)
            for suffix, source in (("far", far), ("head", head)):
                name = f"{meeting}_{kind}_{suffix}"
                write(OUTPUT / f"{name}.wav", source[a:b], rate)
                (OUTPUT / f"{name}.turns.json").write_text(json.dumps(inside, indent=1))
            print(f"{meeting}_{kind}: from {start:.0f} s, {speakers} speakers with 5 s or more, {speech:.0f} s speech, {overlap:.1f} s overlapping")
    # Background: the calm window of the next meeting (another room, other people), quieter.
    for index, meeting in enumerate(MEETINGS):
        other = MEETINGS[(index + 1) % len(MEETINGS)]
        far, rate = audio[meeting]
        other_far, other_rate = audio[other]
        assert other_rate == rate
        other_start = chosen[other]["calm"]
        back = other_far[int(other_start * rate):int((other_start + WINDOW) * rate)]
        back_turns = window_turns(rttm(other), other_start, first_number=11)
        for kind in ("calm", "busy"):
            start = chosen[meeting][kind]
            front = far[int(start * rate):int((start + WINDOW) * rate)]
            front_turns = window_turns(rttm(meeting), start)
            front_level, back_level = speech_rms(front, rate, front_turns), speech_rms(back, rate, back_turns)
            for level in BACKGROUND_LEVELS:
                gain = front_level / back_level * 10 ** (-level / 20)
                mixed = array.array("h", (max(-32768, min(32767, round(f + b * gain))) for f, b in zip(front, back)))
                name = f"{meeting}_{kind}_far_bg{level}"
                write(OUTPUT / f"{name}.wav", mixed, rate)
                (OUTPUT / f"{name}.turns.json").write_text(json.dumps(sorted(front_turns + back_turns, key=lambda t: t["start"]), indent=1))
                (OUTPUT / f"{name}.background.json").write_text(json.dumps(sorted({t["speaker"] for t in back_turns})))
                print(f"{name}: {other} mixed in {level} dB below the speech of {meeting}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
