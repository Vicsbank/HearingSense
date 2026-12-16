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

See the end of this file; filled in from `Documents/hearing-sense-diarization-selftest.txt`.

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

## Known limits

- In a three-minute window the pipeline tends to find fewer speakers than there are (a quiet
  participant with a few seconds of speech is merged into another voice).
- Overlapping talk is where it is weakest; the alignment therefore leaves overlapped utterances
  without a speaker rather than guess, and the "Who said what" section gets shorter.
- The product looks back two minutes; the three-minute measurements use a longer buffer in the
  self-test.
- Speaker numbers are per conversation. A followed conversation keeps them across updates
  (`SpeakerContinuity`); two different summaries do not share them.
- The live summary screen and the Dynamic Island do not show speakers; the saved summary page does.
