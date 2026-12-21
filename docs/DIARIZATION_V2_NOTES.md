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

## iPhone 17 (physical device, 2026-12-17; Debug build, one run, microphone off)

Engines side by side (`--hs-diarization-selftest --hs-diarization-engines`), twelve table-microphone
windows of 180 s (six plain, six with the 10 dB background). Error rates and counts are the Mac's.

| | pyannote community-1 | Sortformer high context, palettized |
|---|---|---|
| Model load | 1.1 s | 12.3–13.3 s (also on the second launch) |
| 180 s of audio | 2.1–2.4 s | 1.4 s (2.5 s the first time) |
| Memory footprint, peak | 606 MB | 576 MB |
| Memory after release | 195 MB | 557 MB (not given back) |
| Plain windows: right / wrong / no speaker | 84 / 27 / 27 | 91 / 11 / 36 |
| Plain windows: DER | 25.3 % | 32.6 % |
| Background leak with the 5 dB rule | 72.6 of 166.9 s | 57.4 of 166.9 s |
| Conversation lost to the rule | 0.5 of 270.9 s | 0.0 of 270.9 s |

The whole path with Sortformer (`--hs-diarization-selftest`; the earlier six recordings, the
summary by Qwen3.5-4B, word times spread over the script lines):

| Recording | Diarization + alignment | Request to saved summary | DER (pyannote before) | Utterances right / wrong / none (before) |
|---|---|---|---|---|
| `turns` | 1.90 s | 19.1 s | 9.9 % (35.5 %) | 41 / 2 / 0 (29 / 14 / 0) |
| `turns_voices_b` | 2.11 s | 20.6 s | 3.5 % (12.5 %) | 43 / 0 / 0 (38 / 3 / 2) |
| `crosstalk` | 1.32 s | 20.4 s | 5.7 % (38.3 %) | 28 / 0 / 27 (22 / 12 / 21) |
| `crosstalk_voices_b` | 1.74 s | 18.2 s | 5.5 % (35.8 %) | 33 / 0 / 23 (26 / 13 / 17) |
| `ami_calm` (headset mix) | 1.65 s | – | 41.0 % (14.2 %) | – |
| `ami_crosstalk` (headset mix) | 1.58 s | – | 34.3 % (24.8 %) | – |

- On the synthetic dialogues Sortformer keeps the three voices apart: 2 of 147 named utterances
  go to the wrong voice, against 42 of 154. Synthetic voices may suit it unusually well.
- On real meetings it names the wrong voice less often too (table above), but misses much more
  speech (41 s and 64 s of the two headset excerpts), hence the higher DER and more utterances
  without a speaker.
- With three voices found, fewer summary statements get a speaker (1 or 2 of 10, before 3 to 7):
  a statement is named only when its evidence lines have at most two voices, and the earlier
  count rested on two voices merged into one.
- No background voice was marked in these six recordings (there is none in them).

## In the app (this branch)

- `SummaryAudioService` uses Sortformer when `SortformerNvidiaHigh_v2.1.mlmodelc` is in the models
  bundle (Debug builds also look in `Documents/diarization-models`), else the pyannote pipeline.
  The model is not in the bundle and not in Git: as committed, the app still runs pyannote.
- `SpeakerLabeler` marks voices 5 dB or more below the loudest voice of the stretch as background
  (`SpeakerPresence`); their utterances are left out of the excerpt before the summary is written
  (never all of them). Either engine.

## Sortformer in the app (the student's decisions of 2026-12-17)

Size (+104 MB), the first load of 12–13 s and four speaker slots are accepted; the licence had to
be settled and the memory given back.

- **Licence.** The Core ML repository's CC BY 4.0 tag fits the v2 weights only
  (`nvidia/diar_streaming_sortformer_4spk-v2`: CC BY 4.0). The v2.1 weights used here
  (`nvidia/diar_streaming_sortformer_4spk-v2.1`) are under the NVIDIA Open Model License
  (version of 2025-10-24): commercial use and distribution of the model and of derivative models
  are allowed; whoever distributes it gives recipients a copy of the agreement and a "Notice" text
  file with the line "Licensed by NVIDIA Corporation under the NVIDIA Open Model License". Done:
  `tools/licenses/` (agreement text from NVIDIA's PDF, Notice), both copied into the models bundle
  beside the model, and the agreement in the app's acknowledgements. The agreement is revocable,
  ends on patent litigation against NVIDIA, and asks for use in line with NVIDIA's Trustworthy AI
  terms; this is a reading of the text, not legal advice.
- **Models bundle.** `SortformerNvidiaHigh_v2.1.mlmodelc`, `Sortformer-NOTICE.txt` and
  `NVIDIA-Open-Model-License.txt` go into `SpeakerDiarizationModels.bundle` (not in Git). With the
  model there the app uses Sortformer, without it the pyannote pipeline.
- **Memory.** `SortformerSpeakerDiarizer.release()` now calls the diarizer's own clean-up. iPhone 17
  (Debug, one run): footprint after release 567 MB at once, 65 MB after 3 s, 56 MB after 10 s
  (pyannote: 81, 53, 35 MB). The earlier "557 MB after release" was read at once; whether the
  clean-up call or only the waiting made the difference was not separated.
- **Load.** First load after launch 12.1–12.5 s; a second load in the same launch 0.17 s
  (pyannote 1.25 s and 0.13 s). So the app loads the models once in the background when listening
  starts and releases them, loads them again for each summary and releases them after it; a
  summary asked for during the first load waits and shows "Getting the voice model ready…".
  This path was built but not yet exercised by hand on the phone (the self-test loads on its own).
- **Whole path again** (iPhone 17, model from the bundle): request to saved summary 18.3–20.6 s,
  diarization + alignment 1.3–2.1 s; accuracy as in the table above.

## Accuracy work of 2026-12-16/17 (Mac; forward-only inference)

The student's decisions: recognize the listener's own voice; align by word and cut an utterance
where the speaker changes; do not show "maybe speaker 2" to the user; no phone recordings yet,
simulate real rooms instead; the summaries themselves must get better too.

### The listener's own voice (`EnrolledVoice`)

Ten seconds of the listener's voice are put in front of the audio and both are diarized as one
piece; the voice heard in the enrollment part is the listener in the rest. No voice-print model,
any engine. `SpeakerLabels.listener` carries it; the listener is never marked as background.
Not in the app's interface yet (no enrollment screen, nothing stored, summaries do not say "You").

Test (`tools/diarization_test/make_enrollment.py`): six table-microphone windows, each speaker in
turn enrolled with 10 s of their headset audio from outside the window; reference turns of 1 s or
more stand for utterances.

| | pyannote | Sortformer high context |
|---|---|---|
| Listener found | 9 of 12 | 11 of 12 |
| Listener's utterances recognized as theirs | 67 of 113 | 61 of 113 |
| … given to another voice | 28 | 31 |
| Other people's utterances taken for the listener's | 16 of 190 | 3 of 190 |

With Sortformer, what is called the listener's is nearly always theirs (61 of 64), but almost half
of what the listener says is missed, and in two windows all of it (the voice is merged with
another one). Not good enough to show yet.

### Utterances cut where the speaker changes (`SpeakerAligner.pieces`)

The recognizer does not end an utterance when the next person answers without a pause. Each word
goes to the voice heard through it; runs under three words join a neighbour; the utterance is cut
when two or more clear runs remain. In the app: `ConversationExcerpt.labelled(speakers:pieces:background:)`.

Test: script lines joined when the next starts within 0.6 s (up to three lines), words counted
(`hs-diarize --script … --join-gap`); word times are spread over the line, not a recognizer's.

| Recording, engine | Whole utterance: right / wrong / none | Cut: right / wrong / none |
|---|---|---|
| `turns`, pyannote | 57 / 77 / 421 | 378 / 177 / 0 |
| `turns`, Sortformer | 25 / 31 / 499 | 527 / 28 / 0 |
| `crosstalk`, pyannote | 166 / 82 / 328 | 257 / 141 / 178 |
| `crosstalk`, Sortformer | 110 / 0 / 466 | 271 / 0 / 305 |

### Simulated rooms (`tools/diarization_test/simulate_room.swift`)

Reverberation (decaying-noise impulse response), room noise, another recording as distant talk,
and a slow automatic gain. A rough model, not a measured room. Same two dialogues, words with cuts:

| Condition | `turns` pyannote | `turns` Sortformer | `crosstalk` pyannote | `crosstalk` Sortformer |
|---|---|---|---|---|
| clean | 378 / 177 / 0 | 527 / 28 / 0 | 257 / 141 / 178 | 271 / 0 / 305 |
| light (RT60 0.4 s, noise −25 dB) | 377 / 178 / 0 | 378 / 177 / 0 | 210 / 149 / 217 | 210 / 126 / 240 |
| hard (RT60 0.8 s, far, noise −15 dB, gain) | 363 / 192 / 0 | 378 / 177 / 0 | 200 / 139 / 237 | 210 / 115 / 251 |
| distant talk −12 dB, RT60 0.5 s, gain | 376 / 179 / 0 | 133 / 108 / 314 | 223 / 150 / 203 | 34 / 22 / 520 |

- Sortformer's lead on these dialogues is gone with light reverberation: it then merges the two
  similar synthetic voices as pyannote does. The clean result does not carry over.
- With other people talking in the room Sortformer breaks down (its four slots go to them);
  pyannote hardly changes.
- The 5 dB background rule does not survive automatic gain: on the six `_far_bg10` windows the
  leak rises from 72.6 to 131.6 of 166.9 s (pyannote) and from 57.3 to 98.7 s (Sortformer).
  Whether the app's microphone path applies such gain depends on the audio session mode
  (`AudioSessionPolicy`: default or measurement) and has to be checked on the phone.

- Tried and dropped: a cue that does not depend on gain, the swing of a voice's level over 20 ms
  steps (90th minus 10th percentile). Conversation voices 9.4–14.7 dB, background voices
  6.8–14.6 dB on the same windows: no separation. (The mixed-in group was recorded at a similar
  distance in its own room, so this set cannot show a reverberation cue either way.)

### What this means

On real table-microphone meetings Sortformer names the wrong voice less often (11 against 27 of
138) but leaves more without one, and it fails with a second group in the room. Neither engine is
accurate enough for three or four people in a reverberant room. No engine switch is recommended
on this evidence; the cuts at speaker changes help with either engine.

## Fusion, foreground-only alignment and the summary checks (2026-12-17)

### Two engines joined (`SpeakerFusion`, `FusedSpeakerDiarizer`)

Sortformer decides who is who; the pyannote pipeline fills in speech Sortformer did not report. A
pyannote voice is tied to the Sortformer speaker it talks at the same time as (by time, not by
voice-print embeddings); a voice that is two Sortformer speakers at once fills nothing; a voice
Sortformer never heard becomes a speaker of its own after 4 s. With the Sortformer model in the
bundle the app uses this.

| Six table-microphone windows | right / wrong / none | DER |
|---|---|---|
| pyannote | 84 / 27 / 27 | 25.3 % |
| Sortformer | 91 / 11 / 36 | 32.6 % |
| fused | 92 / 11 / 35 | 22.5 % |

The same on the Mac and on the iPhone 17. The utterances without a speaker are mostly two voices
at once, which filling in missed speech does not change. On the scripted dialogues the fusion
changes nothing. On the `_far_bg10` windows it lets more background through than Sortformer alone
(leak 71.8 against 57.4 of 166.9 s): what pyannote adds is also the distant group's speech.

iPhone 17 (Debug, one run): 4.1 s for 180 s of audio (pyannote 2.4 s, Sortformer 1.4 s). With both
model sets loaded the footprint peaked at 1020 MB, so the engines now run one after the other with
a release between; the footprint read between recordings was then 171 MB at most, but that reading
does not catch the peak inside a run (about one engine's, 580–610 MB; not measured). After release
33 MB within 10 s.

### Words aligned against the conversation's voices only

With a distant group talking, Sortformer's words of the conversation came out as "two voices at
once": all 314 unassigned words of `turns` were the conversation's, none the group's. Now the
voices marked as background (5 dB rule) are taken out of the turns before utterances and cuts are
decided (`SpeakerLabeler`; `hs-diarize --front-only`). Words right / wrong / none, Sortformer:

| Simulation | before | after |
|---|---|---|
| `turns`, distant talk −12 dB, no gain | 110 / 94 / 351 | 333 / 174 / 48 |
| `crosstalk`, distant talk −12 dB, no gain | 34 / 22 / 520 | 253 / 181 / 142 |
| `turns`, distant talk, automatic gain | 133 / 108 / 314 | 133 / 108 / 314 (no voice marked) |
| `crosstalk`, distant talk, automatic gain | 34 / 22 / 520 | 263 / 181 / 132 |

It stands and falls with the level rule. The app records in the default session mode, which
applies automatic gain; `AudioSessionPolicy.builtInMicMeasurement` exists (experimental). The
switch was not made: it changes the input of everything else in the app and needs a microphone
test on the phone, which needs the student's word.

### The listener's voice with the fused engine

No gain: 58 of 113 of the listener's utterances recognized, 4 of 190 of the others' taken for
theirs (Sortformer alone 61 and 3).

### Summary checks (Apple model, `hs-semantic-eval recap`, Mac)

The fall from 13/13 came from the deterministic checks removing true statements: "we" as the
speakers said it counted as naming a participant; a correction said in one line ("nine thirty, not
nine fifteen") counted as a value mismatch; a denial was read as a flip because of a nearby
question; a statement followed by a who-question counted as question only; and one clause naming
"the person with …" took the whole one-sentence summary with it, which then blocked the promotion
of a key point. Fixed in `SummaryPostprocessing` (tests: `EvaluationFalsePositiveTests`).

| | before | after |
|---|---|---|
| dev: summaries, facts, negations | 2/3, 8/13, 2/3 | 3/3, 13/13, 3/3 |
| held-out (read only, not tuned on) | 2/5, 10/26 | 2/5, 10/26, negations 1/4 |

The held-out scenes still fail (`unverifiable_speaker`, `copied_from_transcript`,
`invented_value`); more dev scenes of those kinds are needed before the rules are touched again.
Known gap, not fixed: against scene c02 a statement with the "not" dropped ("take it together with
grapefruit juice") is probably still accepted.

### Microphone test of the level rule (iPhone 17, 2026-12-17)

`--hs-diarization-mictest measurement` (Debug): the phone records in measurement mode while a
`_far_bg10` window is played once from the Mac's loudspeaker; audio in memory only, levels and
counts in the report. Authorized by the student in chat for this test.

- First pass: no result. The tap's closure ran as main-actor code on the audio thread and the app
  stopped when recording began (fixed: collector and tap are `nonisolated`).
- Second pass (played at 0.4 of full volume): recorded 217 s, but nothing can be concluded. The
  playback arrived at about −50 dBFS and the diarizers found 2 and 1 of 7 voices; a louder voice
  that is not the playback's was in the room (the student was on a phone call nearby); and the
  delay search stopped at 15 s although the playback began about 25 s in (now 45 s).
- For a usable pass: playback near full volume, the phone close to the loudspeaker, nobody talking
  in the room.

- Third pass (physical iPhone 17, measurement mode, full volume, quiet room, 215 s recorded, one
  window, one pass; build with the 15 s delay search, playback began 11.0 s in):

  | engine | voices found | background voice against the loudest | marked background | background leak | conversation lost | DER |
  |---|---|---|---|---|---|---|
  | pyannote community-1 | 3 of 7 | −8.5 dB (43.2 s alone) | yes | 8.5 of 56.6 s | 0.4 of 31.0 s | 50.7 % |
  | Sortformer high context | 2 of 7 | −4.4 dB (10.1 s alone) | no (under 5 dB) | 6.1 of 56.6 s | 0.0 of 31.0 s | 69.8 % |

  The background was mixed 10 dB lower in the file; with pyannote's turns 8.5 dB of that is left
  at the microphone in measurement mode, so the level rule holds there. With Sortformer's turns
  the difference measured is smaller and the rule does not fire. The playback still arrived at
  about −50 dBFS and most voices were not found, so the error rates say little about the engines.
  Not measured: the default mode on the phone (the comparison), more than one window, live voices.

- Fourth pass, the comparison (physical iPhone 17, **default mode**, same window, same volume
  and placement, 215.8 s recorded, playback began 11.0 s in):

  | engine | voices found | background voice against the loudest | background leak | conversation lost | DER |
  |---|---|---|---|---|---|
  | pyannote community-1 | 4 of 7 | −4.8 dB (49.9 s alone): not marked | 40.6 of 56.6 s | 0.0 of 31.0 s | 53.2 % |
  | Sortformer high context | 4 of 7 | −20.0 dB to a 2.2 s loud sound that is not in the playback | 0.0 of 56.6 s | 29.5 of 31.0 s | 61.8 % |

  Measurement against default, pyannote's turns: the background voice is 8.5 dB below the
  loudest voice in measurement mode and 4.8 dB in default mode; the leak is 8.5 s against
  40.6 s. The default mode's processing takes away about 4 dB of the difference, enough to
  switch the rule off. The default mode's input is about 18 dB louder (−32 against −50 dBFS).

  A flaw of the rule seen with Sortformer's turns in default mode: one short loud sound
  (2.2 s alone, 15 dB above the conversation, no reference speaker) became "the loudest voice"
  and every real voice was marked background (29.5 of 31.0 s of conversation lost). The
  reference level must not come from a voice with so little speech.

  One window and one pass per mode; loudspeaker playback, not live voices.

### After the microphone test (2026-12-17)

- `SpeakerPresence`: the reference level comes from the loudest voice with at least 5 % of all
  solo speech (`minimumReferenceShare`), so a short loud sound no longer makes every voice
  background. Two tests.
- `InputGain` and the policy "iPhone mic, fixed gain" (`builtin-mic-measurement`): measurement
  mode with a constant 18 dB and a soft limit, applied in `MicrophoneCapture` before the level
  meter and every consumer.
- Not validated with the fixed-gain policy, and needed before it becomes the default: sound
  warnings (the classifier and the −60 dBFS quiet threshold were tuned on the default mode's
  input), live transcription, and whether media keeps playing unchanged on AirPods. The
  Simulator does not reproduce the phone's input processing, so none of this can be shown there.

### Default against fixed gain through the app's own pipeline (physical iPhone 17, 2026-12-17)

One loudspeaker pass per policy at full Mac volume: seven ESC-50 clips 10 s apart (siren, clock
alarm, car horn, door knock, glass breaking, siren, clock alarm), then 90 s of corpus speech
(AMI headset mix). Started with the app's Start button; read from the Debug diagnostics export
(metadata only). `--hs-audio-policy <id>` picks the policy.

| | default mode | measurement + 18 dB |
|---|---|---|
| siren (2 clips) | 2 confirmed | 2 confirmed |
| clock alarm (2) | 2 confirmed (Alarm, with Phone ringing) | 2 confirmed (same) |
| door knock | confirmed | confirmed |
| car horn | not confirmed | confirmed as Horn |
| glass breaking | Kitchen sounds / Handling objects | the same |
| speech: windows, utterances, final segments | 66, 15, 38 | 75, 13, 35 |
| transcription failures | 0 | 0 |

No warning was lost with the fixed gain and about the same amount of speech was picked up. The
word accuracy of the transcription was not measured (no text leaves the app). One pass each, so
single differences (the car horn) may be chance. Not checked: media playing on AirPods.

The fixed-gain policy is the recommended policy on this branch from here on.

## Summary fact score and four tricks (2026-12-20, Mac)

The goal from here on is that the facts of the summary are right, not the speaker error rate.
Everything below is **Mac (M1 Max) evidence** with Qwen3.5-4B-MLX-4bit (greedy, thinking off) on
**synthetic recordings** (macOS voices reading scripts; the script text stands in for the
recognizer's transcript, so recognition errors are not in it). Nothing was run on an iPhone.

### The score (`hs-qwen-eval factscore`, `tools/summary_facts/`)

- Four scripted three-voice dialogues, each as a clean recording ("turns") and one with overlapping
  speech ("crosstalk"): `science_fair` (the recording the branch already had) and `clinic` are the
  development set; `camping` and `bake_sale` were written afterwards and are held out. Recordings:
  `tools/diarization_test/make_synthetic_dialog.py --dialog tools/summary_facts/dialogs/<name>.json`;
  diarization and manifests: `tools/summary_facts/prepare.py`.
- `tools/summary_facts/<name>.facts.json` lists by hand the facts a good summary should hold
  (147 per recording set, 294 over the 8 recordings; 47 x 2 = 94 of them are denials, bans, limits or
  corrections, counted on their own as "negations"), each as word groups a sentence must contain,
  with who said it, and `must_not` rules for statements that would be wrong (a denial turned
  round, a replaced value given as the final one).
- Per summary: facts right / missed, wrong statements, negations kept, and for statements the
  summary gives to a speaker whether the named voices are among those who said the fact
  (right / wrong / fact not listed). Sentences that match no listed fact are counted and were read by hand.
- The matching is deterministic word matching, so it under-counts a fact said in unexpected words.
  Rules were extended after reading outputs, and every run below was rescored with the final rules
  (`--rescore`). The thresholds of the voice print were chosen on the development set; I looked at
  the held-out similarity distribution once before fixing them, so the held-out set is not fully blind.

### Baseline (the app's recap as it is)

| engine | facts right | wrong | negations kept | who right / wrong / fact not listed | model time |
|---|---|---|---|---|---|
| fused (Sortformer + pyannote) | 145 / 294 | 8 | 44 / 94 | 26 / 5 / 60 unnamed statements | 6.6 s per recording |
| pyannote alone | 151 / 294 | 10 | 43 / 94 | 32 / 13 | 6.7 s |

By set (fused): existing recording 29 / 92 facts, 0 / 10 negations; development 65 / 154, 15 / 36;
held out 80 / 140, 29 / 58. The summary model never sees speaker labels, so the diarizer changes
the summary text only through where utterances are cut. **The summary loses half of the facts
and half of the denials whatever the diarizer does: the limit is the summary step.**

### Trick 1 - "me or someone else" (kept as a tested helper, not wired into the app)

Each recording was scored three times, once with each voice as the listener, who enrolled with
about 10 s of other sentences (`<name>_enroll_<n>.wav`). Speakers then are 1 = the listener, 2 = anyone else.

| way | utterances right / wrong / no speaker | statements right / wrong (of those named) | facts right | wrong |
|---|---|---|---|---|
| numbered voices (as it is) | 636 / 12 / 222 | 78 / 15 | 435 / 882 | 24 |
| enrollment put in front of the audio (`EnrolledVoice`) | 602 / 54 / 211 | 120 / 30 | 450 / 882 | 30 |
| voice print against each diarized voice (`VoicePrint`) | 641 / 7 / 222 | 116 / 28 | 435 / 882 | 24 |
| voice print against each line, no diarizer | 759 / 37 / 71 | 144 / 30 | 450 / 882 | 30 |
| voice print per voice, pyannote | 535 / 161 / 174 | 104 / 31 | 453 / 882 | 30 |

- The facts of the summary text do not change (the differences of 435 to 450 come from utterances cut
  at other places). What changes is how many statements can be given to a speaker: 93 to 144-174,
  at the same share of wrong ones (about 1 in 6).
- Every "wrong" one in all variants is a statement given to *both* sides where the script has one
  speaker (a question and its answer support the same statement); none names the wrong side alone.
- Putting the enrollment in front can damage the diarization itself (science_fair turns, fused:
  3 voices, DER 8.2 % became 2 voices, 37.8 %). Comparing a stored voice print
  (`FluidAudioDiarizer.embeddings`, the WeSpeaker embedding the pipeline already has, 0.5-0.8 s more)
  does not touch the diarization and made 7 line errors instead of 54. Per voice: own voice >= 0.85,
  other voices <= 0.76 (threshold 0.75 with a 0.05 margin).
- Caveat: enrollment and conversation use the same synthetic voice; a real voice varies more, and a
  real enrollment needs a microphone recording, which was not done.
- Verdict: useful for "who said what", no effect on the facts. `VoicePrint` and
  `hs-diarize --voiceprint` stay; the app has no enrollment screen yet.

### Trick 2 - quote first, then summarize (kept: `RecapStyle.quoted`; the clear win)

`QuotedFacts.swift`: the model lists each fact with the words of the transcript that say it; a
fact whose quote is not in the transcript is dropped; a fact that lost the "not/no/never/only" of
its quote is restated once from the quote, or dropped (`QuotedFactCheck`); the recap is the
checked facts, one sentence each. `quoted-narrative` adds a second request that writes a recap
from the checked facts and adds back any denial the written recap lost.

| style (fused) | facts right | wrong | negations kept (wrong) | model time | generated tokens |
|---|---|---|---|---|---|
| narrative (baseline) | 145 / 294 | 8 | 44 / 94 (2) | 6.6 s | - |
| existing `facts` style (Window 10) | 39 / 294 | - | - | - | 6 of 8 recordings gave no summary (answer cut at 700 tokens) |
| **quoted** | **207 / 294** | **5** | **69 / 94** (3) | 16.0 s | about 1200 |
| quoted-narrative | 190 / 294 | 3 | 62 / 94 (1) | 21.1 s | about 1600 |

- By set, quoted: existing recording 29 to 55 / 92 facts and 0 to 8 / 10 negations; development
  65 to 103 / 154 and 15 to 29 / 36; held out 80 to 104 / 140 and 29 to 40 / 58. Clean and overlapping
  recordings gain the same.
- 19 sentences of the quoted recaps match no listed fact. Read by hand: 17 are true details that
  the gold list does not have, 1 is a question copied as a fact, 1 is distorted ("No one will
  leave before Sunday evening" for one person's "I'm not leaving ..."). One matched sentence is
  distorted too ("Fish is no longer allowed" for "no fish, she doesn't like it anymore"). The
  remaining wrong statements are mostly a value that was later replaced, listed as its own
  sentence before the sentence with the final value.
- The checks themselves did little on this data: no quote was missing in 218 facts, and the denial
  check restated 7 facts. The gain comes from making the model go line by line with the words in front of it.
- Cost: 2.4 times the model time on the Mac, and the recap reads as a list of short sentences. The
  second request makes it read better and removes wrong statements (5 to 3) but loses 17 facts and takes longer.
- Verdict: keep. It is a `recapStyle` of `QwenSummarizationEngine`; the student allowed its use on
  2026-12-20 and the app asks for it (next section). The time on an iPhone has not been measured.

### Second round: other ways to make the quoted recap, same model (2026-12-20, Mac)

The student decided: no larger model for now; the quoted recap may be used. Five ways to build it
differently were tried, each alone against the quoted recap (`--style quoted --quoted <option>`,
`OpenModelRecapProtocol.QuotedOptions`). Two scoring rules were corrected first and everything in
this table rescored ("one hundred and fifty" counts as 150; a sentence that reports a question or
a suggestion as such is not a wrong statement). With them the tables above read 147 instead of 145
facts for the narrative baseline and 209 instead of 207 for the first quoted run.

| way (fused, 8 recordings) | facts right | wrong | negations kept | time per recording | development / held out |
|---|---|---|---|---|---|
| narrative (the app before) | 147 / 294 | 8 | 44 / 94 | 6.6 s | 65 / 82 |
| quoted, run again (this round's baseline) | 220 | 4 | 76 | 17.4 s | 105 / 115 |
| **`people`**: what a speaker says they will do is kept as "Someone will ..." | **247** | 3 | 79 | 18.1 s | 132 / 115 |
| `chunks=12`: facts listed window by window of 12 lines | 239 | 4 | 74 | 24.0 s | 128 / 111 |
| `coverage`: a second request for lines no quote pointed at | 230 | 3 | 80 | 31.0 s | 114 / 116 |
| `lines`: numbered lines, a fact cites its line number | 233 | 7 | 83 | 16.9 s | 118 / 115 |
| `settle`: a last request names facts that a later fact replaced | 215 | 3 | 74 | 20.3 s | 105 / 110 |
| `people,chunks=12` | 249 | 7 | 79 | 23.6 s | 131 / 118 |
| `people,lines` | 239 | 8 | 77 | 21.0 s | 114 / 125 |
| `people,chunks=12,lines` | 261 | 6 | 83 | 20.4 s | 140 / 121 |

- **How much is chance.** The quoted recap of this round differs from the first run only in how the
  prompt is laid out (line breaks, the transcript header) and scores 220 against 209. A difference
  of about 10 facts is therefore not evidence.
- **`people` is kept and is on in the app.** The first prompt told the model to write no person for
  "I", so "I'll bring the poster boards" was dropped; these were the largest group of missed facts.
  +27 facts with no more wrong statements and 0.7 s more. All of the gain is on the development
  dialogues (they have more such lines, and the idea came from reading their misses); the held-out
  ones stay at 115. "Who said what" also names more statements (75 to 115 right, 28 to 30 wrong).
  The price: many sentences begin with "Someone".
- `chunks` and `lines` also find more facts on the development set but copy more values that were
  corrected later (a window cannot see the correction; "The money is for the library", "The stand
  is number seventeen"), and their recaps hold more sentences that are no facts (up to 53 that match
  nothing, e.g. "Someone asked if ..."). The three together have the most facts (261) but twice the
  wrong statements of `people` alone. Not on; worth another look if recall matters more than length.
- `coverage` costs 13 s for a gain within chance. `settle` removed 1 wrong statement and 5 right ones.
- During these runs the Mac was busy twice and single requests ran into the 180 s limit; the
  affected runs (`chunks`, `coverage`) were repeated. `people,coverage` was hit as well and was not repeated.
- In the app (`SummarizationSetup`) after this round: `recapStyle: .quoted, quotedOptions: .init(people: true)`
  (the third round below added `gaps`). Updates
  of a recap while the conversation goes on still use the narrative prompts. **Not timed on an
  iPhone**; the Simulator build passes.

### Third round: other architectures, same model (2026-12-20, Mac; speed set aside)

The student asked for bolder architectures on the Mac, without an iPhone test and without looking at
speed for now. Same 8 recordings, fused diarization, script text as the transcript; compared with
`people` of the second round. Two scoring rules changed in this round and every row was scored with
them: a sentence with "asks if / asks whether" is a reported question, and "restriction" (peanuts) and
"complain" (drinks) no longer count as the wrong statement.

| `--quoted` | facts right of 294 | wrong | negations kept of 94 | sentences | s per recording | dev / held out |
|---|---|---|---|---|---|---|
| `people` (second round) | 247 | 2 | 79 | 230 | 18.1 | 132 / 115 |
| `people,gaps` | **259** | 1 | 84 | 302 | 44.9 | 136 / 123 |
| `people,gaps,check` | 256 | 1 | 84 | 292 | 47.8 | 134 / 122 |
| `people,each` | 241 | 12 | 75 | 348 | 67.2 | no summary on 1 of 8 |
| `people,ledger` | 153 | 2 | 51 | 146 | 74.1 | no summary on 2 of 8 |

- **`gaps` (kept, on in the app).** After the whole transcript was listed, code looks at each line
  and the facts whose quotes rest on it (`QuotedFactCheck.hasGap`): the line has a "not" and no fact of
  it carries one, a number and no fact has one, a day none of them names, an "I'll / I / my" and no
  fact about "someone", or no fact at all. Each such line is asked about once more on its own, with
  the six lines before it and the facts already listed from it; only facts whose quote is on that
  line and that add something are kept (`repeats`), and a fact that only reports a question ("Someone
  asks if ...") is left out. About 13 more short requests per recording. +12 facts with no more wrong
  ones, and the held-out dialogues move for the first time (115 to 123). The price: 72 more sentences
  for 12 more listed facts (the second look restates things in other words), and 2.5 times the time.
- **`check` (not kept).** One more request judges the added facts against the whole transcript
  ("keep / changed / unsure"). It took out as many right facts as wrong ones.
- **`each` (not kept): a ledger kept line by line** (`FactLedger`). Every line is its own request
  with the lines before it; the model notes what that line tells and writes answers out in full ("Not
  yet." gives "The forms are not printed yet."). No line is skipped, but a line alone does not show
  that its value is corrected later or was only a suggestion (12 wrong statements), one thought is
  spread over several half sentences, and on one recording the notes stayed so close to the words
  said that the app's verbatim check refused the whole summary.
- **`ledger` (not kept): the model also names the earlier notes a line replaces.** The 4B model
  marks far too many earlier notes as replaced (117 of 344 notes over the 8 recordings, 25 of 52 on
  one), most of them still true, so those facts leave the recap. `FactLedger` only lets a line replace notes it was shown and never a note with
  a denial; that was not enough.

**What the app's checks after the model do to a quoted recap** (`--raw` scores the model's recap of
the very same request before `ConversationRecapEngine`'s checks):

| | before the checks | after the checks |
|---|---|---|
| `people` | 260 facts, 2 wrong, 83 negations | 247, 2, 79 |
| `people,gaps` | 272 facts, 2 wrong, 88 negations | 259, 1, 84 |

The checks remove 13 right facts and 4 kept negations each time and one wrong statement in one of the
two runs. Sentences they removed although the script says them: "Dogs are allowed but must be on a
leash." (`negation_flip`), "Someone will bring a 4-person tent for the group to share.", "Lena's
brother will pick her up on Sunday at 9:00.", "The goal is $150.", "Someone will print the posters
tomorrow." (`superseded_value`, `invented_value`, `unverifiable_speaker`). The checks were written
for the narrative recap, whose sentences have no quote behind them; a quoted fact already has its
quote found in the transcript and its "not" compared. **Nothing was changed there**: it is summary
postprocessing (the project rule sends that to the `summary-postprocessing-xhigh` subagent), the
transcripts here are clean script text, and with a real recognizer the checks may catch more. It is
the largest known loss that is left (13 facts; `gaps` gained 12).

### Fourth round: the checks after the model use the quote (2026-12-21, Mac; speed set aside)

The checks after the model (`SummaryPostprocessor`, `ClaimGrounder`) were written for a narrative
recap and held every statement against the whole transcript. A quoted fact now travels with its
quote (`RecapDraft.quotedEvidence`, filled by `QwenSummarizationEngine.quotedRecap`); the checks look
the quote up in the transcript again themselves (`QuotedEvidenceCheck.lines`, the 75 % rule) and, for
a statement whose quote is found, ask the quote where the quote can answer
(`SummaryPostprocessing/QuotedEvidence.swift`):

- **Denials** (`negation_flip`): a word the statement asserts and other lines deny is no flip when
  the quote denies nothing or the statement still carries the quote's denial ("not off the leash" /
  "must be on a leash"); a word the statement denies is no flip when the quote denies it too.
- **Clock times** (`invented_value`, `value_mismatch`): an hour the quote's line says as a bare
  number next to another clock time ("twelve thirty to one"), and a time the recognizer wrote as one
  number next to "to / at / from" ("from 12 to 1230"), are said.
- **Replaced values** (`superseded_value`): a correction counts against the statement when its old or
  new line is the quote's line or shares words with it; not when the replacing line is more than two
  lines later and a nearer value of its sort stands between ("a four person tent" ... "is thirty
  dollars each okay?" "make it twenty"). A change another statement of the recap states does not
  outdate a value the quote says on a later line than that statement's own quote.
- **Facts in a row**: when no statement alone holds a run of source words over the limit but two
  neighbours together do, one of the two is left out (`copy_adjacent_after_removal`) instead of the
  whole recap being refused. The limit itself is unchanged.
- A quoted statement's evidence lines are its quote's lines (`SpeakerEvidenceAttribution` reads them).

Unchanged: copies and the limits on them, the speaker guard, values and names that are not in the
transcript, duplicates, filler, the title, updates and rewrites, and every statement without a quote
or whose quote is not found. `ConversationRecapEngine.Policy.usesQuotedEvidence` (on) switches it;
`hs-qwen-eval factscore --strict-checks` is the old behaviour, `--drafts <file>` keeps the model's
answers so that both are scored on the very same drafts, `--reports` prints what the first check did
to each statement.

**Script text as the transcript** (the 8 recordings and rules of the third round, `people,gaps`):

| | facts right of 294 | wrong | negations kept of 94 | dev / held out | who right / wrong | no summary |
|---|---|---|---|---|---|---|
| before the checks (third round) | 272 | 2 | 88 | 140 / 132 | - | 0 |
| checks as they were (`q4_script_strict`) | 259 | 1 | 84 | 136 / 123 | 150 / 40 | 0 |
| checks with the quote (`q4_script_quoted`) | **270** | 1 | 87 | 139 / 131 | 209 / 4 | 0 |

**A real recognizer's text as the transcript.** `tools/summary_facts/prepare_asr.py` cuts each
recording into its lines by the script's times and has Apple's on-device recognizer transcribe every
clip on the Mac (`hs-speech-eval transcribe-list`): 653 of 3226 words differ from the script (20.2 %;
digits for number words count, so an upper bound), `results/summary_facts/asr/`,
`manifest_fused_asr.json`. Same fact lists, same scoring.

| | facts right of 294 | wrong | negations kept of 94 | dev / held out | who right / wrong | no summary |
|---|---|---|---|---|---|---|
| before the checks (`q4_asr_raw`) | 252 | 10 | 79 | 130 / 122 | - | 0 |
| checks as they were (`q4_asr_strict`) | 215 | 9 | 66 | 127 / 88 | 115 / 23 | 1 of 8 |
| checks with the quote (`q4_asr_quoted`) | **252** | 10 | 79 | 130 / 122 | 176 / 9 | 0 |

- With script text the checks now cost 2 right facts instead of 13 and 1 kept negation instead of 4,
  and still remove the one wrong statement they removed before ("30 dollars each", replaced in the
  next line). What stays removed: "The microphone test takes about 4 minutes" (a later line proposes
  another length), and statements the speaker guard takes out ("... not the speaker's place").
- With recognizer text the old checks refused one whole recap (`bake_sale_crosstalk`, 31 facts): two
  short facts in a row repeated 13 source words together. That was the largest loss; the other seven
  recordings lost 6 right facts.
- **The risk asked about, measured:** recognition errors bring the wrong statements from 2 to 10
  before any check. The old checks removed 1 of the 10, the new ones none. That one, read by hand,
  is "Someone got in trouble for putting the microscopes on the windows, so they must only be on the
  notice boards.": the recognizer lost the word "Posters", the model took "them" for the microscopes
  of the line before; the ban itself is stated the right way round, and the old check removed it for
  a "flipped denial" it does not have. A second statement with the same wrong object ("Someone
  cannot put the microscopes on the windows.") passed the old checks as well. So neither version
  catches what the recognizer gets wrong: a statement is only ever held to the transcript's words.
  The 9 other wrong statements are the same in all three rows (an old stand number, a Friday that
  was corrected, a banned thing stated as allowed after misrecognized lines).
- Limits: synthetic voices; lines cut by the script's times, not by the app's segmentation; a Mac
  reading files, not an iPhone microphone; one run (the model is greedy, the two ways of checking
  were scored on the same drafts). The rules were written looking at what the checks removed on all
  8 recordings, so the held-out dialogues are not blind for this round. Nothing was run on an iPhone.

## Fifth round: wrong statements on recognizer text (2026-12-21, Mac; no iPhone)

Start: with the fourth round's checks the eight recordings give 1 wrong statement on script text and
10 on the Apple recognizer's text. Read one by one, the 10 are of two sorts:

- 6 are an offer or a first value that the next speaker turned down or replaced ("is thirty dollars
  each okay" - "Make it twenty"; "at my place" - "Not your place"; stand 17 - "it was moved"). The
  recognizer drops the question mark and garbles the words of the correction ("Our stand" heard as
  one unknown word), the model quotes the line faithfully, and the fourth round's quote checks let
  it through because the quote does say it.
- 4 are words the recognizer lost or changed ("must not take the blue pills" heard without "must
  not"; "No, not Friday" heard as "Friday. Friday."; "Posters" lost; a lost "So no marshmallows").

Three ways were measured. Scores are the summary fact score: right / wrong / negations kept.

**1. The checks read the reply to the quote (kept, in the app).** `QuotedEvidenceCheck.contestingLine`:
a quoted statement is removed (`superseded_value`) when the first real line after its quote (a) opens
with a rejection ("No,", "Not", "Actually", "Wait", "Sorry", "Make it") and gives another value of the
same sort - after "Wait"/"Actually" up to two lines later; (b) opens with "No"/"Not" and denies a word
the statement asserts; (c) repeats the statement's value and calls it taken/full/closed/booked; or
(d) has a short sentence (2-7 words, not a question, not opening with "And"/"Okay"...) with another
value of the same sort while not repeating the statement's value ("Thirty of them." - "Twenty is
plenty."). Not when the statement itself has a denial or the new value. Switch for measuring:
`Policy.readsReplyToQuote`, `hs-qwen-eval factscore --no-reply-check`.

| same model drafts | round 4 checks | round 5 checks |
|---|---|---|
| 8 recordings, script text | 270 / 1 / 87 (dev 139, held-out 131) | 269 / 0 / 86 (dev 138, held-out 131) |
| 8 recordings, recognizer text | 252 / 10 / 79 (dev 130, held-out 122) | 252 / 4 / 79 (dev 130, held-out 122) |
| 4 new recordings, script text (of 152 facts, 68 negations) | 133 / 11 / 60 | 131 / 7 / 60 |
| 4 new recordings, recognizer text | 116 / 10 / 51 | 115 / 7 / 51 |

Files: `results/summary_facts/q4_*` (round 4, eight recordings), `q5_script_reply`, `q5_asr_reply`,
`q5_blind_{script,asr}_{raw,strict,quoted,reply}` (before the checks, checks as before round 4,
round 4, round 5).

**2. Remove statements whose quote the recognizer was unsure of (measured, not adopted).** The
recognizer's confidence per line is now written by `hs-speech-eval transcribe-list`
(`results/summary_facts/asr/*.confidence.json`). It is a weak signal: lines with no word error have a
median lowest-run confidence of 0.58, lines with three or more errors 0.28, with wide overlap. On the
4 wrong statements left after way 1 (eight recordings, recognizer text, offline on the same
summaries): removing statements whose line's lowest confidence is under 0.2 removes 2 of the 4 and
22 of 252 right facts; under 0.1, 1 of 4 and 9 facts; mean confidence under 0.3, 1 of 4 and no fact
(2 statements). No threshold is worth its cost on this data.

**3. Remove statements whose quote the recognizer's other readings disagree on (measured, not
adopted).** With `--alternatives` (7 of 289 lines then get a different first reading; taking the best
reading everywhere would lower word errors from 653 to 538 - an upper bound nobody can reach without
the script). Removing statements where at least 30 % of the quote's words differ between readings
removes 2 of the 4 wrong statements and 11 of 252 right facts (34 statements); stricter or looser
settings are worse. The two it catches are the same two that confidence catches (the lost "must not"
and the lost "No, not"). Not adopted: 11 right facts for 2 wrong ones, on eight recordings whose
errors were looked at; it stays the most promising next step if a wrong "allowed" is judged much
worse than a missing fact.

**New recordings (the blind test).** `tools/summary_facts/dialogs/moving_day.json`, `school_trip.json`
and their fact lists were written by a separate agent that was told not to read the summarizer, the
checks, these notes or the results. Rendered and diarized as the others (`prepare.py --blind`,
`prepare_asr.py <folder> manifest_fused_blind`; recognizer WER 20.9 %, 331/1583). What they showed:

- Rules (a)-(c) of way 1, written from the eight recordings, removed **nothing** on the new ones
  (11 wrong before and after, script text). The new dialogues replace values in other words ("It went
  up, it's seventy five now", "Twenty is plenty", "Better leave out the grapes"). Rule (d) was written
  **after** reading these failures, so for rule (d) the new recordings are not a blind test any more;
  its 11 -> 7 is a development number. It also costs 2 right facts there (a statement with an old value
  and a true part goes as a whole).
- On new material the model with all checks states about 7 wrong things in 4 recordings, on script
  text too. So the "1 wrong in 8" of the earlier rounds was partly the result of rules shaped on those
  eight recordings. Most of the errors are of one kind: a proposal or first value given as settled.
- Read by hand, 3 of the 7 flagged on script text are the fact list being strict, not the summary
  being wrong ("was initially thought to be the 29th" twice, "decided against the steam train ride");
  4 are real (van pickup at 8, tickets $7, grapes twice). Left as counted; the lists were not edited
  after seeing results.
- Recognition errors as such cost right facts more than they add wrong ones: 131 -> 115 right, 7 and 7 wrong.

**Limits.** Synthetic voices, clips cut with the script's times, Mac files, one run, greedy decoding.
Nothing here was run on an iPhone. The reply rules read English openers only. Still not caught: a
replacement without a value ("Better leave out the grapes"), a reply that repeats the old value
("Seven is the weekend price. On school days it's five"), words the recognizer lost.

## Sixth round: the model judges whether the reply took a fact back (2026-12-21, Mac; no iPhone)

The fifth round's hand rules caught nothing on recordings they were not written for. This round asks
the model instead: every fact, with the line it was taken from and the next two lines, in one short
request - "CHANGED" or "STANDS" (`OpenModelRecapProtocol.replyInstructions`, option `replies`,
`QwenSummarizationEngine.takenBack`). A fact called CHANGED is left out. Two guards in code: a fact
that itself carries a denial or a correction is not asked about, and a later line that is only a
question is not shown. In the app the option is on (`people,gaps,replies`) together with the hand
rules. Evaluation: `hs-qwen-eval factscore --reply-judge` (with `--no-reply-check` for the judge alone).

Three versions were tried on the eight recordings and the fifth round's four (blind 1); the third was
fixed before the new recordings were scored. A longer prompt with more cases (version 2) removed more
right facts, not fewer.

**Blind test (blind 2).** `birthday_party`, `charity_run`: written by a separate agent that did not
read the summarizer, the checks, the notes or the results; I did not read the dialogues or their fact
lists before the run (its hand-back report did list which values each dialogue corrects). Each way of
checking was run once on the same model drafts. Recognizer WER 21.5 % (383/1782).

Right / wrong / negations kept:

| same drafts | round 4 checks | hand rules (round 5) | model judge | judge + hand rules (app) |
|---|---|---|---|---|
| **blind 2, script text** (150 facts, 60 negations) | 113 / 10 / 38 | 112 / 8 / 37 | 109 / 5 / 36 | 108 / 4 / 35 |
| **blind 2, recognizer text** | 108 / 11 / 34 | 108 / 10 / 34 | 105 / 5 / 33 | 105 / 5 / 33 |
| blind 1, script text (152, 68) | 133 / 11 / 60 | 131 / 7 / 60 | 129 / 2 / 60 | 129 / 2 / 60 |
| blind 1, recognizer text | 116 / 10 / 51 | 115 / 7 / 51 | 113 / 5 / 51 | 113 / 4 / 51 |
| 8 recordings, script text (294, 94) | 270 / 1 / 87 | 269 / 0 / 86 | 267 / 0 / 86 | 266 / 0 / 85 |
| 8 recordings, recognizer text | 252 / 10 / 79 | 252 / 4 / 79 | 247 / 5 / 79 | 247 / 4 / 79 |

Before any check, blind 2: script 120 / 10 / 38, recognizer 115 / 12 / 36. Files:
`results/summary_facts/q6_*` (`_raw`, `_quoted`, `_reply`, `_judge`, `_both`).

What this says:

- On the blind recordings the judge about halves the wrong statements (10 -> 5, 11 -> 5) where the hand
  rules barely move them (10 -> 8, 11 -> 10). It costs 3-4 right facts of 150 there and 3-5 of 294 on the
  eight recordings: it also calls "changed" some facts whose neighbour was corrected, or a proposal
  reported as a proposal.
- Only the blind 2 rows are a blind result. Blind 1 and the eight recordings were used to choose the
  prompt and the guards.
- The model answers each fact in one word, with nothing to check the answer against; the cost in
  right facts is the price of that. The requests are one per fact (about 30-40 per recap); speed was
  not measured and not optimized (the task set speed aside).
- Still wrong on blind 2 after both: a first value corrected much later or indirectly (party at six),
  a refusal given without the word for it ("Keep your money"), and recognizer errors.
- Blind 2 negations kept are low before any check (38 of 60): the model's draft misses them; the
  checks are not what loses them.

## Seventh round: a fact the reply took back is rewritten, not dropped (2026-12-21, Mac; no iPhone)

The sixth round found that on blind 2 only 38 of 60 negation facts are in the model's draft before any
check. Read line by line (blind 2, which is therefore a development set from here on), most of the
missing ones are not a "not" the model dropped: they are the *relation* between two lines - a value or
proposal in one line, another value or a refusal in the next ("Fifteen dollars per runner?" - "Ten is
plenty for families"). The draft has "someone suggested fifteen" and "the fee is ten"; nothing says
"not fifteen". The sixth round's judge then removed the first of the two.

Change (option `settled`, on in the app: `people,gaps,settled`): when the judge calls a fact CHANGED,
one more short request asks the model for one sentence that says what was settled and what was turned
down ("The room costs 55 dollars, not 40."), from the fact, its line and the next two lines
(`OpenModelRecapProtocol.settledInstructions`, `QwenSummarizationEngine.settled`). The sentence replaces
the fact when it carries a denial and does not repeat a standing fact; its quote is the later line it
shares most words with; otherwise the fact is dropped as before. The app's checks then run on it like
on any quoted statement. Evaluation: `--reply-judge --reply-rewrite`.

Two prompts were tried on the development sets; the second (two fixed sentence shapes) was worse
(blind 2 script 114 / 6 / 40 against 120 / 4 / 44) and the first was kept. Then blind 3 was scored once.

**Blind test (blind 3).** `flat_share`, `band_gig`: written by a separate agent that did not read the
summarizer, the checks, the notes or the results, and was told not to describe the content in its
report; I did not read the dialogues or fact lists. Recognizer WER 20.9 % (342/1635).

Right / wrong / negations kept, same model drafts:

| | before checks | round 4 checks | round 6 (judge + hand rules) | round 7 (rewritten) |
|---|---|---|---|---|
| **blind 3, script text** (150 facts, 62 negations) | 119 / 7 / 43 | 113 / 5 / 42 | 101 / 1 / 41 | 109 / 1 / 48 |
| **blind 3, recognizer text** | 104 / 17 / 40 | 102 / 14 / 39 | 93 / 6 / 38 | 98 / 6 / 43 |
| blind 2, script text (150, 60) | 120 / 10 / 38 | 113 / 10 / 38 | 108 / 4 / 35 | 120 / 4 / 44 |
| blind 2, recognizer text | 115 / 12 / 36 | 108 / 11 / 34 | 105 / 5 / 33 | 113 / 5 / 40 |
| blind 1, script text (152, 68) | 144 / 12 / 63 | 133 / 11 / 60 | 129 / 2 / 60 | 131 / 2 / 62 |
| blind 1, recognizer text | 132 / 13 / 57 | 116 / 10 / 51 | 113 / 4 / 51 | 116 / 4 / 54 |
| 8 recordings, script text (294, 94) | 272 / 2 / 88 | 270 / 1 / 87 | 266 / 0 / 85 | 268 / 1 / 86 |
| 8 recordings, recognizer text | 252 / 10 / 79 | 252 / 10 / 79 | 247 / 4 / 79 | 249 / 4 / 79 |

Files: `results/summary_facts/q7_*`. Only the blind 3 rows are a blind result for this round.

What this says:

- On blind 3 the rewrite gives back 8 (script) and 5 (recognizer) of the right facts the judge cost,
  and raises negations kept above every earlier stage (48 and 43 of 62), with no more wrong statements.
- The judge alone cost more on blind 3 than on blind 2 (113 -> 101 right on script text): it calls
  CHANGED too often. The rewrite repairs part of that; the judge's false alarms are the larger loss now.
- The one new wrong statement on the eight recordings (script text) is a rewrite that turned a
  correction round ("The second sound sample will not be cut ..."): a rewritten sentence is the model's
  own wording and is checked only by the app's ordinary checks.
- Several rewritten sentences are then removed by the app's checks (`superseded_value`,
  `value_mismatch` on "X, not Y" sentences whose quote is the later line). Not looked into this round.
- Still missing after all of this on blind 3: 14 of 62 negations on script text, 19 on recognizer text.

## Eighth round: real recordings, larger models, other recognizers, simpler checks (2026-12-22, Mac; no iPhone)

The student's request (2026-12-21): find real recordings, try larger models, simplify the check layer,
rethink speech recognition. All numbers below are Mac runs, one run each, greedy decoding.

**Real recordings.** AMI Meeting Corpus (CC BY 4.0, groups.inf.ed.ac.uk/ami): the headset mix of four
meetings (ES2002a, ES2008a, IS1009a, TS3003a) and the manual annotations v1.6.2. Audio, transcripts,
fact lists and summaries stay outside the repository (`~/.cache/hearingsense/ami`); only scores are
committed (`results/summary_facts/q8_real_scores.txt`). The tools are in `tools/summary_facts/ami/`.
The app's recap reads at most the last five minutes, so each meeting gives two excerpts of 3 to 4.5
minutes (eight excerpts, 140 facts, 10 negation facts). A subagent that had read neither the summarizer
nor the checks chose the excerpts and wrote the fact lists from the human transcripts and the human
summaries. One key pattern was corrected after the first run ("50,000 " matched "50,000,000" as a wrong
profit aim); the lists as delivered are kept beside the corrected ones. Each recognizer transcribed the
whole excerpt and its own segments are the lines; no speakers were given.

**What the real recordings show** (right / wrong of 140; negations are too few to read):

| text given to the summary | WER | 4B draft | 4B, round-7 checks | 4B, round-8 checks | 9B draft | 9B, round-8 checks |
|---|---|---|---|---|---|---|
| human transcript | - | 99 / 4 | 93 / 3 | 96 / 4 | 113 / 4 | 104 / 4 |
| Apple recognizer (the app's) | 21.2 % | 115 / 7 | 108 / 7 | 108 / 7 | 124 / 7 | 111 / 6 |
| Parakeet TDT 0.6B v2 | 19.0 % | 108 / 5 | 101 / 3 | 103 / 4 | 112 / 5 | 111 / 5 |
| Whisper large-v3-turbo | 21.9 % | 111 / 7 | 107 / 6 | 108 / 6 | | |
| Whisper large-v3 | 22.4 % | 114 / 7 | 109 / 7 | 109 / 7 | | |
| Whisper small | 22.6 % | 110 / 5 | 102 / 5 | 103 / 5 | | |

1. The main loss on real speech is facts the model never states (41 of 140 missed on the human
   transcript), not wrong statements (4 to 7). The synthetic dialogues were dense with corrections;
   real meetings are not, so seven rounds of work on wrong statements addressed the smaller problem.
2. The recognizers are within a few facts of each other, and Apple's is as good as any here. The
   human transcript scores lowest: it keeps every filler and broken sentence, the recognizers clean
   them up. Changing the recognizer is not where the accuracy is.
3. Qwen3.5-9B (4-bit, 5.6 GB) states 9 to 14 more facts than the 4B with no more wrong ones. On the
   synthetic blind set 3 it is no better than the 4B before checks (121 / 8 against 119 / 7).
   Qwen2.5-7B (already on disk) was worse (120 / 26). Whether a 9B runs on the iPhone was not tried.
4. The app's checks remove 5 to 13 right facts on real recordings and at most 2 wrong ones.

**Simpler checks (kept, on in the app).** `PostprocessingConfiguration.trustsQuote` /
`ConversationRecapEngine.Policy.trustsQuote`: a statement whose quote is found in the transcript is
supported by that quote and skips the value, name, polarity and reply checks (the hand-written rules of
rounds 4 and 5). The model's judge and rewrite (rounds 6 and 7), the copy limits, the speaker guard and
the duplicate and filler rules stay. Against the seventh round, same drafts (right / wrong / negations kept):

| set | round 7 | round 8 |
|---|---|---|
| blind 3, script (150, 62) | 109 / 1 / 48 | 120 / 3 / 52 |
| blind 3, recognizer | 98 / 6 / 43 | 103 / 8 / 44 |
| blind 2, script (150, 60) | 120 / 4 / 44 | 128 / 5 / 46 |
| blind 2, recognizer | 113 / 5 / 40 | 115 / 5 / 41 |
| blind 1, script (152, 68) | 131 / 2 / 62 | 136 / 2 / 62 |
| blind 1, recognizer | 116 / 4 / 54 | 120 / 5 / 55 |
| eight recordings, script (294, 94) | 268 / 1 / 86 | 269 / 1 / 87 |
| eight recordings, recognizer | 249 / 4 / 79 | 249 / 5 / 79 |
| real excerpts, Apple text (140, 10) | 108 / 7 / 8 | 108 / 7 / 8 |

More right facts on every synthetic set for 0 to 2 more wrong ones; no change on the real excerpts.
None of these rows is blind for this option: it was chosen after seeing blind 3 and the real excerpts.
On the real excerpts what the app still removes after this change is mostly the speaker guard
(statements that name a person, 13 of them on Apple text), duplicates, filler and copies: 115 right in
the draft, 108 shown. Those rules were not changed here; the speaker guard is the next thing to look at.

**Listing the facts in windows** (`chunks=15`, an option from the second round, not on): on the real
excerpts the 4B draft goes from 99 / 4 to 106 / 2 on the human transcript and from 115 / 7 to 114 / 3
on Apple text. Fewer wrong statements, right facts about the same. One run; not adopted.

**Limits.** Four meetings of one corpus (scripted design meetings, headset microphones, British and
European accents), eight excerpts, one run. Fact lists by one writer, checked by nobody else. The
speakers were not given to the summary, so who-said-what was not scored on real recordings. Speed and
memory on the phone were not measured for any option. Models downloaded for this round: Qwen3.5-9B-MLX-4bit,
whisper-small-mlx, parakeet-tdt-0.6b-v2 (Python packages mlx-whisper and parakeet-mlx).

### Trick 3 - the model decides who spoke where the audio does not show it (not kept on)

`--resolve-speakers`: lines without a speaker go to the model as "?" between the labelled lines;
it names the speaker from the context or answers "unknown" (`speakerInstructions`).

| engine | lines right / wrong / none, before | after | who right / wrong before | after | extra time |
|---|---|---|---|---|---|
| fused | 212 / 4 / 74 | 238 / 49 / 3 | 26 / 5 | 30 / 7 | 4.1 s on overlapping recordings |
| pyannote | 159 / 73 / 58 | 181 / 106 / 3 | 32 / 13 | 38 / 18 | 3.6 s |

Of 71 lines the model named for the fused engine, 26 were right and 45 wrong; it almost never
answered "unknown". With three voices and no names in the text, the words rarely show who is
speaking, and the model guesses from turn-taking. Wrong line labels are worse than none, so this
stays off; the app keeps "Someone (voice not clear)" for such statements. The prompt, the parser
and the flag remain so the result can be repeated.

### Trick 4 - a larger on-device Qwen: not tried (the student decided against it for now, 2026-12-20)

Sizes from the Hugging Face file lists (2026-12-20); memory is an estimate from the measured
3.03 GB MLX peak of the 4-bit 4B model scaled by weight size, not a measurement:

| model | download | estimated MLX memory | on an 8 GB iPhone |
|---|---|---|---|
| Qwen3.5-4B-MLX-4bit (in use) | 3.06 GB | 3.03 GB (measured, Mac) | runs today |
| Qwen3.5-4B-6bit | 4.11 GB | about 4.1 GB | probably fits, little room left |
| Qwen3.5-4B-MLX-8bit | 5.16 GB | about 5.2 GB | at or over the limit |
| Qwen3.5-9B-MLX-4bit | 5.98 GB | about 6.0 GB | too large |

## Not done yet

- Label correction by the language model was tried on the synthetic scripts (2026-12-20, above) and made
  more wrong labels than right ones; transcripts of real multi-speaker speech were not tried.
- Recognition errors (fifth round): the checks now read the reply to a quote (10 -> 4 wrong on the 8
  recaps with recognizer text). Words the recognizer lost are not caught; removing by confidence or by
  disagreeing readings was measured and costs too many right facts. Sixth round: the model judges the
  reply; on blind recordings 4-5 wrong statements in 4 recaps remain and many denials are missing from
  the model's draft itself (38 of 60 kept before any check).
- Seventh round: a changed fact is rewritten as what was settled. Open: the judge calls "changed" too
  often (blind 3: 113 -> 101 right before the rewrite gives 8 back), and the app's checks remove some
  rewritten "X, not Y" sentences.
- Eighth round: on real meeting recordings the loss is facts the model never states and statements the
  speaker guard removes, not wrong statements. Open: a 9B model on the phone, the speaker guard on real
  speech, listing facts in windows, more than four meetings.
- The `replies` / `settled` requests are one or two per fact; their time on a phone is unmeasured.
- The checks with the quote cover a first recap only; updates and rewrites of a recap are checked as before.
- A live view of what is being said now (open question, last change, what was said since the user last
  looked) is a proposal only; the line-by-line ledger that would feed it was too noisy with this model.
- The summary fact score has recognizer transcripts of clips cut by the script's times only (fourth round), none of
  the app's own segmentation, and no iPhone timing of the `quoted` style.
- The background rule has not been tried with a real phone microphone (automatic gain, a phone on a table).
- A caveat on the summary when utterances were left out.
