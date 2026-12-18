#!/usr/bin/env python3
"""Fetches the AMI recordings the diarization evaluation is cut from (209 MB, into data/downloads/ami).

AMI Meeting Corpus (CC BY 4.0, https://groups.inf.ed.ac.uk/ami/corpus/): the first table-array
channel and the headset mix of ES2004a, IS1009a and TS3003a, and the reference turns of
https://github.com/pyannote/AMI-diarization-setup (only_words). Every file is checked against the
SHA-256 below; a file that is already there and correct is kept.

    python3 tools/diarization_test/fetch_ami.py [--from <base URL or folder>]

The files are taken from this repository's release `test-data-ami-v1` (unchanged copies, put there
because the corpus mirror is not always reachable; it answered 503 on 2026-12-17), and from the
corpus mirror and the pyannote repository when the release cannot be reached. `--from` takes
another folder or base URL that holds the same nine files side by side.
Then: prepare_ami_excerpts.py, prepare_ami_farfield.py and make_enrollment.py cut the test signals.
"""
from __future__ import annotations

import hashlib
import shutil
import sys
import urllib.request
from pathlib import Path

DESTINATION = Path(__file__).resolve().parents[2] / "data/downloads/ami"
RELEASE = "https://github.com/Vicsbank/HearingSense/releases/download/test-data-ami-v1/{name}"
MIRROR = "https://groups.inf.ed.ac.uk/ami/AMICorpusMirror/amicorpus/{meeting}/audio/{name}"
TURNS = "https://raw.githubusercontent.com/pyannote/AMI-diarization-setup/main/only_words/rttms/test/{name}"

# name -> (bytes, sha256)
FILES: dict[str, tuple[int, str]] = {
    "ES2004a.Array1-01.wav": (33579394, "6936edac5d0904fc5c4ab175546c5cc5366601fdc1b1e5183a6ea2c10f05d150"),
    "ES2004a.Mix-Headset.wav": (33579394, "3e2560b19bee6952c7c7ce041b0f1ea8a7ea9468044c4eea79d2a2c67e24ab0f"),
    "ES2004a.rttm": (14796, "9869c6146c2fd9595403edb36c2caeda65c12ffa2c0af4ce48d6814b673fd5a9"),
    "IS1009a.Array1-01.wav": (26849383, "23fd54fd6dbe23870f10317b256f7c648fe0fd587e56d2f940840309f1578b60"),
    "IS1009a.Mix-Headset.wav": (26844093, "6eb5a0ede0d9e72794f976ce7bea5b78133eae969f99b4c5418b43c2468d25b1"),
    "IS1009a.rttm": (11080, "ba38d35ca567f3f1e061d90fdc33579ce60d2060fc8664eaeb77d2e0fcd88b01"),
    "TS3003a.Array1-01.wav": (48183678, "46f81fb403e40a98c1b694c842404c0db24f3a6c67397b247faf0d3f42cf9163"),
    "TS3003a.Mix-Headset.wav": (48180608, "b6ce59ff735c234afdd94b13744aa26f6785af746170543fd03b33160e920a6d"),
    "TS3003a.rttm": (14427, "57137f098ee3be9b8d77c9faa4b16e9155e821bdbf21b974dd8771d7e646d185"),
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def is_right(path: Path, size: int, digest: str) -> bool:
    return path.is_file() and path.stat().st_size == size and sha256(path) == digest


def sources(name: str, other: str | None) -> list[str]:
    if other:
        return [other.rstrip("/") + "/" + name]
    origin = TURNS.format(name=name) if name.endswith(".rttm") else MIRROR.format(meeting=name.split(".")[0], name=name)
    return [RELEASE.format(name=name), origin]


def fetch(place: str, part: Path) -> None:
    if "://" in place:
        request = urllib.request.Request(place, headers={"User-Agent": "hearing-sense-data-fetch"})
        with urllib.request.urlopen(request, timeout=300) as response, part.open("wb") as output:
            shutil.copyfileobj(response, output)
    else:
        shutil.copyfile(place, part)


def main() -> int:
    other = sys.argv[sys.argv.index("--from") + 1] if "--from" in sys.argv else None
    DESTINATION.mkdir(parents=True, exist_ok=True)
    failed = []
    for name, (size, digest) in FILES.items():
        target = DESTINATION / name
        if is_right(target, size, digest):
            print(f"  have {name}")
            continue
        part = target.with_suffix(target.suffix + ".part")
        problem = ""
        for place in sources(name, other):
            try:
                fetch(place, part)
            except OSError as error:
                problem = str(error)
                continue
            if is_right(part, size, digest):
                part.replace(target)
                print(f"  ok {name} ({size} bytes)")
                break
            problem = "checksum mismatch"
        else:
            print(f"  FAILED {name}: {problem}", file=sys.stderr)
            part.unlink(missing_ok=True)
            failed.append(name)
    if failed:
        print(f"{len(failed)} file(s) missing.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
