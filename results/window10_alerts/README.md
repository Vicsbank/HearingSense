# Window 10 alert evidence

## `esc50_offline/` — group M, Mac, 2026-11-08

Evidence: **Mac** (M1 Max, macOS 27.2 build 26B123), forward-only, `hs-sound-eval clips --dir
data/esc50/ESC-50-master/audio`: all 2 000 ESC-50 clips (2.78 h) through the production pipeline
(Apple Sound Analysis, `DetectionPolicy.standard`, 1.5 s window, 50 % overlap, 1.5 s of silence
appended). 103 s wall, 0 failures. ESC-50 archive sha256 `805afc618aff…` (the one recorded in
`docs/research/AUDIO_MODEL_COMPARISON.md`; `data/downloads/CHECKSUMS.json`). Files:
`clips_summary.json` (per class), `clips.jsonl` (per clip, events), `../esc50_offline_report.txt`.

### Alert classes: clips whose expected kind is confirmed

| ESC-50 class | expected kind | confirmed | 95 % CI | time to confirm median / p90 | misses were |
|---|---|---|---|---|---|
| siren | siren | 40/40 | 0.91–1.00 | 1.50 / 2.25 s | — |
| door_wood_knock | door ("Door or knock") | 40/40 | 0.91–1.00 | 1.50 / 1.50 s | — |
| clock_alarm | alarm | 35/40 | 0.74–0.95 | 1.50 / 2.25 s | 2 no event; telephone ×2, door_bell ×1 |
| car_horn | vehicle_horn | 28/40 | 0.55–0.82 | 1.50 / 2.25 s | **10 no event at all**; music, engine, speech ×1 each |
| glass_breaking | glass_breaking | 28/40 | 0.55–0.82 | 1.50 / 1.50 s | 6 no event; glass_clink ×3, wood_cracking ×2, others ×1 |

Time to confirm is measured from the start of the file (ESC-50 clips mostly start at the sound);
1.50 s is the first window.

### Negative classes (45 × 40 = 1 800 clips, 2.50 h): alert-worthy kinds confirmed

62 confirmations on 62 clips (3.4 % of clips; 24.8 per hour of dense event audio, not an
everyday rate). By kind: door 26, vehicle_horn 25, siren 9, alarm 1, glass_breaking 1. By source:

| negative class | confirmed as |
|---|---|
| train | train_whistle ×7, train_horn ×4 (real horns: arguably correct) |
| door_wood_creaks | knock ×6, air_horn ×2, foghorn ×1 |
| cow | foghorn ×5, civil_defense_siren ×4 |
| footsteps | knock ×6 |
| clapping | tap ×5 |
| airplane | foghorn ×4 |
| wind | civil_defense_siren ×3 |
| keyboard_typing, fireworks | knock ×2 each |
| vacuum_cleaner | emergency_vehicle ×2 |
| one each | drinking_sipping, crying_baby, hand_saw, mouse_click, clock_tick → knock; crickets → smoke_detector; helicopter, insects → foghorn; pouring_water → glass_breaking |

In Balanced mode `door_knock`, `vehicle_horn` and `alarm` are high priority and `siren` urgent, so
each of these confirmations would have requested a prominent presentation on the device (the
attention engine's cooldowns aside). The largest false-alert source is **"Door or knock" from
footsteps, door creaks, clapping and typing** (26 of 62), then **"Horn" from cows, aircraft and
trains** (25). No threshold was changed; a change needs the student's decision and a device test.

### The 35 clips of `tools/alert_test/clips_window10.tsv` (group A)

19 of 25 alert-worthy clips confirm their kind offline (`tools/alert_test/offline_lookup.py`).
Expected offline misses: glass 3-203371 (wood_cracking), 4-204115 and 2-106881; alarm 3-117793 and
2-102435 (no event); car horn **1-17124** (no event: the 2026-11-08 device miss of this clip was
the classifier, not the loudspeaker). Glass **1-20133**, missed on the device on 2026-10-11 and
2026-11-08, confirms offline (0.75): that miss is the loudspeaker path. Alarm 1-13613 confirms as
Alarm at 3.0 s after Phone ringing, as on the device. One negative, crying_baby 1-187207, gets a
`door/knock` 0.75 at 5.25 s (in the appended silence): a possible false alert in group A.

## `run1/` — group A, first attempt, 2026-11-08 21:46–22:03 MST (physical iPhone)

Evidence: **physical iPhone** (`iPhone18,3` per the app's own header and `devicectl` "iPhone 17",
iOS 27.3 build 24C5037i; the Window 9 documents name an iPhone 18 Pro `iPhone19,2`), Debug build of
`f013d0c`, launch arguments `--hs-transcription-off --hs-autostart --hs-export-diagnostics
--hs-autostop-after 1000`, Settings in front, Mac speakers 75 %, 35 clips of
`tools/alert_test/clips_window10.tsv` 25 s apart. Files: `playback.log`, `diagnostics.txt` (final
export, after the time limit), `diagnostics_interim.txt`, `snapshots/`, `per_clip.tsv`, `session.log`.

**Partially valid.** The iPhone locked at 04:51:37 UTC (launch + 5:03; "Lock signal: protected
data will become unavailable"), although the student had set Auto-Lock to Never: from clip 14 on,
every request became a silent update (`device_locked` 14). Alert results therefore cover clips 1–13
only; detection results cover all clips except 2 and 3 (knock `5-218980`, dog `1-100032`), whose
events fell out of the app's 300-line event log before the first snapshot after them. Lessons for
run 2: snapshot the export every 60 s (`tools/alert_test/snapshot_diagnostics.sh`) and verify the
lock state in the first heartbeats.

What the valid part shows (metadata; iOS's visible expansion not captured):

- Microphone stopped by the app's time limit at 1000 s; 1 332 classifier windows, 0 failures,
  0 dropped buffers; memory 27 MB; thermal nominal.
- Requests sent to iOS 8 (7 inside scored clip windows, 1 in the unlogged first 90 s); 0 requests
  outside clip windows; 0 on the 10 negatives (3 negatives fell in the locked part).
- Clips 1–13: siren 2/2 alerts (0.73 s, 1.86 s; `4-102871` was first confirmed as Horn 0.72 and
  requested as Horn, then as Siren), alarm 1/1 (0.87 s), knock 2/2 (0.92, 1.10 s), horn 1/1 (0.60 s),
  glass 1/3 (1.01 s; `3-203371` → coin_dropping as offline wood_cracking, `4-204115` → coin_dropping).
  Alert latency median 0.92 s (n = 7), faster than the 1.82 s of 2026-11-08.
- Locked part (detection only): right kind confirmed for alarm 3/4, horn 3/4 (`1-17124` again
  nothing of a horn: Phone ringing 0.58), knock 2/2, siren 3/3, glass 0/2 (`1-20133` → coin_dropping
  0.94 at 1.5 s, where offline it was glass_breaking 0.75: loudspeaker path, as suspected); negatives
  cat, typing, crying recognized as themselves, washing machine as Phone ringing (normal priority,
  no request), sneeze as Speech.
- "lost behind another episode 1": in the unlogged first 90 s, so the episode is unknown; the
  horn/siren pair of clip 4 (`Horn` A5 then `Siren` A6) is the likely place.
- 40 warnings held for acknowledgement, 0 acknowledgements (group C not run).

## `run2/` — group A, valid run, 2026-11-08 22:47–23:04 MST (physical iPhone)

Same setup as run 1 (`iPhone18,3`, iOS 27.3, Debug `f013d0c`, Settings in front, Mac speakers
75 %, 35 clips 25 s apart, `--hs-autostop-after 1000`); the student had re-checked Auto-Lock =
Never. The export was copied every 60 s (`snapshots/`, 15 of this launch; the first snapshot was of
the previous launch and is ignored by the analyzer) and merged with the final file: 343 event lines,
nothing lost. Files: `playback.log`, `diagnostics.txt`, `snapshots/`, `per_clip.tsv`, `session.log`.

**Run health.** Unlocked for the whole run (lock estimate unlocked in every heartbeat). The app's
time limit stopped the microphone at 1000 s (06:04:14 UTC); 1 332 classifier windows, 0 failures,
0 dropped buffers; memory 24–26 MB; thermal nominal; battery 80 % charging. Live Activity: 42
updates in 850 s (174 per hour), update call mean 4.6 ms, max 16.9 ms.

**Alerts (requests handed to iOS with a prominent presentation; whether iOS expanded the island
was not captured).** 18 requests sent, 0 silent, 0 rate-limited, 1 lost behind another episode.

| class | right kind | alert | latency s (median; range) | notes |
|---|---|---|---|---|
| siren | 5/5 | **5/5** | 1.91; 1.53–5.20 | `4-102871` and `3-51376` were first confirmed as Horn (requests at 0.4 s and 1.7 s), then as Siren |
| door_wood_knock | 4/5 | **2/5** | 1.42; 1.10–1.73 | `5-218980` knock 0.49, weak evidence: request withheld as unverified (by design); `4-182034` knock 0.88 joined the still-open episode of a room knock 30 s earlier (`repeated_event`, `continuation_of_recent`), which had already alerted: no second request; `2-114254` → drawer_open_close |
| car_horn | 3/5 | **3/5** | 0.81; 0.68–1.35 | `1-17124` → Phone ringing 0.90 (offline: nothing); `2-100648` nothing (offline: car_horn 1.00) |
| clock_alarm | 3/5 | **3/5** | 1.70; 1.35–2.79 | `3-117793` → Insect (offline: nothing); `1-13613` → Phone ringing only this time (run 1 and offline: Alarm after Phone ringing) |
| glass_breaking | 1/5 | **1/5** | 1.06 | `5-221528` only; `3-203371`, `2-106881`, `1-20133` → coin_dropping; `4-204115` → snoring. Offline: `5-221528` and `1-20133` confirm, the other three do not |

Totals: alerts on **14 of 25** alert-worthy clips (run of 2026-11-08 morning: 5 of 10), right kind
recognized 16 of 25; alert latency median **1.56 s** (n = 14; morning 1.82 s). Negatives: **0 alerts
on the 10 negative clips**; dog, cat, typing, door creak (as "Door", ambient) recognized as
themselves; washing machine and footsteps as Phone ringing (normal priority, no request), sneeze
as Typing or writing, rain as Speech, vacuum as blender, crying as Laughter.

**Requests outside every clip window: 2**, both "Door or knock" (05:51:27 knock 0.94 after a
`door_sliding` 0.94; 05:56:44 knock 0.56 together with a `door_slam` 1.00), between clips. Room
door sounds; what happened in the room was not recorded (student). Consistent with the offline
finding that "Door or knock" is the largest false-alert source.

**Pipeline fix (`b2fd00f`) on the device.** The one request "lost behind another episode" is
A105 Horn (high) at 06:02:00.8, a mis-reading of siren `3-51376` confirmed 4.5 s after that Siren
(urgent) while the siren was still active: the horn waited behind an *active* urgent episode and
ended first. That is the intended rule; the 2026-11-08 morning loss (horn behind an *ended* siren)
did not recur here, and group B tests it directly.

**Acknowledgement rule on the device.** 28 warnings held for acknowledgement, 0 acknowledgements
(nobody touched the island; group C). The Live Activity report's "showing" line held the latest
urgent Siren "[until acknowledged]" at the end of the run.

## `runB/` — group B, the lead fix on the device, 2026-11-08 23:05 MST (physical iPhone)

Siren `1-54084-A-42` then car horn `1-19026-A-43` 13 s later, three rounds 25 s apart;
`--hs-autostop-after 160`; otherwise as run 2. 6 requests sent, 0 silent, 1 lost behind another
episode; microphone stopped by the time limit; 0 classifier failures.

| round | siren | horn (13 s later) | result |
|---|---|---|---|
| 1 | Horn/foghorn 0.90 at +0.5 s (request), Siren 0.98 at +1.3 s (request); ended +8.0 s, lingering | car_horn 0.98 at +1.0 s → **request sent at once** while the ended siren still lingered | **B1 pass** (the morning's lost case) |
| 2 | Siren 0.90 at +0.8 s (request); ended +10.5 s | car_horn 0.98 at +0.5 s → **request sent at once** | **B1 pass** |
| 3 | Siren 0.99 at +1.0 s (request); the siren's tail was also confirmed as Horn/foghorn 0.92 at +5.5 s while the siren was still active → its request waited, the foghorn episode ended first: **lost behind another episode 1** (B2, the intended rule) | car_horn 0.99 at +0.8 s **joined the still-open foghorn episode** (`repeated_event`, `continuation_of_recent`): that episode was marked as alerted when its request was first made, so **no request** | **new finding** |

Finding 3 (device, reproducible from this log): when an episode's expansion request is dropped
because the episode ended while waiting behind an active higher-priority episode, the episode
keeps its "alerted" mark; if the attention engine then continues the same episode (a repeat of the
sound within its rejoin window), the pipeline makes no new request. A real car horn 8 s after a
siren therefore got no alert because the siren's tail had been misread as a foghorn. Candidate fix
in `IslandPipeline`: clear the episode's alerted priority when its pending request is lost, so a
later active update may request again (Mac change with a test; not done in this session).

B3 (the island visibly showing the horn warning while the siren's warning waits) was not captured.

## `runC/` — group C, acknowledgement on the device, 2026-11-08 23:09 to 2026-11-09 14:51 MST (physical iPhone 17)

Debug `f013d0c` on `iPhone18,3`, iOS 27.3 (the C8 and C7 launches: the Debug build of `b6b535f` or `48b19f6` plus the working tree's island changes); `--hs-transcription-off --hs-autostart --hs-export-diagnostics`;
Settings in front; Auto-Lock Never. Alarm clip `4-151242-A-37` (confirms offline; the planned
`1-13613-A-37` was swapped for it), glass `1-84536-A-39`. Each step needs the student's hand, so the
Mac played the clip and the student acted on a message; times below are iPhone UTC from the export
(MST + 7 h). Metadata only.

| launch | file(s) | what happened |
|---|---|---|
| 23:09:01 MST, 300 s limit | `c1_check.txt`, `c1_diagnostics.txt`, `playback_c1.log` | Alarm alerted at +2.5 s and waited; the student looked after the 300 s limit had ended the activity ("no icon, no buttons"): not a failure, relaunched. |
| 23:16:33 MST, 600 s limit | `c1b_check.txt`, `c1b_diagnostics.txt`, `c3_diagnostics.txt` (final), `playback_c1b.log` | **C1** Alarm 06:16:43 (request sent); `island=attention`, "[until acknowledged]" for 5 min 26 s after the 3 s sound. **C2** Got It 06:22:09 ("acknowledgeAlerts"), clearing 2: the alarm and a "Door or knock" [high] requested at 06:22:07 (the phone being handled). **C6** (incidental) Summarize at 06:22:12 with transcription off: the notice showed, the warning did not return because it had just been acknowledged. App opened 06:22:17; a Horn [foghorn, 0.93] at 06:22:31 was a silent update (app in foreground) and waited "[until acknowledged]" until the limit at 06:26:33; it was never acknowledged, so the first C3 attempt is void (the student's "gone when opened" came after the activity had ended). Reports: `acknowledgements 1 clearing 2`. |
| 01:08:39 MST, 1200 s limit | `c3_check.txt` … `c5b_check.txt`, `c5_final_diagnostics.txt` (final), `snapshots_c3/` (24), `playback_c3.log`, `playback_c4.log`, `playback_c5.log` | **C3** Alarm 08:08:52 (request), ended 08:08:58; the student tapped the island, app active at 08:10:06, `island=attention → listening`, `acknowledgements 1 clearing 1`: **pass**. **C4** app backgrounded, Alarm 08:11:06 (request); lock at 08:13:16 ("protected data will become unavailable"), warning kept (`island=attention lock=locked` for 4 min); "protected data became available" 08:17:24 (Face ID, Lock Screen still shown), Got It from the Lock Screen activity 08:17:29, `acknowledgements 2 clearing 2`: **pass**, with the caveat that Got It on a device whose data is still locked (no Face ID) was not exercised. **C5** app backgrounded, Alarm 08:19:10 and Breaking glass 08:19:25 (both requests; the glass clip was first confirmed as Kitchen sounds 0.92 at +1.3 s, then Breaking glass 0.90 at +2.0 s), island "Breaking glass +1 [until acknowledged]"; one Got It 08:20:31, `acknowledgements 3 clearing 4`: **pass**. Then an audio interruption at 08:21:02 ("default" reason; the student was handling the phone) from which listening resumed by itself at 08:21:07. Time limit at 08:28:40; 1 588 windows, 0 classifier failures, 0 dropped buffers. |
| 13:54:47 MST, 900 s limit | `c8_check.txt`, `c8_final_diagnostics.txt` (final), `snapshots_c8/` (15), `playback_c8.log`, manifest `clips_window10_groupC8.tsv` | **C8** Alarm confirmed 20:55:16.8 (+1.2 s), ended 20:55:26.5; the island showed “Alarm [until acknowledged]” from 20:55:16.8 until the time limit stopped listening at 21:09:47.5 (`island=attention` on 171 heartbeats, 14 min 31 s), then “Live Activity ended”, `island=off`, nothing left waiting. Meanwhile 12 ordinary clips (rain, dog, birds, wind, footsteps, typing, crickets, washing machine) every 45 s: 37 sound inputs, 20 ambient-icon changes and 83 secondary-only changes were not sent to the island, one update in all before the 10-minute keep-alive; 5 of the 12 clips were recognized (birds twice, dog as body sounds and as handling objects, the washing machine as “Phone ringing” [normal]). **Pass** on the metadata; the student was not at the phone, so the plan's “student” column for C8 is open. |
| 14:49:54 MST, UI test `ActionButtonIntentDeviceCheck` (reinstalls the app; 900 s limit) | `c7_final_diagnostics.txt`, `c7_spotlight_top_hit.png`, `c7_after_intent.png`, `playback_c7_final.log`; the first attempt, with the student expected at the button: `c7_check.txt`, `snapshots_c7/`, `playback_c7.log` | **C7** The Action Button itself cannot be pressed from the Mac; its intent, “Toggle Hearing Sense” (`ToggleHearingSenseIntent`, the only intent offered to the button), was run as an App Shortcut from Spotlight (the Top Hit) while the app was in the background. Alarm confirmed 21:50:04.8, ended 21:50:14.4, waiting (`island=attention` 21:50:05–21:51:00); intent at 21:51:01.3: “Listening stopped; microphone released”, “Live Activity ended” 21:51:01.46, `island=off`, `last end: user_stopped`, toggles 1, nothing left waiting (status “showing: nothing”, acknowledgements 0). **Pass for the intent**; the hardware button's own path (Settings → Action Button → the shortcut) remains the student's to press once. Dead ends on the way (`session.log`): the Shortcuts app's search covers only the user's library, `shortcuts://run-shortcut?name=` does not find App Shortcuts, and XCTest cannot launch Shortcuts. |

Counters are cumulative for the launch ("clearing N" counts every warning cleared so far).

Observation at C8: the misrecognized “Phone ringing” [normal] at 21:02:46 was shown by the attention
pipeline as a passive presentation behind the waiting Alarm and counted as a second kept warning
(“Warnings kept until acknowledged 2”), but the island was not updated for it: a normal-priority
warning that arrives behind a waiting high-priority one is never visible, not even as “+1 more”
(at C5 the second warning was [high] and replaced the first with “+1 more”). Design question for the
student rather than a defect.

**Defect found by the student at C5 (physical iPhone):** in the expanded island with two warnings
waiting, the bottom of Got It and Summary was cut off by the island's edge. Reproduction and fix
in the Simulator: see "Expanded island layout" below. The first fix did not remove it on the
iPhone (the student saw the buttons still cut off after commit 957c492); the second fix did, see
"Second fix" below.

## `island_layout/` — the expanded island's controls, Simulator 2026-11-09 01:30–01:57 MST, iPhone 13:39 MST

What the student saw on the iPhone 17 at C5 (Got It and Summary cut off at the bottom of the
expanded island), reproduced on the **iPhone 17 Simulator** (iOS 27.2) with the new UI test
`apps/ios/HearingSenseUITests/IslandWarningLayoutTests.swift`: it launches the app with a synthetic
scene (`--hs-island-demo knock`, one waiting warning; the new `--hs-island-demo alarms`, two), goes
to the Home Screen, touches and holds the island and records the frames of Got It, Summary, the
timer and the title (screen points; the island spans about 15–172 pt from the top of the screen).

| text size | build | Got It / Summary bottom edge | timer | title left edge |
|---|---|---|---|---|
| large (default) | before | 166 pt (5 pt from the island's edge; its rounded corners cut the capsules' corners) | 29 × 34 pt: **wrapped onto two lines** ("0:1" / "0") | 83 pt |
| xxxLarge | before | **175.7 pt, past the island's edge** (cut off) | 25 × 23 pt | – |
| large | after | 146.7 pt | 44 × 16 pt, one line | 89 pt |
| xxxLarge | after | 147.7 pt | 44 × 18 pt, one line | 90 pt |
| accessibility medium | after (timer still 52 pt wide) | 147.7 pt | one line | – |
| large | after, **physical iPhone 17** | 146.7 pt | 44 × 16 pt, one line | 89 pt |

Cause: the content below the sensor housing was taller than the 160 pt the system allows. The
bottom region held a row of details ("+1 more", "Uncertain", the background sound's icon) above
the 44 pt controls; with the centre row (44 pt), the spacing and the margins that came to about
164 pt at the default text size, so the system dropped the bottom margin, and at larger text
sizes the controls themselves went past the edge. The timer wrapped because the system gives
the two regions beside the camera the same width: the trailing one (priority mark, timer with a
flexible width) was squeezed to the icon's width.

Fix (`IslandViews.swift`, `HearingSenseLiveActivity.swift`): the details moved to the centre
region as the warning's second line (inside its 44 pt minimum height), the bottom region holds
only the controls, the centre region is capped at 64 pt (`IslandMetrics.centerMaxHeight`) and the
expanded text follows Dynamic Type up to xLarge, as the summary layout already did. The timer has
a fixed 44 pt width and one line (`IslandMetrics.timerWidth`); a wider fixed width (52 pt) widened
the leading region too and left a 23 pt gap between the icon and the title; `fixedSize` was tried
and broke the row (a timer's ideal width is unbounded). Frames: `before_*` from the UI test's
screen recording, `after_one_warning_large.png` from its screenshot.

**Corrected 2026-11-09 19:05 MST: the following paragraph's conclusion was wrong.** The test of that
time compared element frames with an estimated island edge, and frames do not show clipping. In the
two device screenshots named below the bottom 3 pt and the outer bottom corners of Got It and
Summary are cut off; the student then saw the same on the iPhone. The table's "after" rows are
correct as frames and wrong as evidence that nothing is cut. See "Second fix" below.

**Physical iPhone 17** (iPhone18,3, iOS 27.3; 13:39 MST, Debug build of the working tree): the same
UI test run on the device (`-destination id=<UDID>`; the test runner needs a development profile,
so Xcode has to hold an Apple ID) passed both cases. The frames are the Simulator's to the point
(`device_frames.txt`): Got It and Summary 30/205 × 102.7, 167 × 44 pt, bottom edge 146.7 pt, about
8 pt above the island's edge, which now ends near 155 pt as the content got shorter; timer 44 × 16 pt
on one line; title at 89 pt. Screenshots `device_one_warning_large.png` ("Door or knock", rain icon,
0:18) and `device_two_warnings_large.png` ("Breaking glass", "+1 more", alarm icon, 0:12), taken by
the test. Two things differ on the device and shaped the test: a touch held for 1.2 s collapses the
expansion on release (the test holds 0.7 s, as a finger does, and falls back to 1.2 s on the
Simulator, which sometimes needs it), and a cold start takes long enough that the first attempt's
Home press came before the activity was requested (the test now waits for the foreground state).
The demo activity also lives at least 60 s now, so the shorter "alarms" scene is still on the island
when the test looks. An earlier recording from the device (Xcode's test recording) showed the same
layout for the two-warning case before the test itself could pass there.
The final test (short hold with the longer fallback) passed again on the iPhone at 13:44 MST and on
the Simulator at the default and xxxLarge sizes (xxxLarge: controls' bottom edge 146.7–147.7 pt,
timer 44 × 18 pt on one line).

### Second fix: the system's content mask (Simulator 18:30–19:00 MST, physical iPhone 19:02 MST)

Cause, measured on screenshots of the **iPhone 17 Simulator** (iOS 27.2) and of the **physical
iPhone 17**, which agree to the pixel: the system clips the expanded island's content to a mask that
lies 13 pt inside the island's edge on every side, with corners of about 35 pt, whatever
`contentMargins` says. With the first fix the island was 143 pt tall (14–157 pt) and the controls
ended at 146.7 pt, 2.7 pt below the mask's bottom edge (144 pt), and their outer corners were inside
the mask's rounded corners. The summary layout had the same fault at the top (the capsules beside
the camera began 5 pt above the mask) and at the bottom-left corner (the first letter of the third
preview line).

Fix (`IslandViews.swift`, `Shared/HearingSenseActions.swift`): padding below and beside the bottom
controls (`IslandMetrics.controlBottomPadding` 10, `controlSidePadding` 7), paid for by the centre
region's cap (64 to 52 pt); the "Summarizing…" row above the controls is gone (the Summary capsule
says "Summarizing…", the elapsed time is on the centre's second line); the capsules beside the
camera sit 9 pt lower; the preview text has 13 pt beside it and 12 pt below it
(`previewSidePadding`, `previewBottomPadding`; `previewWidth` 350 to 324, which the app also uses
to choose a preview that fits three lines); the timer ends 2 pt earlier; capsule labels keep 6 pt
from the capsule's ends and may shrink to 75%.

The UI test now reads the screenshot: it finds the island's edges, requires every control and text
frame inside the mask, samples each capsule's top and bottom edges and its four corners for the
capsule's own fill colour, requires text boxes to clear the mask's rounded corners, and limits the
island to 160 pt. Run against the first fix it failed in every state, as it should.

| state (default text size) | island | controls | **physical iPhone 17** |
|---|---|---|---|
| one warning, two warnings, listening, summarizing, notice | 14–165 pt (151 pt tall) | 33/205 × 102.7, 164 × 44 pt: 18.3 pt above the island's edge, 5.3 pt inside the mask | same frames, pixel checks pass |
| summary ready (two preview lines) | 14–144 pt | 34/264 × 31, 104 × 44 pt: 4 pt inside the mask's top | same, pass |
| following (three preview lines) | 14–165.7 pt (151.7 pt tall) | as above; preview 38.7 × 81.3, 324 × 64.3 pt, 7 pt above the mask's bottom | same, pass |

Evidence: **Simulator**, 7 of 7 states pass at the default text size and at xLarge, the largest the
island follows (three preview lines then make the island 159 pt tall; `sim_mask_fix_xlarge.png`).
**Physical iPhone 17** (iPhone18,3; Debug build of the working tree installed by the test run,
default text size): 7 of 7 pass, frames in `device_mask_fix_frames.txt`, screenshots cropped to the
island in `device_mask_fix_bottom_controls_large.png` and `device_mask_fix_summary_layout_large.png`
(the summary sentences are the app's synthetic samples). Not checked on the device: text sizes
other than the default. Not checked anywhere: a real summary longer than the samples (the app
falls back to a shorter preview when three lines of 324 pt do not hold it). Seen once in the
Simulator and not on the device: the island did not expand on the test's touch (the run after it
passed).
