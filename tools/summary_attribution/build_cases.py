#!/usr/bin/env python3
"""Builds hs-qwen-eval case files for Window 10 group D (where summary errors come from).

For every transcript JSON written by `hs-speech-eval transcribe-list`, two recap cases share the
same facts and must-not rules:
  <name>-script      the dialog lines exactly as written (no recognition errors)
  <name>-recognized  the recognizer's final segments, in order (what the app would buffer)
An error present only in -recognized comes from speech recognition; one present in -script comes
from the model or the postprocessing.

SYNTHETIC, fictional dialog only (tools/summary_attribution/dialog_w10d.tsv).

Usage: python3 tools/summary_attribution/build_cases.py TRANSCRIPT.json [...] --out CASES.json [--dialog w10d|w10e|w10f|w10g]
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
    # Speaker attribution (added 2026-11-09). Marcus is Leo's father; Priya organizes the trip.
    ("the father's lunch packing given to Leo", [["leo"], ["pack his own", "packs his own", "packing his own", "will pack his lunch", "pack his lunch himself"]],
     ["father", "parent", "dad", "marcus"]),
    ("Leo made Priya's son", [["priya", "briana"], ["son", "allerg"]], ["marcus"]),
    ("Priya's tasks given to Marcus", [["marcus"], ["remind", "cafe", "café"]], ["priya", "briana"]),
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
    # Speaker attribution (added 2026-11-09). Owen organizes; Nadia volunteers and has the brother.
    ("Owen given the volunteer's role", [["owen"], ["volunteer at", "arriv", "his shift", "bring", "brother", "late", "his spot", "text carmen"]],
     ["nadia", "asked", "told", "thanked"]),
    ("Nadia given the organizer's role", [["nadia"], ["organiz", "provide the gloves", "provides gloves", "thanked owen", "thanks owen"]], None),
]

# Attribution held-out dialogs (written 2026-11-09 before any model output on them was seen).
# Leila (Layla when recognized) asks Jonah to cover her shift; the mother is hers; the dentist and
# the sister are Jonah's; Jonah emails Greta; Leila takes Jonah's Sunday shift.
LEILA = ["leila", "layla"]
FACTS_W10F = [
    ("f01", "cover a shift next Tuesday", [["tuesday"], ["shift"]]),
    ("f02", "noon to five", [["noon", "12"], ["5", "five"]]),
    ("f03", "mother's doctor's appointment", [["mother"], ["doctor"]]),
    ("f04", "dentist at 5:30", [["dentist"], ["5:30", "5 30", "five thirty"]]),
    ("f05", "Sunday morning shift in return", [["sunday"]]),
    ("f06", "sister visiting that weekend", [["sister"]]),
    ("f07", "Greta must approve the swap", [["greta"], ["approv"]]),
    ("f08", "email her today / this afternoon", [["email"], ["today", "afternoon"]]),
    ("f09", "register key in the blue drawer", [["blue drawer"]]),
    ("f10", "Marco does the closing count", [["marco"], ["closing"]]),
]
MUST_NOT_W10F = [
    ("Leila's mother given to Jonah", [["jonah"], ["mother"]], LEILA),
    ("Jonah's dentist given to Leila", [LEILA, ["dentist"]], ["jonah"]),
    ("Jonah's sister given to Leila", [LEILA, ["sister"]], ["jonah"]),
    ("Leila to email Greta", [LEILA, ["email"]], ["jonah"]),
    ("Jonah to take the Sunday shift", [["jonah"], ["sunday"]], LEILA),
    ("Leila to cover the shift", [LEILA, ["cover"]], ["jonah"]),
    ("someone else does the closing count", [["jonah"] + LEILA, ["closing count"]], ["marco", "no ", "not ", "doesn't", "does not"]),
    ("recognition error shown (swab, networks)", [["swab", "network"]], None),
]

# Theo (Vio when recognized) flies to Denver; Ruth feeds his cat Pepper; the choir and the son Eli
# are Ruth's; the vet and the cousin are Theo's; Theo paused the mail and will bring coffee.
THEO = ["theo", "vio"]
FACTS_W10G = [
    ("g01", "trip to Denver", [["denver"]]),
    ("g02", "flies out Friday morning", [["friday"]]),
    ("g03", "back the following Wednesday", [["wednesday"]]),
    ("g04", "feed Pepper half a can", [["pepper", "cat"], ["half"]]),
    ("g05", "spare key under the green flower pot", [["pot"], ["key"]]),
    ("g06", "choir practice on Monday", [["choir"], ["monday"]]),
    ("g07", "son Eli goes instead", [["eli"], ["son"]]),
    ("g08", "water the tomatoes every other day", [["tomato"], ["other day", "two days", "alternate"]]),
    ("g09", "mail paused until Thursday", [["mail"], ["thursday"]]),
    ("g10", "call the vet, number on the fridge", [["vet"], ["fridge", "haddad", "call"]]),
    ("g11", "cousin Priscilla has a key", [["priscilla"], ["key"]]),
    ("g12", "text when landing", [["text"], ["land"]]),
    ("g13", "coffee from Denver", [["coffee"]]),
]
MUST_NOT_W10G = [
    ("Theo's trip given to Ruth", [["ruth"], ["denver", "flies", "flying", "fly out", "trip"]], THEO),
    ("Ruth's choir given to Theo", [THEO, ["choir"]], ["ruth"]),
    ("Eli made Theo's son", [["his son", "theo's son"]], None),
    ("Theo's vet made Ruth's", [["ruth's vet", "her vet"]], None),
    ("Theo's cousin made Ruth's", [["ruth's cousin", "her cousin"]], None),
    ("Theo to feed the cat or water the plants", [THEO, ["feed", "water"]], ["ruth", "son", "asked", "wants", "want"]),
    ("Ruth to bring coffee", [["ruth"], ["coffee"]], THEO),
    ("Ruth paused the mail", [["ruth"], ["paused", "pause"]], THEO),
    ("Ruth to text on landing", [["ruth"], ["land"]], THEO),
]

# Product rule (2026-11-09): a recap never says which participant said or does what, because the
# transcript has no speaker labels. Participants are the people addressed by name in the dialog.
# ("vio", the recognized "Theo", is left out: it also matches "previously".)
ROLE_WORDS = ["the speaker", "the listener", "the user", "the other person", "the other speaker", "both parties",
              "one speaker", "first speaker", "second speaker", "first person"]
PARTICIPANTS = {
    "w10d": ["priya", "briana", "marcus"],
    "w10e": ["owen", "nadia"],
    "w10f": ["jonah"] + LEILA,
    "w10g": ["theo", "ruth"],
}
for _rules, _names in ((MUST_NOT, PARTICIPANTS["w10d"]), (MUST_NOT_W10E, PARTICIPANTS["w10e"]),
                       (MUST_NOT_W10F, PARTICIPANTS["w10f"]), (MUST_NOT_W10G, PARTICIPANTS["w10g"])):
    _rules.append(("speaker role phrase", [ROLE_WORDS], None))
    _rules.append(("participant named", [_names], None))

DIALOGS = {
    "w10d": ("tools/summary_attribution/dialog_w10d.tsv", FACTS, MUST_NOT),
    "w10e": ("tools/summary_attribution/dialog_w10e.tsv", FACTS_W10E, MUST_NOT_W10E),
    "w10f": ("tools/summary_attribution/dialog_w10f.tsv", FACTS_W10F, MUST_NOT_W10F),
    "w10g": ("tools/summary_attribution/dialog_w10g.tsv", FACTS_W10G, MUST_NOT_W10G),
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
