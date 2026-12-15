# `processing` background mode — A1/A2 comparison, 2026-12-15

**Physical iPhone 17** (iPhone18,3, iOS 27.3), on USB power, driven from the Mac. Settles decision
D10 (`docs/decisions.md`). Metadata only: transcription was locked off and no model ran; no audio,
transcript or summary is in this folder. No sound was played; the microphone heard the room.

## Builds

One Debug build of `79a19c1` plus the uncommitted App Store work of this day (Settings links,
acknowledgements). A2 is that build as built (`UIBackgroundModes` = `audio`, `processing`). A1 is
the same bundle with `processing` and `BGTaskSchedulerPermittedIdentifiers` deleted from its
Info.plist and re-signed with the same identity and entitlements, so the two differ only in those
keys.

## Procedure (each run)

1. `devicectl device process launch --terminate-existing … --hs-export-diagnostics
   --hs-transcription-off --hs-test-allow microphone --hs-test-session-limit 300`.
2. Start Listening tapped through WebDriverAgent (a person's start: the test mode gives synthetic
   audio to automatic starts). Orange microphone indicator seen.
3. Home button → background; about 60 s later the side button → locked; about 60 s later the app
   brought back to the foreground; the export copied with `devicectl device copy from`.

Times in the files are UTC.

## Results

| | A1 `audio` | A2 `audio` + `processing` |
|---|---|---|
| File | `a1_audio_only.txt` | `a2_audio_processing.txt` |
| Foreground | ~1.3 windows/s, 0 failures | the same |
| Background and locked | 164 s (22:41:04–22:43:48): windows 35 → 39, then none; 7 analyzer segments failed | 139 s (22:44:35–22:46:54): windows 10 → 195, ~1.33/s; 1 segment, 0 failures |
| Back in the foreground | 30 more failures (37 in all) before windows resumed | nothing to recover |
| Microphone | capture on, audio session active throughout | the same; speech-activity windows counted, so the microphone delivered real room sound |

A1 reproduces the 2026-10-10 result of the iPhone 18 Pro on iOS 27.2: Apple's sound classifier
stops in the background with `audio` alone and runs with `processing` declared. One run each.

## Decision

`processing` stays. The permitted identifier was renamed from `…experiment.processing` to
`org.hearingsense.HearingSense.listening`; no `BGProcessingTask` is registered (unchanged). The
App Review notes explain the mode with these numbers.

## Side finding

The microphone delivered sound in a session started by a tap sent through WebDriverAgent. The
silence of 2026-12-12/13 (decisions B4) was seen with CoreDevice HID taps and screen capture, not
with WebDriverAgent.
