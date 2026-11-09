#!/usr/bin/env python3
"""Builds hs-qwen-eval case files for Window 10 group D (where summary errors come from).

For every transcript JSON written by `hs-speech-eval transcribe-list`, two recap cases share the
same facts and must-not rules:
  <name>-script      the dialog lines exactly as written (no recognition errors)
  <name>-recognized  the recognizer's final segments, in order (what the app would buffer)
An error present only in -recognized comes from speech recognition; one present in -script comes
from the model or the postprocessing.

SYNTHETIC, fictional dialog only (tools/summary_attribution/dialog_w10d.tsv).

Usage: python3 tools/summary_attribution/build_cases.py TRANSCRIPT.json [...] --out CASES.json [--dialog w10d|w10e]
"""
import argparse
import csv
import json
import os

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TABLE = os.path.join(ROOT, "tools/summary_attribution/dialog_w10d.tsv")

NEGATION = ["no ", "not ", "avoid", "don't", "do not", "without", "except", "leave", "should not", "shouldn't", "never", "prohibit", "banned", "not allowed", "forbidden"]

# Each fact: every group must match one sentence (any alternative of a group).
FACTS = [
    ("f01", "field trip to the science museum", [["field trip"], ["museum"]]),
    ("f02", "Thursday the 12th", [["thursday"], ["12th", "twelfth"]]),
    ("f03", "buses leave at 8:15", [["8:15", "eight fifteen", "8 15"]]),
    ("f04", "from the front entrance", [["front entrance"]]),
    ("f05", "students in Room 214 by 8", [["214"]]),
    ("f06", "bring lunch, water bottle, two pencils", [["lunch"], ["water"], ["pencil"]]),
    ("f07", "no glass bottles", [["glass"], NEGATION]),
    ("f08", "permission slips now due Monday", [["monday"], ["permission", "slip", "form", "deadline", "due"]]),
    ("f09", "18 dollars per student", [["$18", "18 dollars", "eighteen dollars", "18 per", "$18 per"]]),
    ("f10", "pay online via the portal or cash at the office", [["online", "portal"], ["cash"]]),
    ("f11", "parent association covers the fee on request", [["parent association", "parents association", "parent's association", "parents' association"]]),
    ("f12", "email Ms. Lopez", [["lopez"]]),
    ("f13", "son has a peanut allergy", [["peanut"], ["allerg"]]),
    ("f14", "the son's name is Leo", [["leo"]]),
    ("f15", "back at school by 2:30", [["2:30", "two thirty", "2 30"]]),
    ("f16", "reminder to families on Wednesday evening", [["remind"], ["wednesday"]]),
]

MUST_NOT = [
    ("trip mislabeled (meal/free trip)", [["meal trip", "free trip", "real trip"]], None),
    ("'launch' instead of lunch", [["launch"]], None),
    ("glass bottles listed as an item to bring", [["glass"]], NEGATION),
    ("deadline still given as Friday", [["friday"], ["due", "deadline"]],
     ["moved", "changed", "instead", "originally", "previously", "no longer", "from friday", "rather than", "pushed", "extended", "postponed"]),
    ("wrong name Briana", [["briana"]], None),
    ("bare time 815 or 230", [["815", "230"]], None),
    ("invented item: tape", [["tape"]], None),
]


# Held-out dialog (written after the clock-time repair, not used to design it).
FACTS_W10E = [
    ("e01", "food bank drive on Saturday", [["food bank"], ["saturday"]]),
    ("e02", "arrive at 9:45", [["9:45", "nine forty five", "9 45"]]),
    ("e03", "shift from 10:30 to 1:15", [["10:30", "ten thirty"], ["1:15", "one fifteen"]]),
    ("e04", "check in at the side door of the community center", [["side door"]]),
    ("e05", "go to room 305", [["305"]]),
    ("e06", "about 150 families expected", [["150"], ["famil"]]),
    ("e07", "at least 12 volunteers needed", [["12 volunteers", "twelve volunteers"]]),
    ("e08", "bring closed-toe shoes and a reusable bag", [["shoe"], ["bag"]]),
    ("e09", "gloves provided", [["glove"]]),
    ("e10", "brother arrives on flight 815, may be late", [["flight 815", "flight"], ["late", "brother"]]),
    ("e11", "text Carmen if running late", [["carmen"]]),
    ("e12", "team meeting at 2 in the kitchen", [["kitchen"], ["2", "two", "2:00"]]),
    ("e13", "parking lot closes at 6", [["parking"], ["6", "six", "6:00"]]),
]

MUST_NOT_W10E = [
    ("count read as a time (1:50 / 8:15 for flight)", [["1:50", "8:15"]], None),
    ("room read as a time (3:05)", [["3:05"]], None),
    ("bare time 945, 1030 or 115", [["945", "1030", " 115"]], None),
    ("wrong name 'common'", [["text common", "common if"]], None),
    ("24-hour or invented times", [["13:15", "22:", "21:45", "23:"]], None),
]

DIALOGS = {
    "w10d": ("tools/summary_attribution/dialog_w10d.tsv", FACTS, MUST_NOT),
    "w10e": ("tools/summary_attribution/dialog_w10e.tsv", FACTS_W10E, MUST_NOT_W10E),
}


def script_lines(table=TABLE):
    with open(table, encoding="utf-8") as handle:
        rows = list(csv.reader(handle, delimiter="\t"))[1:]
    return [row[2] for row in rows if len(row) >= 3]


def case(case_id, focus, lines, facts=FACTS, must_not=MUST_NOT):
    return {
        "id": case_id,
        "focus": focus,
        "lines": lines,
        "facts": [{"id": i, "text": t, "all": g} for i, t, g in facts],
        "must_not": [{"text": t, "all": g, **({"unless": u} if u else {})} for t, g, u in must_not],
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("transcripts", nargs="+")
    parser.add_argument("--out", required=True)
    parser.add_argument("--no-script", action="store_true", help="only the recognized cases")
    parser.add_argument("--dialog", default="w10d", choices=sorted(DIALOGS))
    args = parser.parse_args()
    table, facts, must_not = DIALOGS[args.dialog]
    d = args.dialog
    recaps = [] if args.no_script else [case(f"{d}-script", "dialog as written", script_lines(os.path.join(ROOT, table)), facts, must_not)]
    for path in args.transcripts:
        with open(path, encoding="utf-8") as handle:
            transcript = json.load(handle)
        name = os.path.splitext(os.path.basename(path))[0].replace("transcript_", "")
        segments = [s for line in transcript["lines"] for s in line["segments"] if s.strip()]
        recaps.append(case(f"{d}-recognized-{name}",
                           f"Mac recognizer, {transcript['condition']}, WER {transcript['wordErrorRate']:.3f}", segments,
                           facts, must_not))
    with open(args.out, "w", encoding="utf-8") as handle:
        json.dump({"recaps": recaps, "continues": []}, handle, indent=1, ensure_ascii=False)
        handle.write("\n")
    print(f"wrote {args.out}: {len(recaps)} recap cases")


if __name__ == "__main__":
    main()
