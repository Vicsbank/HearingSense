#!/usr/bin/env python3
"""Fetches the Sortformer speaker-diarization Core ML model the app bundles (about 104 MB).

The model is not in Git. This script downloads `SortformerNvidiaHigh_v2.1.mlmodelc` (palettized)
from FluidInference/diar-streaming-sortformer-coreml (a Core ML conversion of NVIDIA's
diar_streaming_sortformer_4spk-v2.1; NVIDIA Open Model License) at one pinned revision, checks
every file's SHA-256 against the list below and writes it, with the two licence files from
`tools/licenses`, into

    apps/ios/HearingSense/Resources/SpeakerDiarizationModels.bundle/

Run it after `tools/prepare_diarization_models.py` (that script replaces the whole folder when
its own files are incomplete):

    python3 tools/prepare_diarization_models.py
    python3 tools/prepare_sortformer_model.py

Without this model the app falls back to the pyannote pipeline alone. Nothing is trained or
converted here.
"""
from __future__ import annotations

import hashlib
import shutil
import sys
import tempfile
import urllib.request
from pathlib import Path

REPOSITORY = "FluidInference/diar-streaming-sortformer-coreml"
REVISION = "ae9a27ab45dc0aa3abede7d2d6bad2b7a69aa6d1"
FOLDER = "v3/palettized"
MODEL = "SortformerNvidiaHigh_v2.1.mlmodelc"
ROOT = Path(__file__).resolve().parent.parent
DESTINATION = ROOT / "apps/ios/HearingSense/Resources/SpeakerDiarizationModels.bundle"
LICENCES = ["Sortformer-NOTICE.txt", "NVIDIA-Open-Model-License.txt"]

# path inside the model folder -> (bytes, sha256)
FILES: dict[str, tuple[int, str]] = {
    "analytics/coremldata.bin": (202, "a38c7a98a0a0e848646705230ba4bd814eeadbd758f308067d5c91fab4262d89"),
    "coremldata.bin": (1099, "ea45dd28184fb8cd3753cc8cdb4a3d1d904184b19b398fe56bfac5b029f4bb21"),
    "model0/analytics/coremldata.bin": (108, "5a8281049b2a65a3be541cfd9f949e84b8fe1c5251ce90e46da1626fed54e58a"),
    "model0/coremldata.bin": (634, "084ef78025bb430de8c0bfeb17bed408b7a8a50c223ff7a1bbadc7532618f5bd"),
    "model0/model.mil": (63578, "ec218ddb7cf8b3d7d52b0876f701d93fdb2ec99c6d4741c13b562f3f8229a084"),
    "model0/weights/0-weight.bin": (8948544, "88a98803e35186b1dfb41d7f748f7cee5093bb6efeb117f56953c17549792fa4"),
    "model1/analytics/coremldata.bin": (108, "5a8281049b2a65a3be541cfd9f949e84b8fe1c5251ce90e46da1626fed54e58a"),
    "model1/coremldata.bin": (595, "ee4f9113fe06577518e5a896c8ec309c7bc7ecf4b2c1c2024f2d82e503adcfae"),
    "model1/model.mil": (3097255, "d7a848361b92f83ea138383dd69e58c4ff87c5f85dc974ebda23dc6e292a68d1"),
    "model1/weights/1-weight.bin": (91681216, "304e22e94254b7c4c5618ab49eb0246dabe83553e4e338d1a2bf5a0027fd0b7d"),
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def is_complete(directory: Path) -> bool:
    return all(
        (directory / name).is_file() and (directory / name).stat().st_size == size and sha256(directory / name) == digest
        for name, (size, digest) in FILES.items()
    )


def copy_licences() -> None:
    for name in LICENCES:
        shutil.copyfile(ROOT / "tools/licenses" / name, DESTINATION / name)


def main() -> int:
    if not DESTINATION.is_dir():
        print("Run tools/prepare_diarization_models.py first.", file=sys.stderr)
        return 1
    target_folder = DESTINATION / MODEL
    if is_complete(target_folder):
        copy_licences()
        print(f"Already complete: {target_folder.relative_to(ROOT)}")
        return 0
    total = sum(size for size, _ in FILES.values())
    print(f"Downloading {len(FILES)} files, {total / 1e6:.1f} MB, from {REPOSITORY} at {REVISION[:12]}")
    with tempfile.TemporaryDirectory() as scratch:
        staging = Path(scratch) / MODEL
        for name, (size, digest) in FILES.items():
            target = staging / name
            target.parent.mkdir(parents=True, exist_ok=True)
            url = f"https://huggingface.co/{REPOSITORY}/resolve/{REVISION}/{FOLDER}/{MODEL}/{name}"
            request = urllib.request.Request(url, headers={"User-Agent": "hearing-sense-model-fetch"})
            with urllib.request.urlopen(request, timeout=300) as response, target.open("wb") as output:
                shutil.copyfileobj(response, output)
            if target.stat().st_size != size or sha256(target) != digest:
                print(f"Checksum mismatch: {name}", file=sys.stderr)
                return 1
            print(f"  ok {name} ({size} bytes)")
        if target_folder.exists():
            shutil.rmtree(target_folder)
        shutil.copytree(staging, target_folder)
    copy_licences()
    print(f"Installed: {target_folder.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
