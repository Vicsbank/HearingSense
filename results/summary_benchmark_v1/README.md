# Summary benchmark v1 (Mac, synthetic, 2026-11-09)

Evidence: **Mac only** (M1 Max), Qwen3.5-4B MLX 4-bit, greedy decoding, `hs-qwen-eval --modes window9`.
SYNTHETIC fictional dialogs read by macOS voices (Samantha, Daniel, Karen, Moira, Rishi, Tessa,
Fred, Reed, Shelley); no microphone, no iPhone. Not a benchmark of real conversations.

## Data

`tools/summary_benchmark/`: 20 hand-written two-person dialogs (dentist, repairs, school, travel,
shopping, work …), each with 10–13 lexically scored facts and dialog-specific must-not rules, plus
common rules from `build.py`: participant names and speaker role words (the 2026-11-09 product
rule), an AM/PM nobody said, and statements about the conversation. Two splits, both written
before any model output on them was seen:

- **dev** `d01`–`d10` (234 facts over 20 cases): used to find and fix problems.
- **test** `t01`–`t10` (252 facts over 20 cases): held out; run once at the start (baseline) and
  once at the end. Its outputs were not read while changing anything.

Each dialog is scored twice: the script as written, and the Mac recognizer's segments
(`transcripts/`, `render_and_transcribe.sh`; WER 14.2 % over 2 729 words, an upper bound that
counts "seven thirty" vs "7:30" as errors).

Scoring is lexical (a fact needs all its word groups in one summary sentence). Watch for scoring
artifacts: sentence splitting is case-sensitive (an uncapitalized sentence merges with the previous
one), and a few must-not hits are false (e.g. "the six forty train left at 7:10").

## Results

| Run | Split | Facts | Must-not hits | No summary | Model time (median) |
|---|---|---|---|---|---|
| committed `48b19f6` (`dev_48b19f6`) | dev | 170/234 | 10 | 1 | 8.8 s |
| + postprocessing repairs, narrative (`dev_fix2_narr`) | dev | 191/234 | 3 | 1 | 8.9 s |
| + repairs, facts style (`dev_fix2_facts`) | dev | 192/234 | 1 | 0 | 12.3 s |
| committed `48b19f6` (`test_48b19f6`) | **test** | 200/252 | 8 | 0 | 9.3 s |
| + repairs, narrative (`test_fix2_narr`) | **test** | **203/252** | **3** | 0 | 9.3 s |
| + repairs, facts style (`test_fix2_facts`) | **test** | 179/252 | 4 | 2 | 14.6 s |

Intermediate dev runs: `dev_step2` (first three repairs only, 170/234, 3 hits) and the facts-prompt
variants `dev_step2_facts` (uncapitalized facts, inflated by the sentence-split artifact),
`_facts2`/`_facts3` (two rejected prompt wordings: 160 and 182 facts), `_facts4` (194, 10 hits),
`_facts5`/`_facts6` (question-line filter, then with accepted questions kept: 184/3 and 190/7).

The raw model drafts reach 204/234 (dev) and 223/252 (test); the gap to the final recap is what
the postprocessing removes.

## What changed (uncommitted at the time of writing)

Postprocessing (summary-postprocessing subagent, reviewed and tested by the main agent):

- AM/PM nobody said is removed from the statement instead of being accepted (`removed_unsaid_meridiem`).
- Statements about the conversation are dropped: "… was mentioned/discussed", "the plan remains
  unchanged", and such trailing clauses (`removed_commentary_clause`).
- An added channel word ("reminder email" when only "reminder" was said) is removed (`removed_unsaid_channel`).
- An unsaid month next to a said weekday and ordinal is removed (`removed_unsaid_month`).
- A value the same draft says was changed is not stated as current elsewhere (`removed_outdated_value`, `superseded_value`).
- Grounding false positives fixed: a statement that reports the answer to a yes/no question is no
  longer `denied_question`/`negation_flip`; "if … not" is not a denial; "between fifty two and
  fifty eight thousand" reads both ends in thousands; "a month" = "one month"; "at 8.30" reads as a time.

Facts style (main agent, experiment only, off by default): `OpenModelRecapProtocol.RecapStyle.facts`
asks Qwen for a fact list with line numbers and composes one sentence per fact; facts citing a
question line that the next line does not accept are left out. Select it with
`hs-qwen-eval --style facts`. The app keeps the narrative style.

## Reading

- The postprocessing repairs help on held-out dialogs, mainly in correctness: must-not hits 8 → 3
  with 3 more facts and no extra time. The large dev gain in facts (+21) did not carry over (+3):
  part of it was specific to the dev drafts.
- The facts style looked equal or better on dev but was clearly worse on test (−24 facts, two
  recaps rejected, +5 s): its facts often copy a line word for word or keep "I"/"you", and the copy
  limits and the speaker guard then remove them. Dev tuning of its prompt also swung results by
  ±15 facts per wording change. Not adopted.
- On test, 17 statements of the narrative style are still removed as `invented_value`. They were not
  inspected, to keep the test split held out; the next round should look for them on new dev data.

Limits: 20 small synthetic dialogs, two speakers each, clean files through the Mac recognizer;
lexical scoring; one run per configuration (greedy decoding, outputs identical across reruns of the
same build). Not an iPhone result.

## Round 3 (2026-11-09 evening): realistic evaluation, recognizer forms, completion

### Evaluation made closer to use
- **Noise.** DEMAND is no longer on disk (re-download needs approval). Instead,
  `tools/summary_benchmark/make_babble.py` makes SYNTHETIC cafe babble (four other macOS voices
  reading small talk, `data/test_signals/noise/babble4.wav`), mixed in with
  `hs-speech-eval transcribe-list --mix file:… --snr N`. Mac recognizer WER:
  dev 12.6 % clean / 13.9 % at 10 dB / 19.9 % at 5 dB; test 15.9 / 23.4 / 33.4 %.
- **Messier dialogs.** v2 splits `dialogs_dev2.py` (m01–m04) and `dialogs_test2.py` (n01–n04): longer, three
  speakers, fillers, self-corrections, side talk.
- **Round-3 sets.** dev = v1 dev + v2 dev, each as script, clean recognized and babble 10 dB (42 cases,
  534 facts). Held-out = v2 test in the three forms + v1 test babble 10 dB (a condition never run
  before), 22 cases, 309 facts. Every added completion sentence on dev was read by hand.

Starting point on round-3 dev (committed postprocessing plus the round-2 repairs): with v2 dialogs
and babble the model omits 28 % of facts and the postprocessing removes another 10 % (62 % kept).

### Recognizer experiments (Mac, dev): no gain, not adopted
- `SpeechTranscriber` alternatives (`.alternativeTranscriptions`, `AppleSpeechTranscriber(reportsAlternatives:)`,
  `--alternatives`): about 2 per result. The best-of-alternatives WER is 3–4 points lower, but mostly from
  forms ("3"/"three", "Yes"/"Yeah"). Misheard names and words are rarely among them ("Raj" → "Rudge"/"Rog",
  "Elm Street" → "L 3"). The option also makes the recognizer finalize short fragments, which would
  change the app's utterance boundaries. Off.
- Contextual strings (`AnalysisContext.contextualStrings`, `--context`): giving the dialog's own names
  changed nothing at all (names recognized 29/41 clean and 23/41 at 5 dB, with and without). Off.
  Both stay as off-by-default options for evaluation.

### Recognizer forms in the model input (adopted)
`RecognizedClockTimeRepair` now also writes "at 8.30" → "8:30", "Thursday at 345 works" → "3:45",
"the 4th of 1015" → "10:15" and "5 instead of 430" → "4:30" (strict conditions, never a meridiem),
and the grounder reads a short reply "815 is fine" after a clock time as a time. Round-3 dev: facts
422 → 431/534; v1 clean recognized 73.5 % → 82.9 %.

### Completion of left-out details (built, not adopted)
`CoverageGaps` (postprocessing subagent) finds lines whose time, date, money, count, code or name no kept
statement holds; `ConversationRecapEngine.completing` (off by default, `Policy.maximumCompletions`,
eval mode `window9_complete`) asks the model for one sentence per line and checks the draft again,
taking the result only when nothing kept is lost.
- Dev, first version: facts 431 → 449 but must-not hits 6 → 13 (completions of values a later line
  corrected, of questions, "the person"). After the gap finder skips questions and corrected values:
  **431 → 454, hits 6 → 6**, +3 s postprocessing (median).
- Read by hand, the 52 added dev sentences are about half right. On the script text they are mostly
  correct and useful. On recognized and babble text many repeat recognition garbage ("The number is
  430" for a time, "Children under 73", "The fans cost 240", one offensive misrecognition of
  "ticket 4821"). Grounding cannot catch this: the garbage is in the recognized line it checks
  against. The model's omissions in noisy text are partly good omissions. Possible next step:
  complete only lines with high recognizer confidence.

### Held-out result (round-3 held-out, 22 cases, 309 facts)

| Build | Facts | Must-not hits | No summary |
|---|---|---|---|
| committed `48b19f6` (`r3test_48b19f6`) | 223 | 11 | 0 |
| current working tree, narrative (`r3test_new`, window9) | **225** | **7** | 0 |
| current + completion (`r3test_new`, window9_complete) | 232 | 9 | 0 |

By condition (before → now): v1 test babble 65.9 → 67.5 %, v2 test babble 73.8 → 73.8 %, v2 clean
77.0 → 77.0 %, v2 script 78.7 → 78.7 %. The raw model drafts hold 248/309 (80 %).

### Reading
- What carries over to unseen dialogs is fewer wrong statements (held-out hits 11 → 7 here, 8 → 3 in
  round 2), not more facts (+2/309 here, +3/252 in round 2). The large dev fact gains came from fixing
  the dev drafts' specific false removals.
- On held-out text the model still leaves out about 20 % of the facts. Postprocessing still removes about
  8 % that the model got right (248 → 225). These two numbers, not prompt wording, bound the accuracy.
  Pattern-by-pattern fixes have reached diminishing returns.
- All of this is Mac evidence on synthetic speech. The iPhone microphone path (plan D3) is untested.
