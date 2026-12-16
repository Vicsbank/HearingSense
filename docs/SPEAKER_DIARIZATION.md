# Speaker diarization for requested summaries

Branch `feature/speaker-diarization` (not merged). Adds "who said what" to a summary the user asks
for, and keeps the recording that summary was written from.

## What changes for the user

- Ordinary listening is unchanged. Nothing analyses voices while the app listens.
- While "Transcribe nearby speech" is on, the microphone audio of the last 150 s is held **in
  memory only**, next to the transcribed sentences, and expires there.
- When the user asks for a summary (or a followed conversation is updated), the audio of the
  utterances being summarized is diarized on the iPhone, the turns are joined with the utterances
  by time, and the summary page shows a "Who said what" section ("Speaker 1", "Speakers 1 and 2";
  numbers, never names).
- Once the summary is saved, that stretch of audio is written beside it
  (`Application Support/SummaryAudio/<summary id>/part-NNN.m4a`, AAC mono 48 kbit/s, about 1 MB
  per 3 minutes, excluded from backups) with a manifest of the turns. It is deleted with the
  summary, and "Delete All Saved Summaries" deletes all of it. Audio that no summary was made
  from is never written anywhere.
- No network: the models are part of the app; FluidAudio's downloader is never called.
- English only, like the rest of the summaries.

**This changes the privacy statement of the product** ("no audio is stored"). Before this branch
is merged, `CLAUDE.md` (Privacy), `site/privacy/index.html`, the privacy manifest comment and the
App Store privacy answers have to be revised by the student. The in-app texts (Speech data and
privacy, the summary page) are already changed on this branch.

## Design

| Part | Where |
|---|---|
| Audio ring buffer, alignment, speaker continuity, archive, DER | `packages/HearingSenseKit/Sources/SpeakerDiarization` (no third-party code) |
| Evidence-based attribution | `packages/HearingSenseKit/Sources/SummaryPostprocessing/SpeakerEvidenceAttribution.swift` |
| FluidAudio adapter, `hs-diarize` tool | `packages/SpeakerDiarizationRuntime` (FluidAudio 0.18.7, `Diarizer` trait only) |
| App wiring | `apps/ios/HearingSense/Conversation/SummaryAudioService.swift`, `ConversationIntelligenceController` |
| Device self-test | `apps/ios/HearingSense/Diagnostics/DiarizationSelfTest.swift` (`--hs-diarization-selftest`) |

- **Model.** FluidAudio's offline pipeline (`OfflineDiarizerManager`): pyannote
  speaker-diarization-community-1 converted to Core ML (powerset segmentation, WeSpeaker
  embedding, PLDA + VBx clustering). Chosen over the streaming diarizers because the audio is
  complete when the summary is asked for, and it keeps overlapping speakers
  (`exclusiveSegments = false`). Models: 21.5 MB, CC-BY-4.0, pinned revision and SHA-256 in
  `tools/prepare_diarization_models.py`, installed into
  `apps/ios/HearingSense/Resources/SpeakerDiarizationModels.bundle` (not in Git).
- **The language model never sees a speaker.** The recap prompts, `SpeakerAttributionGuard` and
  every check work as before. After the checks, each kept statement's grounding evidence lines
  give the speakers of those utterances. Fail closed: a statement is attributed only when the
  deterministic grounding found it supported, every evidence line has a known speaker, and at
  most two voices are involved. Otherwise the statement stands without a speaker.
- **Alignment.** An utterance gets a speaker when one voice has at least 70 % of the talk inside
  it; overlapping talk or a turn change inside the utterance leaves it without a speaker.
- **Failure.** No models, too little audio or a failed analysis: the summary is written exactly
  as before, without the section. The recording is still stored.
- **Logs** hold counts and timings only.

## Preparing a checkout

```bash
python3 -I tools/prepare_diarization_models.py            # 21.5 MB from Hugging Face, checksums verified
python3 -I tools/diarization_test/make_synthetic_dialog.py    # synthetic dialogue (macOS voices), no download
python3 -I tools/diarization_test/prepare_ami_excerpts.py     # 33.6 MB: AMI meeting ES2004a (CC BY 4.0) + reference turns
```

## Tests

- `packages/HearingSenseKit`: `swift test` — all suites pass, including the new
  `SpeakerDiarizationTests`, `SpeakerEvidenceAttributionTests`, `SpeakerEvidenceWiringTests` (Mac).
- `packages/SpeakerDiarizationRuntime`: `swift test` — 5 tests (the model run is skipped without
  the models and the synthetic recording) (Mac).
- App: builds for the iPhone 17 Simulator and for the iPhone 17.

## Measurements

Test material, none of it recorded by the app:

- `turns` / `crosstalk`: an invented science-fair dialogue spoken by three macOS voices
  (Samantha, Daniel, Karen); `crosstalk` overlaps the turns. `*_voices_b`: the same with Rishi
  instead of Karen. Synthetic voices are a weak stand-in for people: two of them are regularly
  merged into one speaker.
- `ami_calm` (minutes 0–3) and `ami_crosstalk` (minutes 8–11, four speakers, 33.5 s of
  overlapping talk) from the AMI meeting ES2004a headset mix: real people. Only error rates are
  computed on these; they are not transcribed or summarized.

DER: no collar, overlapping talk scored.

### Mac (M1 Max, release build of `hs-diarize`)

| Recording | Audio | Diarization | Speakers found | DER |
|---|---|---|---|---|
| `ami_calm` | 180 s | 0.7–1.0 s | 1 of 3 | 16.5 % |
| `ami_crosstalk` | 180 s | 0.7–1.0 s | 3 of 4 | 26.9 % (30.2 % with FluidAudio's 1 s minimum segment) |
| `turns` | 188 s | 0.7–1.0 s | 2 of 3 | 35–36 % |
| `crosstalk` | 146 s | 0.7–1.0 s | 2 of 3 | 38–40 % |

### iPhone 17 Simulator (Debug build, `--hs-engine apple`; not device evidence)

The whole path ran: buffer, diarization, alignment, recap, archive. Same error rates as on the
Mac; timings in a Simulator Debug build say nothing about the phone.

### iPhone 17 (physical device)

Measured on 2026-12-16: iPhone 17 (iPhone18,3), iOS 27.3, Debug build, one run, microphone off,
test files fed into the buffer, summaries written by the on-device Qwen model (Qwen3.5-4B-MLX-4bit)
from the synthetic script. Models loaded in 1.50 s (first load after launch).

| Recording | Audio | Diarization + alignment | Speakers found | DER |
|---|---|---|---|---|
| `ami_calm` | 180 s | 4.98 s (first run) | 1 of 3 | 16.5 % |
| `ami_crosstalk` | 180 s | 2.56 s | 3 of 4 | 26.9 % |
| `turns` | 188 s | 4.13 s | 2 of 3 | 35.5 % |
| `turns_voices_b` | 194 s | 4.68 s | 3 of 3 | 10.3 % |
| `crosstalk` | 146 s | 2.73 s | 2 of 3 | 38.3 % |
| `crosstalk_voices_b` | 165 s | 3.83 s | 2 of 3 | 35.8 % |

From the request to the saved summary (diarization, alignment, summary, checks, stored recording):

| Recording | Total | Summary engine | Recording stored | Statements with a speaker |
|---|---|---|---|---|
| `turns` | 21.3 s | 17.1 s | 1132 KB in 0.14 s | 7 of 10 |
| `turns_voices_b` | 23.0 s | 18.2 s | 1164 KB in 0.12 s | 3 of 10 |
| `crosstalk` | 23.8 s | 20.9 s | 891 KB in 0.14 s | 1 of 11 |
| `crosstalk_voices_b` | 20.6 s | 16.6 s | 998 KB in 0.12 s | 3 of 10 |

About three minutes of audio therefore take 21–24 s, of which diarization is 3–5 s; the language
model is the rest.

Utterances given a speaker (synthetic dialogues, against the script's speakers):

| Recording | Utterances | Right | Wrong | Left without a speaker |
|---|---|---|---|---|
| `turns` | 43 | 29 | 14 | 0 |
| `turns_voices_b` | 43 | 39 | 3 | 1 |
| `crosstalk` | 55 (51 overlapped) | 16 | 9 | 30 |
| `crosstalk_voices_b` | 56 (46 overlapped) | 23 | 11 | 22 |

With talking over each other, 40–55 % of the utterances are left without a speaker and, of those
that get one, about two in three are right; the summary then names a speaker for few statements.
Whether the statements that did get a speaker name the right one was not scored. On real people
(`ami_crosstalk`) only the error rate is measured.

Reproduce:

```bash
D=<UDID>
xcrun devicectl device copy to --device $D --domain-type appDataContainer \
  --domain-identifier org.hearingsense.HearingSense --source <folder with the test files> \
  --destination Documents/diarization-test
xcrun devicectl device process launch --device $D --terminate-existing org.hearingsense.HearingSense \
  --hs-diarization-selftest --hs-test-mode locked --hs-test-allow model     # microphone off; phone unlocked
xcrun devicectl device copy from --device $D --domain-type appDataContainer \
  --domain-identifier org.hearingsense.HearingSense \
  --source Documents/hearing-sense-diarization-selftest.txt --destination selftest.txt
```

## Accuracy work after the first measurements (2026-12-16)

The same six recordings before and after each change. Mac and iPhone 17 give the same error rates
and counts (iPhone: Debug build, one run, microphone off); the iPhone times are in the last table.

### 1. Clustering

The clustering threshold made no consistent difference (0.2 to 0.6: the two real excerpts and
three of the four synthetic ones did not move; `turns_voices_b` jumped between 7.7 % and 36.5 %
without a direction). What decides the number of voices is the VBx warm start. `Fa` 0.07 (the
preset) to 0.15, now the default:

| Recording | Speakers found before | after | DER before | after |
|---|---|---|---|---|
| `ami_calm` | 1 of 3 | 2 of 3 | 16.5 % | 14.2 % |
| `ami_crosstalk` | 3 of 4 | 4 of 4 | 26.9 % | 24.8 % |
| `turns` | 2 of 3 | 2 of 3 | 35.5 % | 35.5 % |
| `turns_voices_b` | 3 of 3 | 3 of 3 | 9.1 % (10.3 % on the iPhone) | 12.5 % |
| `crosstalk` | 2 of 3 | 2 of 3 | 38.3 % | 38.3 % |
| `crosstalk_voices_b` | 2 of 3 | 2 of 3 | 35.8 % | 35.8 % |

Both real excerpts gain a speaker; one synthetic dialogue gets a little worse; three do not move
at any setting tried (`Fa` 0.03 to 0.5, `Fb` 0.4 to 3, threshold 0.2 to 0.6, step 0.1): the
embedding does not tell Samantha and Karen apart. `Fa` 0.5 found six voices where there were four.
The value is chosen on these six recordings, which is a small set to choose on.

### 2. Alignment word by word

The recognizer's word times (`SpeechTranscriber` runs) now travel with each utterance, times
only. Each word goes to the speaker who clearly talks through it; words said while two people talk
count for nobody; the utterance goes to the speaker with at least 70 % of the decided words and
40 % of the words in which anybody was heard. Without word times an utterance is judged as a
whole, as before. Utterances of the synthetic dialogues (with `Fa` 0.15):

| Recording | By sentence: right / wrong / no speaker | By word: right / wrong / no speaker |
|---|---|---|
| `turns` (43) | 29 / 14 / 0 | 29 / 14 / 0 |
| `turns_voices_b` (43) | 37 / 3 / 3 | 38 / 3 / 2 |
| `crosstalk` (55) | 16 / 9 / 30 | 22 / 12 / 21 |
| `crosstalk_voices_b` (56) | 23 / 11 / 22 | 26 / 13 / 17 |

With overlapping talk fewer utterances stay without a speaker (52 to 38 of 111) and the share of
right ones among those named stays the same (about two in three); most of the wrong ones are the
two voices the diarizer merges. The test scripts have line times only, so their word times are
the line's time shared out by word length; word times of the real recognizer have not been
measured (that needs recorded speech).

### 3. Recordings of real people

The self-test also takes recordings without reference turns: `<name>_<n>spk.wav` or `.m4a` (n
people, up to about five minutes) in `Documents/diarization-test`. It reports the voices found
against n, how long each talks and the overlap heard; nothing is transcribed. On the Mac:
`swift run -c release hs-diarize <file>`. Recordings stay out of Git.

### 4. Unclear voices

A speaker is named only under the rules above and those of `SpeakerEvidenceAttribution`. The key
points that get no speaker are now listed in "Who said what" under "Someone (voice not clear)"
(only beside at least one named statement).

### iPhone 17 after the changes

| Recording | Diarization + alignment | Request to saved summary | Statements with a speaker (before) |
|---|---|---|---|
| `turns` | 4.11 s | 21.2 s | 7 of 10 (7) |
| `turns_voices_b` | 4.35 s | 22.3 s | 3 of 10 (3) |
| `crosstalk` | 2.50 s | 22.6 s | 4 of 11 (1) |
| `crosstalk_voices_b` | 3.65 s | 20.4 s | 3 of 10 (3) |

Whether the named statements name the right voice is still not scored.

## Known limits

- In a three-minute window the pipeline tends to find fewer speakers than there are (a quiet
  participant with a few seconds of speech is merged into another voice).
- Two similar voices are merged whatever the clustering settings (two of the synthetic voices).
- Overlapping talk is where it is weakest; the alignment therefore leaves overlapped utterances
  without a speaker rather than guess, and the "Who said what" section gets shorter.
- The product looks back two minutes; the three-minute measurements use a longer buffer in the
  self-test.
- Speaker numbers are per conversation. A followed conversation keeps them across updates
  (`SpeakerContinuity`); two different summaries do not share them.
- The live summary screen and the Dynamic Island do not show speakers; the saved summary page does.
