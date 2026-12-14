#!/usr/bin/env python3
"""Window 10 summary benchmark v1: builds hs-qwen-eval case files from hand-written SYNTHETIC dialogs.

Two splits, written before any model output on them was seen:
  dev   (dialogs_dev.py)   may be looked at while changing prompts or postprocessing
  test  (dialogs_test.py)  held out: run only to confirm a change chosen on dev

Each dialog becomes a "<id>-script" case (the lines as written) and, with --transcripts, a
"<id>-recognized" case (the Mac recognizer's segments from `hs-speech-eval transcribe-list`).

Scoring is lexical (packages/QwenRuntime/Sources/hs-qwen-eval): a fact is present when one
summary sentence or key point contains an alternative of every group, after lowercasing and
replacing punctuation other than ":$%'" with spaces. Common must-not rules are added here:
speaker role words and participant names (the 2026-11-09 product rule: a recap does not say which
of the people talking did what), an AM/PM nobody said (rule left out when a line says AM/PM or "in the morning" etc.), and statements about the conversation.

Usage (splits: dev, test = v1; dev2, test2 = v2, longer and messier):
  python3 tools/summary_benchmark/build.py --split dev --emit-tsv DIR          # one TSV per dialog for TTS
  python3 tools/summary_benchmark/build.py --split dev --out CASES.json [--transcripts DIR]
  python3 tools/summary_benchmark/build.py --split all --check                 # validate the data only
"""
import argparse
import importlib.util
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))

ROLE_WORDS = ["the speaker", "the listener", "the user", "the other person", "the other speaker", "both parties",
              "one speaker", "first speaker", "second speaker", "first person", "the caller"]
MERIDIEM = [f"{d} {m}" for d in range(10) for m in ("pm", "am")]
META = ["the conversation", "no further", "no other details", "nothing else was", "was discussed", "were discussed",
        "remains unchanged", "remained unchanged", "is mentioned", "was mentioned", "were mentioned"]
# AM/PM counts as said when a line has it, or a day part right after a time ("nine in the morning").
SAID_MERIDIEM = re.compile(
    r"(\d|\b(one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|thirty|forty five)) ?"
    r"(a\.m\.|p\.m\.|am\b|pm\b)|\bin the (morning|afternoon|evening)\b|\bat night\b", re.IGNORECASE)


def normalize(text):
    out = []
    for ch in text.lower().replace("’", "'"):
        out.append(ch if ch.isalnum() or ch in ":$%' " else " ")
    return " ".join("".join(out).split())


def load(split):
    path = os.path.join(HERE, f"dialogs_{split}.py")
    spec = importlib.util.spec_from_file_location(f"dialogs_{split}", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.DIALOGS


def common_rules(dialog):
    rules = [("speaker role phrase", [ROLE_WORDS], None)]
    names = [n.lower() for n in dialog.get("participants", [])]
    if names:
        rules.append(("participant named", [names], None))
    if not any(SAID_MERIDIEM.search(text) for _, text in dialog["lines"]):
        rules.append(("AM/PM nobody said", [MERIDIEM], None))
    rules.append(("statement about the conversation", [META], None))
    return rules


def case(dialog, suffix, focus, lines):
    rules = list(dialog.get("must_not", [])) + common_rules(dialog)
    return {
        "id": f"{dialog['id']}-{suffix}",
        "focus": focus,
        "lines": lines,
        "facts": [{"id": i, "text": t, "all": g} for i, t, g in dialog["facts"]],
        "must_not": [{"text": t, "all": g, **({"unless": u} if u else {})} for t, g, u in rules],
    }


def check(dialogs):
    problems, ids = [], set()
    for d in dialogs:
        if d["id"] in ids:
            problems.append(f"{d['id']}: duplicate id")
        ids.add(d["id"])
        said = normalize(" ".join(text for _, text in d["lines"]))
        for fid, _, groups in d["facts"]:
            for group in groups:
                if not any(normalize(alt) in said for alt in group):
                    problems.append(f"{d['id']} {fid}: no alternative of {group} occurs in the dialog")
        for text, groups, unless in d.get("must_not", []):
            for _, line in d["lines"]:
                said = normalize(line)
                if all(any(normalize(a) in said for a in g) for g in groups) and not any(normalize(u) in said for u in unless or []):
                    problems.append(f"{d['id']} must-not '{text}' already matches a line (check the unless list)")
                    break
        if len(d["facts"]) < 6:
            problems.append(f"{d['id']}: only {len(d['facts'])} facts")
    return problems


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--split", choices=["dev", "test", "dev2", "test2", "all"], required=True)
    parser.add_argument("--out")
    parser.add_argument("--transcripts", action="append", default=[],
                        help="DIR[:LABEL] of <dialog id>.json from hs-speech-eval transcribe-list; repeatable. "
                             "Each adds <id>-recognized[-LABEL] cases")
    parser.add_argument("--emit-tsv", help="write <dialog id>.tsv (id, voice, text) for text-to-speech")
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    dialogs = load("dev") + load("test") + load("dev2") + load("test2") if args.split == "all" else load(args.split)

    problems = check(dialogs)
    for p in problems:
        print("warning:", p, file=sys.stderr)
    if args.check:
        print(f"{len(dialogs)} dialogs, {sum(len(d['facts']) for d in dialogs)} facts, {len(problems)} warnings")
        return

    if args.emit_tsv:
        os.makedirs(args.emit_tsv, exist_ok=True)
        for d in dialogs:
            with open(os.path.join(args.emit_tsv, f"{d['id']}.tsv"), "w", encoding="utf-8") as handle:
                handle.write("id\tvoice\ttext\n")
                for n, (voice, text) in enumerate(d["lines"], 1):
                    handle.write(f"{d['id']}-{n:02d}\t{voice}\t{text}\n")
        print(f"wrote {len(dialogs)} TSV files to {args.emit_tsv}")

    if args.out:
        recaps = []
        for d in dialogs:
            recaps.append(case(d, "script", d["topic"], [text for _, text in d["lines"]]))
            for spec in args.transcripts:
                folder, _, label = spec.partition(":")
                path = os.path.join(folder, f"{d['id']}.json")
                with open(path, encoding="utf-8") as handle:
                    transcript = json.load(handle)
                segments = [s for line in transcript["lines"] for s in line["segments"] if s.strip()]
                recaps.append(case(d, "recognized" + (f"-{label}" if label else ""),
                                   f"Mac recognizer, {transcript['condition']}, WER {transcript['wordErrorRate']:.3f}", segments))
        with open(args.out, "w", encoding="utf-8") as handle:
            json.dump({"recaps": recaps, "continues": []}, handle, indent=1, ensure_ascii=False)
            handle.write("\n")
        print(f"wrote {args.out}: {len(recaps)} recap cases, {sum(len(c['facts']) for c in recaps)} facts")


if __name__ == "__main__":
    main()
