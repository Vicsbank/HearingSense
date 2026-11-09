"""Choose the clips of a real-sound alert test from a local ESC-50 copy and write the manifest.

Usage: python3 -I tools/alert_test/select_clips.py --esc50 <ESC-50 folder> [--per-kind 5]
       [--negatives 1] [--out tools/alert_test/clips_window10.tsv]

Deterministic: per class the clips are sorted by file name and taken one per fold in turn, so
the chosen clips come from different source recordings. The order of the manifest alternates
classes (no two neighbours share a class) with a fixed seed, so a lingering episode of one kind
never meets the next clip of the same kind. Standard library only; no audio is read here.
"""
import argparse
import csv
import random
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))  # `python3 -I` does not add it
import esc50  # noqa: E402


def choose(files_by_class, class_name, count):
    files = sorted(files_by_class.get(class_name, []))
    by_fold = {}
    for f in files:
        by_fold.setdefault(esc50.parse_name(f)[0], []).append(f)
    chosen, folds = [], sorted(by_fold)
    while len(chosen) < count and any(by_fold.values()):
        for fold in folds:
            if by_fold[fold] and len(chosen) < count:
                chosen.append(by_fold[fold].pop(0))
    return chosen


def interleave(items, seed=10):
    """Shuffle with a fixed seed, then fix neighbours of the same class where possible."""
    items = list(items)
    random.Random(seed).shuffle(items)
    for i in range(1, len(items)):
        if items[i][1] == items[i - 1][1]:
            for j in range(i + 1, len(items)):
                if items[j][1] != items[i - 1][1] and (j + 1 >= len(items) or items[j + 1][1] != items[i][1]):
                    items[i], items[j] = items[j], items[i]
                    break
    return items


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--esc50", required=True, help="ESC-50 folder with meta/esc50.csv and audio/")
    ap.add_argument("--per-kind", type=int, default=5, help="clips per alert-worthy class")
    ap.add_argument("--negatives", type=int, default=1, help="clips per negative class")
    ap.add_argument("--out", default=str(Path(__file__).with_name("clips_window10.tsv")))
    args = ap.parse_args()

    root = Path(args.esc50)
    meta = root / "meta" / "esc50.csv"
    files_by_class = {}
    if meta.exists():
        with open(meta, newline="") as fh:
            for row in csv.DictReader(fh):
                files_by_class.setdefault(row["category"], []).append(row["filename"])
    else:
        for wav in (root / "audio").glob("*.wav"):
            name = esc50.class_of(wav.name)
            if name:
                files_by_class.setdefault(name, []).append(wav.name)
    if not files_by_class:
        raise SystemExit(f"no ESC-50 clips under {root}")

    rows = []
    for class_name in esc50.ALERT_CLASSES:
        rows += [(f, class_name, "alert") for f in choose(files_by_class, class_name, args.per_kind)]
    for class_name in esc50.NEGATIVE_CLASSES:
        rows += [(f, class_name, "icon") for f in choose(files_by_class, class_name, args.negatives)]
    rows = interleave(rows)

    counts = {}
    with open(args.out, "w", newline="") as fh:
        writer = csv.writer(fh, delimiter="\t", lineterminator="\n")
        writer.writerow(["name", "file", "class", "expected"])
        for file_name, class_name, expected in rows:
            counts[class_name] = counts.get(class_name, 0) + 1
            name = class_name if counts[class_name] == 1 else f"{class_name}{counts[class_name]}"
            writer.writerow([name, file_name, class_name, expected])
    alerts = sum(1 for r in rows if r[2] == "alert")
    print(f"{len(rows)} clips ({alerts} alert-worthy, {len(rows) - alerts} negative) → {args.out}")


if __name__ == "__main__":
    main()
