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
