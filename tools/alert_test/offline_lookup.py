"""Offline outcome of the clips in a manifest, from an `hs-sound-eval clips` run.

Usage: python3 -I tools/alert_test/offline_lookup.py --clips results/<run>/clips.jsonl
       --manifest tools/alert_test/clips_window10.tsv

For every manifest clip: the kinds confirmed offline on the Mac (with label, peak and the time of
confirmation in the file) and whether the expected kind is among them. Device misses of a clip
that also misses here are the classifier's; a clip confirmed here but missed on the device is the
loudspeaker path. Standard library only.
"""
import argparse
import csv
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import esc50  # noqa: E402

EXPECTED_KIND = {"siren": "siren", "car_horn": "vehicle_horn", "clock_alarm": "alarm",
                 "glass_breaking": "glass_breaking", "door_wood_knock": "door"}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--clips", required=True)
    ap.add_argument("--manifest", required=True)
    args = ap.parse_args()
    results = {}
    for line in open(args.clips):
        if line.strip():
            r = json.loads(line)
            results[r["file"]] = r
    with open(args.manifest, newline="") as fh:
        rows = list(csv.DictReader(fh, delimiter="\t"))
    hits = total = 0
    print(f"{'clip':<20}{'file':<22}{'expected':<16}{'offline':<9}confirmed kinds")
    for row in rows:
        r = results.get(row["file"])
        if r is None:
            print(f"{row['name']:<20}{row['file']:<22}{row['class']:<16}{'missing':<9}")
            continue
        expected = EXPECTED_KIND.get(row["class"])
        events = ", ".join(f"{e['kind']}[{e['primaryLabel']}] {e['peakScore']:.2f}@{e['audioConfirmed']:.2f}s"
                           for e in r["events"]) or "no event"
        ok = expected is not None and any(e["kind"] == expected for e in r["events"])
        if expected:
            total += 1
            hits += ok
        print(f"{row['name']:<20}{row['file']:<22}{row['class']:<16}{('yes' if ok else 'no') if expected else '-':<9}{events}")
    print(f"\nAlert-worthy manifest clips confirmed offline: {hits}/{total}")


if __name__ == "__main__":
    main()
