# Window 10 group D: where summary errors come from (Mac, 2026-11-08)

Evidence: **Mac only** (M1 Max), SYNTHETIC fictional dialog, no microphone, no iPhone. The
2026-11-08 phone dialog script was not kept, so a new dialog of the same shape was written
(`tools/summary_attribution/dialog_w10d.tsv`: 15 lines, school field trip, macOS voices Samantha and
Daniel, one file per line). Nothing of the phone transcript was read.

## Reproduce

```bash
tools/summary_attribution/make_dialog.sh                      # data/test_signals/window10d/*.aiff
(cd packages/HearingSenseKit && swift build -c release --product hs-speech-eval && .build/release/hs-speech-eval transcribe-list)
python3 tools/summary_attribution/build_cases.py results/window10_summary_attribution/transcript_clean.json \
  --out results/window10_summary_attribution/cases_clean.json
hs-qwen-eval fresh --data results/window10_summary_attribution/cases_clean.json --modes legacy,window9 --texts \
  --json results/window10_summary_attribution/qwen_clean_run1.json
```

`hs-qwen-eval` is built as in `docs/research/QWEN35_HEARING_SENSE_INTEGRATION.md`; on this Mac the
default Xcode 27.2 Metal toolchain was enough (no custom toolchain).

## D1: Mac recognizer on the files (`transcript_clean.json`)

Production `AppleSpeechTranscriber`, files fed faster than real time, no noise. WER 5.4 %
(11/204 words, an upper bound). The recognizer split the 15 lines into 26 segments (the phone
reported 26 utterances for its dialog). Recognition errors:

| Spoken | Recognized |
|---|---|
| Priya | Briana |
| leave | lead |
| lunch | launch |
| eight fifteen | 815 |
| two thirty | 230 |

Money and dates came out well formatted ("$18", "Thursday the 12th").

## D2: Qwen3.5-4B + Window 9 postprocessing (`qwen_clean_run*.txt/json`)

16 facts and 7 must-not rules, scored lexically (`build_cases.py`). Greedy decoding: three runs
gave identical output, so repeats show no variance.

| Input | Raw model | Window 9 final | Missed (final) | Must-not hits (final) |
|---|---|---|---|---|
| script as written | 13/16 | 13/16 | items to bring, "no glass bottles", Ms. Lopez | none |
| Mac recognized text | 14/16 | 14/16 | 8:15 departure, 2:30 return | bare "815" shown to the user |

Attribution:

- **Recognition → model → postprocessing (the main defect).** The recognizer writes spoken clock
  times without a colon. The model copied "815" into the summary (it is grounded lexically, so it
  stays) and turned "230" into "23:00" (and the departure into "8:00" in a key point). The grounder
  removed those statements as `invented_value`, correctly, but the removal also took the sentence
  carrying the allergy and the return time. Both times are lost.
- **Recognition errors that did not reach the summary:** "launch", "Briana", "lead" (the model
  wrote "lunch" and no name).
- **Model only:** on the script the summary left out what to bring, the glass rule and whom to
  email; on the recognized text it kept them. Small invention in both: "reminder email" (the
  script says only "send a reminder").
- **Legacy postprocessing** (for comparison) loses 4–7 more facts on the same drafts.

This does not prove what caused the phone's "free tape"/"meal trip": the phone path (speaker,
room, iPhone microphone) is noisier than files, and its script differed. It shows that recognized
words can be wrong in the summary, and that bare recognized times are a reproducible defect.

## Fix: recognizer clock-time repair (2026-11-08)

`RecognizedClockTimeRepair` (SummaryPostprocessing; written by the summary-postprocessing
subagent, reviewed by the main agent) writes a bare recognized number as H:MM only when every
condition holds: 3 digits H MM (H 1–9) or 4 digits HH MM (HH 10–12), MM 01–59; a time preposition
before it (at, by, until, till, before, after, since; about/around only with more evidence; from/to
and between/and only as a whole range); end of line, punctuation, a meridiem, a time word or a
closed list of function words after it; no quantity word, no adjacent number, and the same digits
not used otherwise in the line. It only inserts a colon, never AM/PM. `ConversationRecapEngine`
applies it to recap, Continue and rewrite input, so the model and the grounding lines read the
same text; the buffer, live captions and saved records keep what was recognized. The save gate
checks copies against both texts (only stricter). Mac: 720 package tests pass, 0 fail; iOS
Simulator Debug build succeeds. Nothing ran on the iPhone.

| Case | Before repair (final) | After repair (final) |
|---|---|---|
| w10d recognized (seen: the dialog the repair was designed from) | 14/16, bare "815" shown, 2:30 lost | **16/16**, 0 must-not hits, 0 removals (`qwen_clean_repaired.txt`) |
| w10d script | 13/16 | 13/16 (unchanged, no bare numbers) |
| w10e recognized (held-out dialog written after the repair) | 10/13: model turned "115" into "11:50"; the grounder removed it with the correct 9:45 and 10:30 (`heldout_qwen_baseline.txt`) | **11/13**: 9:45, 10:30–1:15, 2 o'clock right; 150 families, room 305, flight 815 untouched (`heldout_qwen_repaired.txt`) |
| w10e script | 13/13 | 13/13 |

The w10e "before" run used a temporary build of `ConversationRecapEngine.swift` at `HEAD`; the
file was restored byte-identical afterwards (checked with `cmp`).

Remaining errors in these runs, not addressed:

- Recognition: "Carmen" → "common" (the instruction to text her is lost), "Priya" → "Briana",
  "lunch" → "launch" (corrected by the model).
- Model: omissions on the w10d script (items to bring, glass rule, Ms. Lopez) and on w10e
  recognized (Saturday food bank); on the w10e script the summary says **Owen** is the volunteer,
  but Owen is the organizer and Nadia volunteers (an attribution error the lexical scoring does not
  catch); "2:00 PM"/"6:00 PM" add a meridiem nobody said; filler "the conversation ended without
  further changes"; "reminder email" for "reminder".
- Postprocessing: one `restated_copy` turned "Volunteers check in … then go to room 305" into
  "Volunteers were checked in … then were taken to room 305" (tense and agency changed).

Limits: two small synthetic dialogs, Mac recognizer on clean files, one seen and one held-out
case; greedy decoding, so repeats add no variance. Not an iPhone result and not a benchmark.
