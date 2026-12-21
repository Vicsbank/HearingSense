#!/usr/bin/env python3
"""Summary fact score, step 1: diarizes the scripted test recordings and writes the manifests.

For each recording in data/test_signals/summary_facts_v1 (make_synthetic_dialog.py --dialog ...),
with the pyannote pipeline and with the fused engine (Sortformer + pyannote, what the app runs when
the Sortformer model is in the models bundle): once plain, and once per speaker with that speaker's
enrollment recording in front (the listener's own voice, `EnrolledVoice`) and once per speaker
with that recording as a voice print compared with each voice and each line (`VoicePrint`).
Forward-only inference on the Mac.

    python3 -I tools/summary_facts/prepare.py            # needs: swift build -c release in packages/SpeakerDiarizationRuntime

Output (results/summary_facts/): diarization/<recording>_<engine>[_me<speaker>].json and
manifest_<engine>.json, manifest_<engine>_me.json, manifest_<engine>_vp.json, manifest_text.json for `hs-qwen-eval factscore`.
"""
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
DATA = ROOT / "data/test_signals/summary_facts_v1"
OUT = ROOT / "results/summary_facts"
TOOL = ROOT / "packages/SpeakerDiarizationRuntime/.build/release/hs-diarize"
SORTFORMER = ROOT / "apps/ios/HearingSense/Resources/SpeakerDiarizationModels.bundle/SortformerNvidiaHigh_v2.1.mlmodelc"
DIALOGS = {"science_fair": "dev", "clinic": "dev", "camping": "heldout", "bake_sale": "heldout"}


def diarize(recording: str, engine: str, me: int | None, voiceprint: bool = False) -> str:
    name = f"{recording}_{engine}" + (f"_{'vp' if voiceprint else 'me'}{me}" if me else "")
    target = OUT / "diarization" / f"{name}.json"
    if not target.exists():
        command = [str(TOOL), str(DATA / f"{recording}.wav"), "--reference", str(DATA / f"{recording}.turns.json"),
                   "--script", str(DATA / f"{recording}.script.json"), "--engine", engine, "--sortformer", str(SORTFORMER), "--json"]
        if me and voiceprint:
            command += ["--voiceprint", str(DATA / f"{recording.rsplit('_', 1)[0]}_enroll_{me}.wav")]
        elif me:
            command += ["--enroll", str(DATA / f"{recording.rsplit('_', 1)[0]}_enroll_{me}.wav"), "--me", str(me)]
        done = subprocess.run(command, capture_output=True, text=True)
        if done.returncode != 0:
            print(f"{name}: failed\n{done.stderr[-400:]}", file=sys.stderr)
            return ""
        target.write_text(done.stdout)
    report = json.loads(target.read_text())
    print(f"{name}: {report['speakers']} voices, DER {100 * report['der']:.1f} %, listener voice {report.get('listener', 0)}; {report['by_word']}")
    return f"diarization/{name}.json"


def blind() -> int:
    """`--blind`: the dialogues written without sight of the summarizer (fused engine, plain)."""
    (OUT / "diarization").mkdir(parents=True, exist_ok=True)
    items = []
    # `--blind` alone: the fifth round's two; `--blind <manifest suffix> <dialog> ...`: others.
    extra = sys.argv[sys.argv.index("--blind") + 1:]
    suffix, dialogs = (extra[0], extra[1:]) if len(extra) > 1 else ("blind", ["moving_day", "school_trip"])
    for dialog in dialogs:
        for mix in ("turns", "crosstalk"):
            recording = f"{dialog}_{mix}"
            path = diarize(recording, "fused", None)
            if path:
                items.append({"name": recording, "split": suffix, "script": "../../" + str((DATA / f"{recording}.script.json").relative_to(ROOT)),
                              "facts": f"../../tools/summary_facts/{dialog}.facts.json", "diarization": path})
    (OUT / f"manifest_fused_{suffix}.json").write_text(json.dumps(items, indent=1) + "\n")
    return 0


def main() -> int:
    if "--blind" in sys.argv:
        return blind()
    (OUT / "diarization").mkdir(parents=True, exist_ok=True)
    relative = lambda path: "../../" + str(path.relative_to(ROOT))
    text = []
    for engine in ("fused", "pyannote"):
        plain, enrolled, printed = [], [], []
        for dialog, split in DIALOGS.items():
            for mix in ("turns", "crosstalk"):
                recording = f"{dialog}_{mix}"
                item = {"name": recording, "split": split, "script": relative(DATA / f"{recording}.script.json"),
                        "facts": relative(ROOT / f"tools/summary_facts/{dialog}.facts.json")}
                if engine == "fused":
                    text.append(dict(item))
                path = diarize(recording, engine, None)
                if path:
                    plain.append(dict(item, diarization=path))
                for me in (1, 2, 3):
                    path = diarize(recording, engine, me)
                    if path:
                        enrolled.append(dict(item, name=f"{recording} me={me}", diarization=path, me=me))
                    path = diarize(recording, engine, me, voiceprint=True)
                    if path:
                        printed.append(dict(item, name=f"{recording} me={me}", diarization=path, me=me))
        (OUT / f"manifest_{engine}.json").write_text(json.dumps(plain, indent=1))
        (OUT / f"manifest_{engine}_me.json").write_text(json.dumps(enrolled, indent=1))
        (OUT / f"manifest_{engine}_vp.json").write_text(json.dumps(printed, indent=1))
    (OUT / "manifest_text.json").write_text(json.dumps(text, indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main())
