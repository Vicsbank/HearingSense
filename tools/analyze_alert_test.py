"""Match played clips (Mac playback log) with the iPhone diagnostics event log and score the
real-sound alert test.

Usage: python3 -I tools/analyze_alert_test.py <playback.log> <diagnostics.txt> [window_s]
                 [--utc-offset 7] [--manifest clips.tsv] [--tsv out.tsv] [--snapshots DIR]

The app keeps only the latest 300 event-log lines (`DiagnosticEventLog`), so a run longer than a
few minutes loses its first events from the final export. `--snapshots DIR` merges every
`*.txt` export in DIR (copies taken during the run, e.g. by tools/alert_test/snapshot_diagnostics.sh)
with the final file: identical lines are counted once, and the merged log is sorted by time.

Per clip: every confirmed event, expansion request ("prominent presentation requested"),
silent update and attention episode inside the window after the clip's sound onset, with the
latency from the onset. Then, when the clip names are ESC-50 files (`<fold>-<src>-<take>-<class>.wav`,
see tools/alert_test/esc50.py), a per-class table: recognized as the expected kind, alert
requested, latency median; false alerts (requests outside every clip window); and clips whose
expected kind was confirmed without a request (lost behind another episode or held back).
The playback log is Mac local time, the export UTC: clip times are shifted by `--utc-offset`
hours (default 7, MST). The Mac-iPhone clock offset is not measured. Metadata only: the
diagnostics export carries no audio, transcript or summary text.
"""
import argparse
import datetime
import re
import statistics
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "alert_test"))
import esc50  # noqa: E402


def t(s):
    h, m, rest = s.split(":")
    return int(h) * 3600 + int(m) * 60 + float(rest)


def parse_args():
    ap = argparse.ArgumentParser()
    ap.add_argument("playback")
    ap.add_argument("diagnostics")
    ap.add_argument("window", nargs="?", type=float, default=12.0, help="seconds after the onset that count")
    ap.add_argument("--utc-offset", type=float, default=7.0, help="hours to add to Mac local time to reach UTC")
    ap.add_argument("--manifest", help="clip manifest (name, file, class, expected) when the names are not ESC-50")
    ap.add_argument("--tsv", help="write the per-clip table here")
    ap.add_argument("--snapshots", help="folder of earlier exports of the same run, merged into the event log")
    return ap.parse_args()


def read_clips(path, utc_offset):
    clips = []
    for line in open(path):
        m = re.match(r"(\S+) play (\S+) (\S+) onset\+([\d.]+)", line)
        if m:
            clips.append((m.group(2), m.group(3), (t(m.group(1)) + float(m.group(4)) + utc_offset * 3600) % 86400))
    return clips


def read_events(path, snapshots=None):
    def lines_of(file):
        in_log = False
        for line in open(file, errors="replace"):
            if line.startswith("== Event log"):
                in_log = True
                continue
            if line.startswith("== ") and in_log:
                break
            if in_log and re.match(r"\d\d:\d\d:\d\d\.\d+ \[\w+\] ", line):
                yield line.rstrip()

    def launched(file):
        for line in open(file, errors="replace"):
            if line.startswith("Launched "):
                return line.split(",")[0]
        return None

    seen = set()
    run = launched(path)
    files = [path]
    for file in (sorted(Path(snapshots).glob("*.txt")) if snapshots else []):
        if launched(file) == run:
            files.append(file)
        else:
            print(f"Snapshot {file.name} is from another launch ({launched(file)}); ignored")
    for file in files:
        for line in lines_of(file):
            seen.add(line)
    events = []
    for line in seen:
        m = re.match(r"(\d\d:\d\d:\d\d\.\d+) \[(\w+)\] (.*)", line)
        events.append((t(m.group(1)), m.group(3)))
    events.sort(key=lambda e: e[0])
    if snapshots:
        print(f"Event log: {len(events)} lines merged from the final export and {len(files) - 1} snapshot(s)")
    return events


CONFIRMED = re.compile(r"Event confirmed: (.+?) \[(\w+)\] peak ([\d.]+)")
REQUESTED = re.compile(r"prominent presentation requested for “(.+?)” \[(\w+)\]")
SILENT = re.compile(r"silent update for “(.+?)” \[(\w+)\] \((\w+)\)")


def interesting(text):
    return (text.startswith("Event confirmed") or "prominent presentation requested" in text
            or "silent update for" in text or "Attention SHOW" in text or "alert" in text.lower())


def main():
    args = parse_args()
    clips = read_clips(args.playback, args.utc_offset)
    events = read_events(args.diagnostics, args.snapshots)
    manifest = {}
    if args.manifest:
        import csv
        with open(args.manifest, newline="") as fh:
            for row in csv.DictReader(fh, delimiter="\t"):
                manifest[row["file"]] = (row["class"], row["expected"])

    rows = []
    for name, file, onset in clips:
        print(f"== {name} ({file})")
        class_name, expected = manifest.get(file, (esc50.class_of(file), esc50.expected(file)))
        wanted_title = esc50.ALERT_CLASSES.get(class_name, (esc50.ICON_TITLES.get(class_name), None))[0]
        recognized, alert_latency, silent_reason, confirmed_latency = None, None, None, None
        for ts, text in events:
            if not (onset - 0.5 <= ts <= onset + args.window) or not interesting(text):
                continue
            short = re.sub(r", \d+ windows, latency [\d.]+ s audio", "", text)
            print(f"   +{ts - onset:5.2f} s  {short[:150]}")
            if m := CONFIRMED.search(text):
                title, label, peak = m.group(1), m.group(2), float(m.group(3))
                if recognized is None or (title == wanted_title and recognized[0] != wanted_title):
                    recognized = (title, label, peak)
                if title == wanted_title and confirmed_latency is None:
                    confirmed_latency = ts - onset
            elif (m := REQUESTED.search(text)) and alert_latency is None:
                # An alert-worthy clip is scored on its own kind's request; on a negative clip any
                # request inside the window counts (a false alert).
                if expected != "alert" or m.group(1) == wanted_title:
                    alert_latency = ts - onset
            elif (m := SILENT.search(text)) and (expected != "alert" or m.group(1) == wanted_title):
                silent_reason = m.group(3)
        rows.append({
            "clip": name, "file": file, "class": class_name or "-", "expected": expected or "-",
            "recognized": f"{recognized[0]} [{recognized[1]}] {recognized[2]:.2f}" if recognized else "not recognized",
            "right_kind": "yes" if recognized and recognized[0] == wanted_title else "no",
            "alert": ("yes" if alert_latency is not None else "silent:" + silent_reason if silent_reason
                      else "no request" if confirmed_latency is not None and expected == "alert" else "no"),
            "alert_latency_s": f"{alert_latency:.2f}" if alert_latency is not None else "-",
            "confirm_latency_s": f"{confirmed_latency:.2f}" if confirmed_latency is not None else "-",
        })

    # Requests outside every clip window: possible false alerts.
    print("== expansion requests outside clip windows")
    false_alerts = 0
    for ts, text in events:
        if ("prominent presentation requested" in text or "Attention SHOW" in text) and not any(
                o - 0.5 <= ts <= o + args.window for _, _, o in clips):
            if "prominent presentation requested" in text:
                false_alerts += 1
            print(f"   {datetime.timedelta(seconds=ts)}  {text[:150]}")
    if false_alerts == 0:
        print("   none")

    # Per-class table.
    print("\n== per clip")
    header = ["clip", "class", "expected", "recognized", "right_kind", "alert", "alert_latency_s", "confirm_latency_s"]
    widths = {h: max(len(h), *(len(str(r[h])) for r in rows)) for h in header}
    print("  ".join(h.ljust(widths[h]) for h in header))
    for r in rows:
        print("  ".join(str(r[h]).ljust(widths[h]) for h in header))

    print("\n== per class")
    by_class = {}
    for r in rows:
        by_class.setdefault((r["expected"], r["class"]), []).append(r)
    print(f"{'class':<18}{'expected':<10}{'clips':>6}{'right kind':>12}{'alerts':>8}{'no request':>12}  alert latency s (median; min–max)")
    total_alert_clips = total_alerts = total_right = 0
    for (expected, class_name), group in sorted(by_class.items(), key=lambda kv: (kv[0][0] != "alert", kv[0][1])):
        right = sum(1 for r in group if r["right_kind"] == "yes")
        alerts = sum(1 for r in group if r["alert"] == "yes")
        lost = sum(1 for r in group if r["alert"].startswith("no request") or r["alert"].startswith("silent"))
        lat = [float(r["alert_latency_s"]) for r in group if r["alert_latency_s"] != "-"]
        lat_text = f"{statistics.median(lat):.2f}; {min(lat):.2f}–{max(lat):.2f}" if lat else "-"
        print(f"{class_name:<18}{expected:<10}{len(group):>6}{right:>12}{alerts:>8}{lost:>12}  {lat_text}")
        if expected == "alert":
            total_alert_clips += len(group)
            total_alerts += alerts
            total_right += right
    negatives = [r for r in rows if r["expected"] == "icon"]
    negative_alerts = sum(1 for r in negatives if r["alert"] == "yes")
    all_lat = [float(r["alert_latency_s"]) for r in rows if r["alert_latency_s"] != "-" and r["expected"] == "alert"]
    print(f"\nAlert-worthy clips: {total_alert_clips}; alerts {total_alerts}; right kind recognized {total_right}; "
          f"alert latency median {statistics.median(all_lat):.2f} s (n={len(all_lat)})" if all_lat else
          f"\nAlert-worthy clips: {total_alert_clips}; alerts {total_alerts}; right kind recognized {total_right}")
    print(f"Negative clips: {len(negatives)}; alerts on them {negative_alerts}; requests outside clip windows {false_alerts}")

    if args.tsv:
        with open(args.tsv, "w") as fh:
            fh.write("\t".join(["clip", "file"] + header[1:]) + "\n")
            for r in rows:
                fh.write("\t".join(str(r[h]) for h in ["clip", "file"] + header[1:]) + "\n")
        print(f"Wrote {args.tsv}")


if __name__ == "__main__":
    main()
