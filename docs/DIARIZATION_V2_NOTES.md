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
