# Window 10 — Alert reliability, acknowledgement and the remaining device validation

Written 2026-11-08 on `main` (after `b2fd00f`). Window 10 takes the product that Window 9 left
installed on the student's iPhone 17 (iPhone18,3, iOS 27.3) and answers what Windows 5–9 left open: whether the
alerts for the highest-priority sounds are reliable on real sound, whether the new
acknowledgement rule behaves on the device, where the errors of a requested summary come from,
and what the app costs in battery and heat. **Nothing in groups A–F may run until the student
authorizes its scope.** The Mac part (group M) needs one download approval.

## 1. Done so far in Window 10 (2026-11-08)

| What | Evidence | Where |
|---|---|---|
| Sound → island latency and a summary request on the iPhone, 12 ESC-50 clips, synthetic dialog | **physical iPhone**, Debug `a54eb52`, metadata only | `results/window10_device_check/README.md` |
| Independent analysis of the same export: alerts 5 of 10 alert-worthy clips, 0 false alerts, latency median 1.82 s; a lingering siren swallowed a car-horn alert | **physical iPhone** export, scored on the Mac | `docs/testing/ALERT_TEST_ANALYSIS_2026-11-08.md`, `results/alert_test_2026-11-08/` |
| `IslandPipeline` fix: an active high-priority episode goes in front of a resolved one; a request whose episode is not in front waits and is sent when it gets there, or is counted as "lost behind another episode" | **Mac** (two new tests; scripted scenes 57 runs, 0 violations) | `b2fd00f`, `IslandPipelineTests` |
| Acoustic warnings stay on the island until "Got It" or opening the app (`IslandPolicy.alertsStayUntilAcknowledged`, student decision) | **Mac** only (tests, Simulator build) | `b2fd00f` |
| Shorter classifier hop (0.375 s) checked offline: 0.375 s faster, false events ×3; not adopted | **Mac**, forward-only | `results/window10_device_check/offline_overlap/` |
| Tooling for the expanded alert test: clip selection, timed playback with onset measurement, scoring with a per-class table; `hs-sound-eval clips` for the same clips offline | **Mac** (checked on synthetic files and on the 2026-11-08 export, which it reproduces: 5/10, 6/10, 1.82 s, 0 false) | `tools/alert_test/`, `tools/analyze_alert_test.py`, `SoundEvaluationTool` |
| Group M run on all 2 000 ESC-50 clips (download approved 2026-11-08, sha256 matches the Window 4 record): siren 40/40, knock 40/40, alarm 35/40, horn 28/40, glass 28/40 confirm their kind; 62 alert-worthy confirmations on 1 800 negatives, mostly "Door or knock" from footsteps/creaks/clapping and "Horn" from cows/aircraft/trains | **Mac**, forward-only | `results/window10_alerts/README.md` |

Neither the pipeline fix nor the acknowledgement rule has run on the iPhone.

## 2. Rules for every step

The rules of `docs/testing/WINDOW8_DEVICE_TEST_PLAN.md` apply unchanged: one authorized scope at
a time; manual steps one per message; every microphone run has a time limit and starts with
transcription off unless the group says otherwise; speech is macOS `say` only, never a real
conversation; evidence is metadata (diagnostics export, island strip captures with the full
image deleted at once); saved test summaries are deleted at the end; what the student did not
watch is **Not verified**. Results go to `docs/testing/WINDOW10_DEVICE_RESULTS.md` with the three
columns *measured by the app*, *seen in a capture*, *seen by the student*, never merged.

## 3. Scopes

| | Scope |
|---|---|
| Q1 | Download ESC-50 to `data/esc50/ESC-50-master/` (the layout the Window 4 benchmark tools use) (archive 646 MB, 846 MB unpacked; `docs/research/AUDIO_MODEL_COMPARISON.md`); the Mac run of group M (about 2.5 h of audio, a few minutes of CPU at the measured 90× real time, forward-only) |
| Q2 | iPhone over USB with the microphone off: build, sign, install the current `main` Debug build, launch, read the app's files, terminate |
| Q3 | Microphone for sound classification, transcription off, automatic time limit |
| Q4 | Test clips from the Mac's speakers (75 %), the student in the room |
| Q5 | Transcription of synthetic speech (`say`) and one summary per run |
| Q6 | Steps the student watches (island state, Lock Screen, screen wake, sound) |
| Q7 | Long runs: 30 minutes locked, on and off the charger |

Order: M → A → B → C → D → E → F. A, B and C fit in one session of about 30 minutes.

## 4. Groups

### M. Offline ceiling on the Mac — Q1

```bash
cd packages/HearingSenseKit && swift run -c release hs-sound-eval clips --dir ../../data/esc50/ESC-50-master/audio --out ../../results/window10_alerts/esc50_offline
```

All 2 000 clips through the production pipeline (Apple classifier, `DetectionPolicy.standard`,
1.5 s window, 50 % overlap, one window of silence appended). The report gives, per alert class
(siren, car_horn, clock_alarm, glass_breaking, door_wood_knock: 40 clips each), how many clips
confirm the expected kind and the median time to confirm, and on the 45 negative classes every
confirmed alert-worthy kind (siren, vehicle_horn, alarm, glass_breaking, door) with its label.

| | Question | Feeds |
|---|---|---|
| M1 | Per-class recall of the expected kind, with the 95 % interval | The ceiling for group A: a device miss of a clip that also misses offline is the classifier, not the loudspeaker path |
| M2 | Which labels the missed car horns get (2026-11-08: `mechanical_fan` 0.54) | Whether a `vehicle_horn` rule change is worth testing; nothing is retuned without a held-out check |
| M3 | Alert-worthy confirmations per hour on the negatives, by label | Expected false-alert rate on everyday sounds |

Only inference; no training. A threshold change, if any, is proposed to the student with the
offline before/after and is then tested on the device, not adopted from the offline numbers.

**Results, 2026-11-08 (Mac):** `results/window10_alerts/README.md`. M1: siren and knock 40/40,
alarm 35/40 (CI 0.74–0.95), car horn and glass 28/40 each (CI 0.55–0.82); median time to confirm
1.5 s (the first window) for every class. M2: 10 of the 12 missed horns give **no event at all**,
so no threshold change can recover them; the device miss of `1-17124` on 2026-11-08 is of this
kind. Glass misses are mostly `glass_clink` and `wood_cracking` (3 and 2). M3: 62 alert-worthy
confirmations on 1 800 negatives (24.8 per hour of dense event audio): "Door or knock" 26 (footsteps,
door creaks, clapping, typing), "Horn" 25 (train whistles and horns 11, cows 5, aircraft 5), siren 9
(cows 4, wind 3, vacuum 2). Nothing was retuned. Question for the student before any change:
whether `door_knock` should stay *high* in Balanced mode (it is the largest false-alert source and
the one kind that is 40/40 on real knocks), to be decided after group A shows what the room does.

### A. Expanded real-sound alert test — Q2 + Q3 + Q4 + Q6

The "next test" of the 2026-11-08 analysis. 35 clips: 5 per alert class from five different
source recordings, and 10 negatives (rain, keyboard, footsteps, sneeze, door creak, crying,
dog, cat, washing machine, vacuum cleaner), interleaved so neighbours never share a class,
25 s apart (an episode of one clip has expired before the next; the 2026-11-08 run used 20 s and
lost an alert to a lingering siren). About 15 minutes.

Preparation, once:

```bash
python3 -I tools/alert_test/select_clips.py --esc50 data/esc50/ESC-50-master --out tools/alert_test/clips_window10.tsv
```

Device state: Debug build of the current `main`; iPhone unlocked, **Auto-Lock set to Never by
the student** for the run; Settings in front; phone on the desk next to the Mac as on 2026-11-08;
Attention mode Balanced; launch arguments
`--hs-transcription-off --hs-autostart --hs-export-diagnostics --hs-autostop-after 1000`.

```bash
python3 -I tools/alert_test/play_clips.py --manifest tools/alert_test/clips_window10.tsv --audio data/esc50/ESC-50-master/audio --gap 25 --log results/window10_alerts/run1/playback.log
```

Afterwards the diagnostics export is copied next to the log and scored:

```bash
python3 -I tools/analyze_alert_test.py results/window10_alerts/run1/playback.log results/window10_alerts/run1/diagnostics.txt --tsv results/window10_alerts/run1/per_clip.tsv
```

| | Check | Pass when | Evidence |
|---|---|---|---|
| A1 | Negatives | 0 expansion requests on the 10 negatives and 0 outside every clip window | analyzer: "Negative clips … alerts on them 0" |
| A2 | Per class, alerts of 5 | Reported with the interval; no pass mark. The 2026-11-08 run had siren 2/2, knock 1/2, alarm 1/2, glass 1/2, horn 0/2 | analyzer per-class table |
| A3 | Right kind recognized but no request | 0 ("no request" column); any case is examined against the event log | analyzer |
| A4 | Latency | Median and range per class; compared with 2026-11-08 (median 1.82 s) | analyzer |
| A5 | iOS visibly expands the island | Strip captures at each request, or the student's count | captures, student |
| A6 | Time limit | `last end: time_limit` after 1000 s | export header |
| A7 | Classifier health | `classifierFailures=0`, `dropped=0` | heartbeats |

Misses are compared with group M (offline: 19 of the 25 alert-worthy clips confirm; the six expected
misses are listed in `results/window10_alerts/README.md`): a clip missed on the Mac too is a classifier miss; a clip
confirmed offline but missed on the device is the loudspeaker path (room, volume, phone
microphone) and is replayed once at the end of the run.

**Results, 2026-11-08 evening (physical iPhone `iPhone18,3`, iOS 27.3; details in
`results/window10_alerts/README.md`, runs 1 and 2).** Run 1 was half lost: the iPhone locked after
5 minutes despite the Auto-Lock setting and 14 requests became silent updates; the app's 300-line
event log also overflowed. Run 2 (Auto-Lock re-checked, export snapshotted every 60 s) is valid:
A1 **pass** (0 alerts on the 10 negatives), but 2 "Door or knock" requests between clips from room
door sounds; A2 alerts on 14 of 25 (siren 5/5, horn 3/5, alarm 3/5, knock 2/5, glass 1/5); A3 two
knocks without a request, one withheld as weak evidence (by design), one absorbed into a still-open
knock episode that had alerted 30 s earlier; A4 latency median 1.56 s (0.68–5.20); A5 not captured;
A6 and A7 **pass** (time limit at 1000 s, 1 332 windows, 0 failures). Two siren clips were first
requested as Horn, then as Siren. Device misses match the offline misses except horn `2-100648`
(offline 1.00, device nothing) and glass `1-20133` (offline 0.75, device coin_dropping twice).

### B. The lead fix on the device — Q3 + Q4 (+ Q6)

Reproduces the loss of 2026-11-08: siren `1-54084-A-42` (urgent), then car horn `1-19026-A-43`
13 s later while the siren episode still lingers, then 25 s quiet; three times.

| | Pass when | Evidence |
|---|---|---|
| B1 | The horn's request is sent at its confirmation (within about 0.6 s of onset as before), not at the siren's expiry | event log: "prominent presentation requested for “Horn”" right after "Event confirmed: Horn" |
| B2 | "lost behind another episode" stays 0 | Live Activity report line |
| B3 | The island shows the horn warning while the siren's warning waits (student) | capture, student |

**Results, 2026-11-08 evening (physical iPhone):** B1 **pass** in rounds 1 and 2: the horn's request
was sent at its confirmation (1.0 s and 0.5 s after onset) while the ended siren still lingered, the
case the morning run lost. B2: one request lost, by the intended rule (a foghorn mis-reading of the
siren's tail behind the still-active siren). Round 3 found a new gap: the real horn joined that
foghorn episode, already marked as alerted, and got no request (`results/window10_alerts/README.md`,
finding 3; candidate `IslandPipeline` fix noted there). B3 not captured.

### C. Acknowledgement on the device — Q3 + Q4 + Q6

New in `b2fd00f`; nothing of it has run on the iPhone. One alarm clip (`1-13613-A-37`, recognized
on 2026-11-08) per step unless stated; Settings in front; "Prominent alerts" on.

| | Step | Pass when | Evidence |
|---|---|---|---|
| C1 | Alarm plays and ends; wait 60 s | The warning icon with the priority mark stays on the island after the sound ended (it would have left at its expiry before) | heartbeat `island=…`, "Warnings kept until acknowledged 1"; student |
| C2 | Touch and hold the island; press **Got It** | Warning leaves at once; the expanded view had Got It and Summary, no Continue | "acknowledgements 1 clearing 1 warning(s)"; capture |
| C3 | Alarm again; open the app from the island | Warning leaves when the app opens (opening counts as acknowledging) | "acknowledgements 2 clearing 1" |
| C4 | Alarm, then lock the iPhone; Got It on the Lock Screen | Lock Screen shows the warning and Got It; pressing it clears the warning; no speech text anywhere | student; capture of the Lock Screen activity (generic content only) |
| C5 | Alarm, then glass (`1-84536-A-39`) 15 s later, both end; Got It once | Both warnings leave with one Got It; the newer one was in front | "clearing 2 warning(s)" |
| C6 | Alarm waits; a summary is requested with transcription off (C3 of the Window 8 plan) | Island shows the "cannot recover past speech" notice and keeps the warning afterwards; Got It still offered | event log, capture |
| C7 | Alarm waits; stop listening with the Action Button | Activity ends; nothing is left waiting | "ended" |
| C8 | Alarm waits; the warning is still there 10 minutes later while ordinary sounds come and go | It is still there (student); ambient icons did not replace it | heartbeats, student |

Decision the results feed: whether "stays until acknowledged" is right for *high* as well as
*urgent* warnings, or whether high warnings (knock, horn) should expire as before.

**Results, 2026-11-08 23:16 to 2026-11-09 01:28 MST (physical iPhone 17 `iPhone18,3`, iOS 27.3,
Debug `f013d0c`; details in `results/window10_alerts/README.md`, runC).** Alarm clip
`4-151242-A-37` (the planned `1-13613-A-37` was swapped for one that confirms offline). C1 **pass**:
the Alarm warning held the island (`island=attention`, "[until acknowledged]") for 5 minutes after
the sound ended. C2 **pass**: Got It on the expanded island cleared it at once (the view offered Got
It and Summary, no Continue). C3 **pass** on a second launch: opening the app from the island
cleared the waiting warning ("acknowledgements 1 clearing 1"). C4 **pass** with a caveat: the
warning survived the lock, the Lock Screen activity showed it with Got It, and the press cleared
it; the export shows Face ID had made protected data available 5 s before the press, so Got It on a
truly locked device (no Face ID) is not covered. C5 **pass**: alarm then glass 15 s later, both
waiting, "Breaking glass +1 more" in front, one Got It cleared both (cumulative counter
"acknowledgements 3 clearing 4"). C6 observed in the C1 launch: Summarize with transcription off
showed the notice and the warning stayed. C8 **pass** on the metadata (13:54 MST launch, 900 s limit): the alarm's
warning stayed on the island 14 min 31 s until the time limit ended the session, through 12 ordinary clips every
45 s (20 ambient-icon changes, no island update); the student was not at the phone to look. A misrecognized
"Phone ringing" [normal] behind the waiting alarm was counted as kept but never shown (observation, `runC/`).
C7 **pass for the intent** (14:49 MST): the Action Button's intent "Toggle Hearing Sense" was run as an App
Shortcut from Spotlight while the alarm's warning waited and the app was in the background; listening stopped,
the Live Activity ended, nothing was left waiting (`runC/c7_final_diagnostics.txt`, UI test
`ActionButtonIntentDeviceCheck`). The hardware button itself was not pressed. Defect found by the student at C5: in
the expanded island with two warnings waiting, the bottom of Got It and Summary was cut off by the
island's edge (layout, not behaviour). Reproduced on the iPhone 17 Simulator and fixed in the working
tree with a UI test that measures the controls' frames at the default and the largest text sizes
(`results/window10_alerts/README.md`, `island_layout/`); the same test then passed on the iPhone 17 itself at 13:39 MST with identical frames (`island_layout/device_*`). **That pass was not a valid check:** frames do not show clipping, and the student still saw the buttons cut off on the iPhone. Cause: the system clips the expanded content 13 pt inside the island's edge. Second fix (controls and text padded into that mask, in every expanded state) checked on screenshot pixels, 7 of 7 states on the Simulator (default and xLarge text) and on the iPhone 17 at 19:02 MST (default text; `island_layout/device_mask_fix_*`). Also seen: a 5-second
audio interruption at 01:21:02 ("default" reason) from which listening resumed by itself.

### D. Where the summary errors come from — Q5 (Mac first)

The 2026-11-08 summary of a synthetic school-logistics dialog had two wrong items ("free tape",
"meal trip" for "field trip") and omitted one detail; whether speech recognition or the model
caused them is unknown because transcripts are never exported. The attribution is done on the
Mac with a new synthetic dialog of the same shape (15 lines, two `say` voices, fictional):

| | Step | Output |
|---|---|---|
| D1 | `say` the dialog to an audio file; the Mac recognizer on that file (`hs-speech-eval transcribe` reads LibriSpeech only today and needs a `--file` option: Mac work, no approval needed) | Word error rate against the script; the list of recognition errors (synthetic text) |
| D2 | The recap engine on (a) the script and (b) the recognized transcript, with the Mac Qwen runtime and the Window 9 postprocessing | Facts right/wrong/omitted for each; an error present only in (b) is recognition, present in (a) is the model |
| D3 | The same dialog played to the iPhone (Q3 + Q5), one summary | Facts right/wrong/omitted from the saved summary, compared with D2 |

Nothing of the 2026-11-08 phone transcript is read; the one synthetic summary in History from
that day is deleted with the student's agreement.

### E. Summary inference while locked or in the background — Q3 + Q5 + Q6

Window 9 never ran Metal inference with the iPhone locked or the app in the background.

| | Step | Pass when | Evidence |
|---|---|---|---|
| E1 | Settings in front; dialog plays; Summary from the island | Summary completes with the app in the background (the 2026-11-08 request may already show this; the export is reread for `app=` during `conversation=summarizing`) | heartbeats |
| E2 | Summary requested, then the iPhone is locked within 2 s | Request completes while locked (`conversation=summaryAvailable` with `lock=locked`) or is paused and completes at unlock; the Lock Screen never shows the text | heartbeats; student |
| E3 | Continue running, then lock | Captions stop on the Lock Screen; the summary is extended after unlock or the run ends cleanly | heartbeats, History |
| E4 | Memory | `mem=` peak during E1–E3 against the 2.5 GB seen on 2026-11-08; no jetsam | heartbeats; device logs if the process ends |

### F. Battery and heat — Q3 + Q7

The Window 8 plan's K1–K3, not yet run anywhere.

| | Run | Recorded |
|---|---|---|
| F1 | 30 minutes listening, locked, off the charger, transcription off | Battery percent first and last heartbeat, thermal state, CPU and memory every 5 s |
| F2 | 30 minutes with the app not running | Baseline drain |
| F3 | 30 minutes with transcription on, the dialog every 10 minutes, three summaries | The same, plus memory and thermal state around each summary |

One run each is a first number, not a rate.

## 5. What this plan cannot show

- That iOS expands the island or lights the screen in general: only what it did in these runs.
- Detection rates of anything but ESC-50 recordings through a laptop loudspeaker in one room.
- Anything about real conversations, or about days of use.
