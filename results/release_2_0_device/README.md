# Release 2.0 — device evidence of 2026-12-12/13

Everything here is from the **physical iPhone 17** (iPhone18,3, iOS 27.3) on USB to the Mac mini,
unless a line says **Mac** or **Simulator** (one section and one folder, both named so). The iPhone was driven by taps sent
over CoreDevice (coordinates, no element tree) and captured with
`xcrun devicectl device capture screenshot` (1206 × 2622 px). That capture puts the screen-sharing
mark into the Dynamic Island on some images; these are evidence, not store screenshots.

No audio, no transcript and no summary text is in this folder.

## What was verified

| What | Result | Build |
|---|---|---|
| First-launch guide on a fresh install (app deleted first), every screen | Walked from Welcome to "Listening" with a Live Activity; captures `onboarding/01`–`14` | Release |
| System questions | Microphone: asked on "Allow Microphone", allowed. Notifications: asked on the notifications screen, allowed. Speech: no system question (the app's own switch). Live Activities: no question during the guide | Release |
| No network before the user's tap | The "use wireless data?" question of this iPhone appears after "Download", not on Welcome (`onboarding/08`); before the fix it covered Welcome (`findings/`). With a debugger on the fixed build: 65 s after launch, 0 calls of `connect`, `connectx`, `getaddrinfo`, `sendto`, `necp_client_action`, `nw_path_monitor_start`, `nw_connection_start` | Release, Debug |
| Model download from huggingface.co over Wi-Fi | 3.06 GB in 101 pieces, about two minutes, 33–37 MB/s; every file matched its compiled-in SHA-256; installed; no piece folders left | Release |
| Pause and continue | Paused at 779.9 MB, 779.9 MB six seconds later, 804.2 MB three seconds after Continue (before the fix: 865.7 MB fell to 6.8 MB) | Release |
| Download in the background | The app was left while listening; the download finished and was installed; one notification "Summary model ready" (`onboarding/15`) | Release |
| Model in use without a relaunch | Settings > Summary Model: "Summaries Written By Qwen3.5-4B", "Downloaded and verified" (`onboarding/16`) | Release |
| Pieces at a time against speed | 2: 33.7 MB/s · 4: 37.1 and 33.3 · 8: 33.0 · all 101: 32.6 (45 s each from nothing, steady rate). No difference beyond run-to-run spread | Debug |
| Idle listening cost | CPU 2.7 % of one core, 26 MB, thermal state nominal, 0 dropped buffers over 50 s (classifier 2.1 % of audio time). The input was silent (see below), so this is the floor, not a figure for real sound | Debug |
| Package tests | 857 pass (**Mac**) | — |

Screen 06 was captured before its text gained the sentence about Apple's speech model.

## Simulator (added 2026-12-13, afternoon)

Not device evidence. Debug build, iOS 27.2: 11 UI tests pass in the iPhone 17 and in the
iPhone 18 Pro Max Simulator (expanded-island layout 7, summary navigation 4), and
`store_screenshots_simulator/` holds seven screenshots in each of the two sizes. The island
pictures come from the Debug demo scene and the summary pictures from invented sample data.

Added 2026-12-13, evening (**Simulator**, Debug, iOS 27.2): after the island redesign and the
new icon, the compact and expanded island of the same demo scene were captured again in both
Simulators as `06-…-new-design.png` and `07-…-new-design.png`. The island layout UI tests pass
7 of 7 in the iPhone 17 Simulator with the new design; package tests 857 pass (**Mac**). The new
design and icon were built and installed on the physical iPhone 17 (Debug); the iPhone was
locked at that point, and the check followed once the student had unlocked it:

**Physical iPhone 17, 2026-12-13 19:43–19:57 MST** (iOS 27.3, on USB, driven from the Mac;
screenshots looked at and not kept, except the one named below, because they show the student's
home screen and notifications):

- Debug build, demo scene `--hs-island-demo alarms` (synthetic events, microphone off). Expanded
  island: "Alarm" and then "Breaking glass" with "+1 more", solid Got It, Summary, two of three
  priority bars and the timer, all inside the island. Compact island: the six bars while
  listening, the warning's icon while a warning waits; its trailing side (priority bars) was
  covered by the screen-sharing mark of the remote control and was not seen. Lock Screen and
  Notification Center: icon, "Listening", "Hearing Sense", priority bars, timer, Got It.
- Defect found and fixed: on the dimmed Lock Screen the system replaces the timer with words, and
  "<1 minute" was cut to "<1 min…" by a 64 pt frame. The frame is 88 pt now and the text may
  shrink; seen in full on the iPhone after the fix.
- The system's question "Allow Live Activities from Hearing Sense?" is shown under the activity
  on the Lock Screen (the app was reinstalled on 2026-12-12). It was left unanswered for the
  student.
- Microphone, Debug build in device test mode (transcription and model inference prohibited,
  60 s session), started by a tap from the Mac in a quiet room, nothing played: **−120 dBFS**
  again, "iPhone Microphone (Built-in microphone)", 48 kHz, one channel. The check by hand with
  the cable unplugged is still open, and so is everything that needs sound.
- Release build 2.0.0 (1) with the new icon and island: started, "Listening" shown, stopped.
  `home-listening-release-with-capture-mark.png` (1206 × 2622) is that screen; it carries the
  screen-sharing mark and an alpha channel, so it is evidence and not a store picture.

Left on the iPhone: this Release build, listening off, the iPhone locked.

**Physical iPhone 17, by hand, reported by the student on 2026-12-15** (cable unplugged, no remote
control; Start and Summary tapped by the student; the build left on the iPhone above, unless it
was replaced since; the student's screenshot was looked at and is not kept): the microphone
delivered sound and a summary with key points was produced and saved. The speech was a real
person reading an essay over FaceTime, so none of its words and no summary text are recorded
here, and the screenshot is not a store picture.

- This settles the cause of the silence of 2026-12-12/13: sessions started under the Mac's
  remote control (screen-sharing mark) get digital silence; the same iPhone hears normally
  without it. Tests that need sound cannot be driven from the Mac through this route.
- First summary of spoken words on the release form of the app (item 2 of
  `docs/appstore/README.md`): **works**. Not measured: alert reliability, latency, locked or
  background inference, heat, battery.
- Defect seen in that summary: its last sentence commented on the transcript itself (a missing
  beginning, an unclear last line) instead of on what was said. Postprocessing is meant to drop
  such sentences.

## What could not be verified

**The microphone delivered digital silence in every session of this run.** The app was capturing
(48 kHz, one channel, engine running, permission granted, speech model "Available (on device)"),
and the level meter of the Debug build read −120 dBFS. Over four minutes with a chime and
synthetic speech from the Mac at full volume: 250 classifier windows, 0 candidates, 0 speech
windows, 0 utterances. A quiet room reads about −60 to −50 dBFS on this meter, so the samples were
zeros. The cause was not found. It is not this work's code: the committed build of November
(`957c492`, version 0.1.0, Debug), which alerted on real sound on this iPhone on 2026-11-08, was
installed and started the same way one minute after the current Debug build, in a silent room
with nothing played, and both read −120 dBFS (`findings/microphone-level-zero-head-0.1.0-debug.png`).
Every session was started by a tap sent from the Mac while the phone was under remote control
(the screen-sharing mark is in the Dynamic Island on these captures); that is the suspect. The check that settles it takes a minute by
hand: unplug the phone, start listening, speak, and look at Settings > Speech Data & Privacy >
"Held right now".

Because of this, nothing that needs sound was validated on 2026-12-13:

- a summary of spoken words with the downloaded model on the Release build;
- alert reliability and the replay of the group B scene for the `IslandPipeline` fix (decisions D1);
- summary inference with the iPhone locked or the app in the background (plan group E);
- `audio` alone against `audio` + `processing` (decisions D10);
- an interruption and the new resume rule (decisions D12);
- a long run for heat and memory under real sound (plan group F).

Battery drain cannot be measured while the iPhone is on USB power, whatever the microphone does.

The student asked for the playback from the Mac to stop at 00:38; nothing was played after that.

## State the iPhone was left in

Release build 2.0.0 (1) installed, guide completed, listening off, transcription switch on, Qwen
model installed (3.06 GB), wireless data for the app set to "WLAN Only", notifications allowed.
The Debug build's device test mode is stored as "locked". The saved summaries of November were
copied to `data/device-backups/2026-12-12/` before the app was first deleted (not in Git) and were
not put back.
