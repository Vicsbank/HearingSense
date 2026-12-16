# Screenshots — what exists and what is missing

## Current set: warm palette (2026-12-15) — upload these

Six pictures per size in `results/release_2_0_device/store_screenshots_warm_palette/`, taken after
the app-wide warm palette (`5444836`). **Simulator**, Debug build of that commit, dark appearance,
status bar 9:41 (`simctl status_bar … override`), PNG without alpha (checked with `sips`).

| Folder | Device | Size |
|---|---|---|
| `iphone18promax_6.9/` | iPhone 18 Pro Max Simulator, iOS 27.2 | 1320 × 2868 |
| `iphone17_6.3/` | iPhone 17 Simulator, iOS 27.2 | 1206 × 2622 |

| File | Screen | How it was taken |
|---|---|---|
| `01-welcome` | Guide: what the app does | `simctl launch … --hs-onboarding welcome`, `simctl io screenshot` |
| `02-limits` | Guide: "An awareness aid, not a safety system" | `--hs-onboarding limits` |
| `03-summary` | A saved summary | `--hs-screen summary --hs-sample-history`: **invented sample summary**, not model output |
| `04-history` | History list | `--hs-screen history --hs-sample-history` (same sample data) |
| `05-privacy` | Speech data and privacy | `--hs-screen privacy` |
| `06-island-expanded-warning` | Expanded Dynamic Island: "Door or knock", Got It, Summary | Attachment of the UI test `IslandWarningLayoutTests/testOneWaitingWarningControlsFit` (`xcresulttool export attachments`); Debug demo scene, microphone off. The Simulator home screen behind it shows the UI-test runner's placeholder icon |

The older sets below show the cool palette and are kept as a record; do not upload them.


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

**The island was redesigned later on 2026-12-13** (text-only controls, a solid Got It, level bars
for the priority) and the app icon was replaced, so `06-island-compact-siren.png` and
`07-island-expanded-siren.png` show a design the app no longer has. Upload
`06-island-compact-siren-new-design.png` and `07-island-expanded-siren-new-design.png` instead
(both folders; **Simulator**, the same Debug demo scene, status bar 9:41, taken by a UI test with
`XCUIScreen` so the island is drawn; the home screen behind it shows the new icon and also the
UI-test runner's placeholder icon). The old pair is kept as a record.

The `simctl` captures (01–05) do not draw the Dynamic Island's black pill; 06 and 07 were taken
through the Simulator window and do. A "Listening" home screen was not captured: without a
microphone the Debug build labels the session "Test mode, microphone off", which is honest and
not a store picture. With these, the large display class is covered and nothing blocks an upload
on the screenshot side; replacing 03, 04 and the home screen with pictures from the iPhone is an
improvement, not a requirement.

## What exists from the iPhone

Added 2026-12-13, evening: `results/release_2_0_device/home-listening-release-with-capture-mark.png`
is the "Listening" home screen of the Release build on the **physical iPhone 17**. A capture from
the Mac always carries the screen-sharing mark in the Dynamic Island, so the store picture of this
screen has to be taken on the iPhone itself with the side button and volume-up.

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

Apple's screenshot specification page
(`developer.apple.com/help/app-store-connect/reference/screenshot-specifications`) was read again
on 2026-12-13 in a browser, word for word this time. Its names for the classes are used below.

| Display class (Apple's name) | Accepted portrait sizes | Required? | Have? |
|---|---|---|---|
| iPhone with Dynamic Island (medium display), which lists iPhone 17 | 1179 × 2556, 1206 × 2622 | **Yes**: "At least one screenshot for iPhone with Dynamic Island (medium display)" is the one iPhone requirement | **Yes** (Simulator set, 1206 × 2622; the student's iPhone 17 produces this size too) |
| iPhone with Dynamic Island (large display), which lists iPhone 18 Pro Max | 1260 × 2736, 1290 × 2796, 1320 × 2868 | Either this or the next row | **Yes** (Simulator set, 1320 × 2868) |
| iPhone with Face ID (large display) | 1284 × 2778, 1242 × 2688 | "Required if app runs on iPhone and screenshots for iPhone with Dynamic Island (large display) aren't provided" | No, and not needed while the row above is filled |
| iPhone Duo | 1398 × 2034 (outer), 2007 × 2853 (inner) | Not yet: "Starting in April 2027, screenshots will be required for any app using the iOS 27.1 SDK or later" | No. This project builds with the iOS 27.2 SDK, so an update submitted from April 2027 needs them |
| Smaller iPhones | — | No: scaled from the larger classes | — |
| iPad | — | No: the app is iPhone only | — |

One to ten screenshots per device size, `.jpeg`, `.jpg` or `.png`; "Images can't include alpha
channels or transparencies." The page can change: look at the sizes App Store Connect offers when
uploading.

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
