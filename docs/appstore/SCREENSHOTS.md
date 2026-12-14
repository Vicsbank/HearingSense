# Screenshots — what exists and what is missing

Written 2026-12-13.

## Simulator set (added 2026-12-13, afternoon)

Seven pictures per size, **Simulator**, Debug build, dark appearance, status bar set to 9:41, PNG
without alpha, in `results/release_2_0_device/store_screenshots_simulator/`:

| Folder | Device | Size | Display class |
|---|---|---|---|
| `iphone18promax_6.9/` | iPhone 18 Pro Max, iOS 27.2 | 1320 × 2868 | Dynamic Island, large |
| `iphone17_6.3/` | iPhone 17, iOS 27.2 | 1206 × 2622 | Dynamic Island, medium |

| File | Screen | Usable for the store? |
|---|---|---|
| `01-welcome` | Guide: what the app does | Yes |
| `02-limits` | Guide: "An awareness aid, not a safety system" | Yes |
| `03-summary` | A saved summary | The app's real screen with an **invented sample summary** (`--hs-sample-history`), not model output. Acceptable as an illustration only if the student is comfortable with that; a summary made on the iPhone from the scripted dialog would be better |
| `04-history` | History list | Same sample data |
| `05-privacy` | Speech data and privacy | Yes |
| `06-island-compact-siren` | Siren icon in the Dynamic Island | The app's real Live Activity, driven by the Debug demo scene (`--hs-island-demo siren`), no microphone. Simulator home screen behind it |
| `07-island-expanded-siren` | Expanded island: "Siren", Got It, Summary | Same. This is the picture that shows what the app is for |

The `simctl` captures (01–05) do not draw the Dynamic Island's black pill; 06 and 07 were taken
through the Simulator window and do. A "Listening" home screen was not captured: without a
microphone the Debug build labels the session "Test mode, microphone off", which is honest and
not a store picture. With these, the large display class is covered and nothing blocks an upload
on the screenshot side; replacing 03, 04 and the home screen with pictures from the iPhone is an
improvement, not a requirement.

## What exists from the iPhone

Sixteen captures of the Release build on the **physical iPhone 17**, 1206 × 2622 px, PNG, in
`results/release_2_0_device/onboarding/`. They document the first-launch guide. They are evidence
and are **not ready for the store**:

- several carry the screen-sharing mark in the Dynamic Island (they were taken from the Mac with
  `devicectl`);
- the status bar shows the real time, battery and charging state;
- three are system dialogs (microphone, wireless data, notifications);
- none shows the product at work: a sound icon, a warning on the expanded island, a summary. Those
  need sound, and the microphone gave no signal in this session
  (`results/release_2_0_device/README.md`).

## What the store needs

Apple's screenshot specification page was read on 2026-12-13, partly through an automatic
summary, so **check the sizes in App Store Connect when uploading**. As read:

| Display class | Accepted portrait sizes | Have? |
|---|---|---|
| iPhone with Dynamic Island, large (6.9"/6.7") | 1320 × 2868, 1290 × 2796, 1260 × 2736 | **Yes** (Simulator set above, 1320 × 2868) |
| iPhone with Face ID, large (6.5") | 1284 × 2778, 1242 × 2688 | No. Not required once the large Dynamic Island class is provided |
| iPhone with Dynamic Island, medium (iPhone 17: 6.3") | 1206 × 2622, 1179 × 2556 | **Yes** (Simulator set above) |
| Smaller iPhones | — | Not needed: scaled from the larger classes |
| iPad | — | Not needed: the app is iPhone only |

One to ten screenshots per class, PNG or JPEG, no alpha channel.

The large class cannot come from the student's iPhone; it comes from the Simulator set above.

## Suggested set (five pictures)

| # | Screen | How to get it |
|---|---|---|
| 1 | Home, "Listening", with a sound icon in the island | iPhone, real sound, side-button screenshot (no capture mark) |
| 2 | Expanded Dynamic Island with a siren or alarm warning and Got It | iPhone with a real siren clip, or the Debug demo scene `--hs-island-demo` in the Simulator |
| 3 | A summary of a (synthetic) conversation | iPhone: play the scripted dialog once, tap Summary. Use only the synthetic dialog: a store screenshot is public |
| 4 | "An awareness aid, not a safety system" (guide, screen 2) | Exists (`02-limits.png`), retake without the capture mark |
| 5 | Settings: sound priorities or the privacy page | iPhone |

Take them on the iPhone with the side button and volume-up (no capture mark), at a tidy status bar
if possible. An App Preview video is optional and none exists.
