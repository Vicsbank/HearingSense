#!/usr/bin/env python3
"""Summary fact score with a real recognizer's text instead of the script text.

Cuts each scripted test recording (data/test_signals/summary_facts_v1) into its lines by the
script's times (0.15 s around each), has Apple's on-device recognizer transcribe every clip on the
Mac (`hs-speech-eval transcribe-list`, the app's `AppleSpeechTranscriber`), and writes the scripts
with the recognized text in place of the script text, and a manifest for `hs-qwen-eval factscore`.

    cd packages/HearingSenseKit && swift build --product hs-speech-eval && cd ../..
    python3 -I tools/summary_facts/prepare_asr.py <empty working folder for the clips> [manifest name, default manifest_fused]

Limits: the lines are cut by the script's times, not by the app's own segmentation; a clip of a
recording with overlapping speech also holds its neighbours' words; the Mac reads files, not an
iPhone microphone. Synthetic voices only. Forward-only inference.

Output: results/summary_facts/asr/<recording>.script.json and .confidence.json, results/summary_facts/<manifest name>_asr.json.
"""
import json
import subprocess
import sys
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
DATA = ROOT / "data/test_signals/summary_facts_v1"
OUT = ROOT / "results/summary_facts"
TOOL = ROOT / "packages/HearingSenseKit/.build/debug/hs-speech-eval"


def main() -> int:
    if len(sys.argv) not in (2, 3):
        print(__doc__)
        return 2
    work = Path(sys.argv[1]).resolve()
    clips = work / "clips"
    clips.mkdir(parents=True, exist_ok=True)
    source = sys.argv[2] if len(sys.argv) == 3 else "manifest_fused"
    manifest = json.loads((OUT / f"{source}.json").read_text())
    rows = ["id\tspeaker\ttext"]
    for item in manifest:
        name = item["name"]
        script = json.loads((DATA / f"{name}.script.json").read_text())
        with wave.open(str(DATA / f"{name}.wav")) as audio:
            rate, frames = audio.getframerate(), audio.getnframes()
            for index, entry in enumerate(script):
                first = max(0, int((entry["start"] - 0.15) * rate))
                last = min(frames, int((entry["end"] + 0.15) * rate))
                audio.setpos(first)
                cut = clips / f"{name}_{index:03d}.wav"
                with wave.open(str(cut), "wb") as clip:
                    clip.setparams(audio.getparams())
                    clip.writeframes(audio.readframes(last - first))
                subprocess.run(["afconvert", "-f", "AIFF", "-d", "BEI16", str(cut), str(cut.with_suffix(".aiff"))], check=True)
                cut.unlink()
                rows.append(f"{name}_{index:03d}\t{entry['speaker']}\t{entry['text']}")
    (work / "lines.tsv").write_text("\n".join(rows) + "\n")
    subprocess.run([str(TOOL), "transcribe-list", "--list", str(work / "lines.tsv"), "--audio", str(clips),
                    "--out", str(work / "transcript.json")], check=True)

    heard = {line["id"]: line["hypothesis"].strip() for line in json.loads((work / "transcript.json").read_text())["lines"]}
    confidence = {line["id"]: {"mean": line.get("meanConfidence"), "minimum": line.get("minimumConfidence")}
                  for line in json.loads((work / "transcript.json").read_text())["lines"]}
    (OUT / "asr").mkdir(exist_ok=True)
    for item in manifest:
        name = item["name"]
        script = json.loads((DATA / f"{name}.script.json").read_text())
        lines = [dict(entry, text=heard[f"{name}_{index:03d}"]) for index, entry in enumerate(script)]
        (OUT / "asr" / f"{name}.script.json").write_text(json.dumps([line for line in lines if line["text"]], indent=1) + "\n")
        # The recognizer's own confidence per kept line (uncalibrated; numbers only).
        (OUT / "asr" / f"{name}.confidence.json").write_text(json.dumps(
            [confidence[f"{name}_{index:03d}"] for index, line in enumerate(lines) if line["text"]], indent=1) + "\n")
        item["script"] = f"asr/{name}.script.json"
    (OUT / f"{source}_asr.json").write_text(json.dumps(manifest, indent=1) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
