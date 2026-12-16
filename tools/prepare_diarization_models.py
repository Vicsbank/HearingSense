#!/usr/bin/env python3
"""Fetches the speaker-diarization Core ML models the app bundles (about 21.5 MB).

The models are not in Git (like the other model files of this repository). This script downloads
the offline pipeline of FluidInference/speaker-diarization-coreml (pyannote
speaker-diarization-community-1 converted to Core ML: powerset segmentation, WeSpeaker embedding
with a separate FBank frontend, PLDA for VBx clustering; CC-BY-4.0, see NOTICE.md in the output)
at one pinned revision, checks every file's SHA-256 against the list below and writes them to

    apps/ios/HearingSense/Resources/SpeakerDiarizationModels.bundle/

which Xcode copies into the app as it is. The app loads the models from its bundle and never
downloads them. Run once per checkout or worktree (or copy the folder from another checkout):

    python3 tools/prepare_diarization_models.py

Nothing is trained or converted here.
"""
from __future__ import annotations

import hashlib
import shutil
import sys
import tempfile
import urllib.request
from pathlib import Path

REPOSITORY = "FluidInference/speaker-diarization-coreml"
REVISION = "df2625ac79a7ac6b65ad868fee6d80f320da4232"
DESTINATION = Path(__file__).resolve().parent.parent / "apps/ios/HearingSense/Resources/SpeakerDiarizationModels.bundle"

# path -> (bytes, sha256)
FILES: dict[str, tuple[int, str]] = {
    "Embedding.mlmodelc/analytics/coremldata.bin": (243, "8d6706436639b53830b4dbe8aaf9c9a843f7f582d63e16f3cb8bb7c6ccd58682"),
    "Embedding.mlmodelc/coremldata.bin": (704, "4a705bac27d151d9642f37609296042a15602a42253039e0921dc9e75da7e004"),
    "Embedding.mlmodelc/metadata.json": (2818, "1854371eb6b438fb8aeac96afb45c999af7902581c06afdfcd7ff3cb1ce66be5"),
    "Embedding.mlmodelc/model.mil": (78432, "22fa958aef72a561c21f874a07cbdcd30fdf40ee961c0bc2fb67c119273b46d3"),
    "Embedding.mlmodelc/weights/weight.bin": (13412288, "99356b2985b8d43880a657024d941d450b38820451ccff903f76ed4e52d1868b"),
    "FBank.mlmodelc/analytics/coremldata.bin": (243, "0e8bd3a8b82ac123580989f490e4d9245127c535857630b543311268accc3f0a"),
    "FBank.mlmodelc/coremldata.bin": (853, "57ac436bb0671cbb5527a339134d695f752eb77f7a18966b93c6835335595759"),
    "FBank.mlmodelc/metadata.json": (3409, "2623785f5d186893b82d01e84aa33a7704ef763c3309e02055f22dc9d871ce9a"),
    "FBank.mlmodelc/model.mil": (15667, "27aaeb21569e81bdbe2eef87789f50a37cfea800039bd134448a9417de2f30ed"),
    "FBank.mlmodelc/weights/weight.bin": (1776896, "9e83fdd3ea78064b078069e4d9141603c61c47a27fd19e7e3142ff7476f8db36"),
    "LICENSE": (19759, "736763bf08829e36266b8a3bebcc041ac68575424e976490671a7e6b43a525cf"),
    "NOTICE.md": (1925, "0964a66893fa5c3a574758257d30d2944669f44eeed5784b30ec3bab902012b3"),
    "PldaRho.mlmodelc/analytics/coremldata.bin": (243, "8940ea6044dbcbefa22da8cc41e0b485e1fb5ed89aecaf37c6e0c483a97ddcd7"),
    "PldaRho.mlmodelc/coremldata.bin": (763, "4d9741477f721c79b09fcdfe455110c4b7d4272e2de3496bf1729d966d3ee418"),
    "PldaRho.mlmodelc/metadata.json": (2749, "b314cf25a93e46b4076883a6f5a2f8848b73c3851bd9d36074d067f35a1c7945"),
    "PldaRho.mlmodelc/model.mil": (7613, "83aee2e5310d19b5f202aea97d07a0e12102556d1b32ef3ed08b36f7f9725041"),
    "PldaRho.mlmodelc/weights/weight.bin": (200192, "80f7d229202636d372428c90596f11a91545f07da77259f07153aaf225914a36"),
    "Segmentation.mlmodelc/analytics/coremldata.bin": (243, "64265f8e7ad41a5f68d630c15288c2499cca5892ad49e20096819cdeac004cdb"),
    "Segmentation.mlmodelc/coremldata.bin": (812, "ea51481b8bd3e496ad3cf16f066ddaa37f20e8772eaac76b3393c28de20e06bc"),
    "Segmentation.mlmodelc/metadata.json": (3410, "88dbf0b07208fe142e1729c2b4c974ad3599fcb2ae5d5f18fce782b225384124"),
    "Segmentation.mlmodelc/model.mil": (43063, "d37e4ce30b406a6b34f765f769b9baed3178cc0c2b2e299c641daa43a052dd3f"),
    "Segmentation.mlmodelc/weights/weight.bin": (5959360, "c3189a64946c75bc24fcb98afe89ad78c52bdbadfdf65e857fb1b81e2cc9fbb2"),
    "plda-parameters.json": (89416, "38ee28d4269c076cef254ee760bbd811f0738a92e0f01f9699ad372828c5de8f"),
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


def main() -> int:
    if is_complete(DESTINATION):
        print(f"Already complete: {DESTINATION}")
        return 0
    total = sum(size for size, _ in FILES.values())
    print(f"Downloading {len(FILES)} files, {total / 1e6:.1f} MB, from {REPOSITORY} at {REVISION[:12]}")
    with tempfile.TemporaryDirectory() as scratch:
        staging = Path(scratch) / "models"
        for name, (size, digest) in FILES.items():
            target = staging / name
            target.parent.mkdir(parents=True, exist_ok=True)
            url = f"https://huggingface.co/{REPOSITORY}/resolve/{REVISION}/{name}"
            request = urllib.request.Request(url, headers={"User-Agent": "hearing-sense-model-fetch"})
            with urllib.request.urlopen(request, timeout=120) as response, target.open("wb") as output:
                shutil.copyfileobj(response, output)
            if target.stat().st_size != size or sha256(target) != digest:
                print(f"Checksum mismatch: {name}", file=sys.stderr)
                return 1
            print(f"  ok {name} ({size} bytes)")
        if DESTINATION.exists():
            shutil.rmtree(DESTINATION)
        DESTINATION.parent.mkdir(parents=True, exist_ok=True)
        shutil.copytree(staging, DESTINATION)
    print(f"Installed: {DESTINATION}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
