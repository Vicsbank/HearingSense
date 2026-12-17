# Diarization v2: working notes

Branch `feature/diarization-v2`, from `feature/speaker-diarization` at `fc56f3b` (the baseline,
left as it is). Design and all baseline numbers: `docs/SPEAKER_DIARIZATION.md`.

## Baseline (fc56f3b; Mac and iPhone 17 agree)

Pipeline: 150 s audio ring in memory → on a summary request FluidAudio `OfflineDiarizerManager`
(pyannote community-1, VBx `Fa` 0.15, overlapping talk kept) → word-by-word alignment → recap by
the language model without speaker labels → checks → speakers from the evidence lines of each kept
statement (`SpeakerEvidenceAttribution`) → recording stored with the summary.

| Recording | Speakers found | DER | Utterances right / wrong / no speaker |
|---|---|---|---|
| `ami_calm` (real, 3 speakers) | 2 | 14.2 % | – |
| `ami_crosstalk` (real, 4 speakers) | 4 | 24.8 % | – |
| `turns` (synthetic, 3) | 2 | 35.5 % | 29 / 14 / 0 |
| `turns_voices_b` | 3 | 12.5 % | 38 / 3 / 2 |
| `crosstalk` | 2 | 38.3 % | 22 / 12 / 21 |
| `crosstalk_voices_b` | 2 | 35.8 % | 26 / 13 / 17 |

iPhone 17: about three minutes of audio, request to saved summary 20–23 s (diarization and
alignment 2.5–4.4 s, the rest is the language model).

## Plan (the student's decision, 2026-12-17: no recordings of his own; public real speech)

1. Evaluation set of real far-field English speech (AMI array microphone), plus a "far background
   speaker" test.
2. Streaming Sortformer (4 speakers, Core ML through FluidAudio) against the current pipeline.
3. Foreground / background voices (the student's idea): level relative to the loudest voice,
   reverberation, direction if stereo is possible.
4. Speaker-label correction by the on-device language model before the summary.

## Step 3, first look (Mac, no download; 2026-12-17)

`SpeakerPresence`: level of each voice where it talks alone, relative to the loudest voice.
`tools/diarization_test/make_far_speaker_mix.py` mixes a synthetic, reverberated "phone call across
the room" into the two AMI excerpts, 10 dB and 20 dB below the meeting's speech.

- 20 dB below: the diarizer does not report the far voice at all (both excerpts). Speech of it
  that the recognizer still transcribes would be an utterance "nobody was heard in".
- 10 dB below: the far voice is reported as a voice of its own, 4 dB above to 8 dB below the
  meeting's voices: level does not separate it.
- The meeting's own voices differ by 10–18 dB in this material (headset mix, one microphone per
  person with its own gain), so a 12 dB margin marks real participants as background.

So level alone does not decide on the headset mix, and the headset mix is the wrong material for
this question (no distance in it). It needs the array-microphone audio of step 1. `SpeakerPresence`
is not used by the app yet.

## Step 1: real far-field evaluation set (2026-12-17)

Downloads (approved by the student, in `data/downloads`, not in Git): AMI `Array1-01` and
`Mix-Headset` of ES2004a, IS1009a and TS3003a with the only_words reference turns (209 MB with the
earlier file); Sortformer palettized `SortformerOffline_v2.1` and `SortformerNvidiaHigh_v2.1` from
`FluidInference/diar-streaming-sortformer-coreml`, folder `v3/palettized` (206 MB; the fp16 builds
of about 255 MB each need about 2.4 GB of memory and were not fetched).

`tools/diarization_test/prepare_ami_farfield.py` cuts, per meeting, the three-minute window with
the least and the one with the most overlapping talk, from the table microphone (`_far`) and the
headset mix (`_head`), and mixes the calm window of another meeting (other room, other people) in
10 dB and 20 dB below the speech (`_bg10`, `_bg20`). `tools/diarization_test/evaluate.py` prints
the table. There is no transcript: every reference turn of a second or more stands for an
utterance, with a "word" every 0.3 s. DER: no collar, overlapping talk scored. All on the Mac.

## Step 2: Sortformer against the current pipeline (Mac)

Six windows each; utterances right / wrong / without a speaker, and mean DER:

| Engine | Table microphone | Headset mix | Mean DER far / head | Time for 180 s | Model |
|---|---|---|---|---|---|
| pyannote community-1 (current) | 84 / 27 / 27 | 98 / 18 / 22 | 25.0 % / 17.9 % | 0.7–0.8 s | 21.5 MB |
| Sortformer high context, palettized | 91 / 11 / 36 | 98 / 13 / 27 | 33.5 % / 30.2 % | 1.0 s | 104 MB |
| Sortformer offline, palettized | 75 / 30 / 33 | 82 / 32 / 24 | 41.1 % / 33.4 % | 0.4 s | 92 MB |

- Sortformer high context names the wrong voice for fewer utterances on the table microphone
  (11 of 102 named, against 27 of 111) and finds all four speakers where the current pipeline
  finds two or three; it leaves more utterances without a speaker and its DER is higher (more
  missed and falsely reported speech). It has four speaker slots and cannot report a fifth voice.
- Sortformer offline (palettized) is worse than the current pipeline on every count.
- Not measured: the fp16 builds, and anything on the iPhone.

## Step 3: foreground and background voices by level (Mac, table microphone)

Of the seconds in which only the background group talks, those given to a voice that is not
marked as background ("leak"), and of the seconds in which only the conversation talks, those
given only to voices marked as background ("lost"), summed over the three meetings:

| Background | Margin | Leak, calm windows | Leak, busy windows | Lost |
|---|---|---|---|---|
| 10 dB below | none (12 dB) | 103 of 128 s | 34 of 39 s | 0 |
| 10 dB below | 5 dB | 44 of 128 s | 28 of 39 s | 0 of 271 s |
| 10 dB below | 4 dB | 44 of 128 s | 25 of 39 s | 2 of 271 s |
| 10 dB below | 3 dB | 38 of 128 s | 24 of 39 s | 25 of 271 s |
| 20 dB below | any | 18 of 128 s | 19 of 39 s | 0 (3 dB: 24 s) |

- A group 20 dB below is mostly not reported by the diarizer at all; what leaks is given to a
  conversation voice that talks around it.
- A group 10 dB below is reported as voices of its own and measures 5 to 7 dB below the loudest
  (the room noise hides part of the difference). A 5 dB margin removes more than half of the leak
  in calm windows and loses nothing; in busy windows it changes little, because the background
  speech is merged into a conversation voice. 3 dB marks real participants.
- The margin between "everyone at the table" (within 4 dB) and "the group across the room" is
  thin and was chosen on three rooms. Reverberation and direction were not tried.
- With the headset mix the rule cannot work (10–18 dB between participants).

## Not done yet

- Step 4 (label correction by the language model): needs transcripts of real multi-speaker speech
  (the AMI word annotations, not downloaded) or the synthetic scripts.
- Nothing of v2 is wired into the app or measured on the iPhone.
