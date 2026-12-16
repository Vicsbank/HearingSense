#!/usr/bin/env python3
"""Cuts three-minute excerpts with reference turns out of one AMI meeting, for the diarization tests.

AMI Meeting Corpus (CC BY 4.0, https://groups.inf.ed.ac.uk/ami/corpus/): meeting ES2004a, the headset
mix (one channel, 16 kHz, 33.6 MB), with the word-level reference turns of
https://github.com/pyannote/AMI-diarization-setup (only_words). Real people talking over each other,
which synthetic voices do not reproduce. Nothing of it is committed: audio and turns stay under data/.

    python3 tools/diarization_test/prepare_ami_excerpts.py           # downloads when missing

Writes to data/test_signals/diarization_v1/:
  ami_calm.wav / .turns.json        0:00 – 3:00, 3 speakers, little overlap
  ami_crosstalk.wav / .turns.json   8:00 – 11:00, 4 speakers, about a fifth of the time overlapping
"""
from __future__ import annotations

import hashlib
import json
import sys
import urllib.request
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
DOWNLOADS = ROOT / "data/downloads/ami"
OUTPUT = ROOT / "data/test_signals/diarization_v1"
SOURCES = {
    "ES2004a.Mix-Headset.wav": ("https://groups.inf.ed.ac.uk/ami/AMICorpusMirror/amicorpus/ES2004a/audio/ES2004a.Mix-Headset.wav",
                                "3e2560b19bee6952c7c7ce041b0f1ea8a7ea9468044c4eea79d2a2c67e24ab0f"),
    "ES2004a.rttm": ("https://raw.githubusercontent.com/pyannote/AMI-diarization-setup/main/only_words/rttms/test/ES2004a.rttm",
                     "9869c6146c2fd9595403edb36c2caeda65c12ffa2c0af4ce48d6814b673fd5a9"),
}
EXCERPTS = {"ami_calm": (0.0, 180.0), "ami_crosstalk": (480.0, 660.0)}
# Reference turns of one speaker closer than this are one turn (the references are per word).
MERGE_GAP = 0.25


def fetch(name: str) -> Path:
    url, digest = SOURCES[name]
    path = DOWNLOADS / name
    if not path.exists() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        DOWNLOADS.mkdir(parents=True, exist_ok=True)
        print(f"Downloading {name}")
        request = urllib.request.Request(url, headers={"User-Agent": "hearing-sense-test-fetch"})
        with urllib.request.urlopen(request, timeout=300) as response:
            path.write_bytes(response.read())
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise SystemExit(f"Checksum mismatch: {name}")
    return path


def main() -> int:
    audio = fetch("ES2004a.Mix-Headset.wav")
    turns = []
    for line in fetch("ES2004a.rttm").read_text().splitlines():
        fields = line.split()
        turns.append((fields[7], float(fields[3]), float(fields[3]) + float(fields[4])))
    OUTPUT.mkdir(parents=True, exist_ok=True)
    with wave.open(str(audio)) as source:
        rate = source.getframerate()
        for name, (start, end) in EXCERPTS.items():
            source.setpos(int(start * rate))
            frames = source.readframes(int((end - start) * rate))
            with wave.open(str(OUTPUT / f"{name}.wav"), "wb") as target:
                target.setnchannels(source.getnchannels())
                target.setsampwidth(source.getsampwidth())
                target.setframerate(rate)
                target.writeframes(frames)
            numbers: dict[str, int] = {}
            merged: list[dict] = []
            inside = sorted((max(a, start) - start, min(b, end) - start, label) for label, a, b in turns if a < end and b > start)
            for a, b, label in inside:
                number = numbers.setdefault(label, len(numbers) + 1)
                last = next((item for item in reversed(merged) if item["speaker"] == number), None)
                if last is not None and a - last["end"] <= MERGE_GAP:
                    last["end"] = max(last["end"], round(b, 3))
                else:
                    merged.append({"speaker": number, "start": round(a, 3), "end": round(b, 3)})
            merged.sort(key=lambda item: item["start"])
            (OUTPUT / f"{name}.turns.json").write_text(json.dumps(merged, indent=1))
            print(f"{name}: {end - start:.0f} s, {len(numbers)} speakers, {len(merged)} turns")
    return 0


if __name__ == "__main__":
    sys.exit(main())
