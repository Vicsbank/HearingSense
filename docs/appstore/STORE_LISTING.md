# App Store listing — Hearing Sense 2.0.0

Drafts for App Store Connect, written 2026-12-13. Lengths were counted by script (limits in
brackets). Nothing here has been entered into App Store Connect: there is no App Store Connect
record yet (see `README.md` in this folder).

## Fields

| Field | Value |
|---|---|
| Name [30] | `Hearing Sense` |
| Subtitle [30] | `Sound awareness for headphones` |
| Bundle ID | `org.hearingsense.HearingSense` |
| Version / build | 2.0.0 (1) |
| Primary category | Utilities (matches `LSApplicationCategoryType`) |
| Secondary category | none. Not "Medical": the app makes no medical claim |
| Age rating | 4+ (every questionnaire answer "None"; no web access, no user-generated content, no purchases) |
| Price | Free, no in-app purchases |
| Languages | English (U.S.) only |
| Devices | iPhone only, iOS 26.0 or later |
| Copyright | `© 2026 Sipeng Wei` (also `NSHumanReadableCopyright` of the app and the widget) |
| Privacy policy URL | `https://vicsbank.github.io/HearingSense/privacy/` — page in `site/privacy/`, published by `.github/workflows/pages.yml` once GitHub Pages is switched on (not live yet; see `README.md`) |
| Support URL | `https://vicsbank.github.io/HearingSense/support/` — page in `site/support/`, contact through GitHub issues (not live yet) |
| Marketing URL | optional, none |
| Encryption | `ITSAppUsesNonExemptEncryption = NO` is in the Info.plist (HTTPS through iOS only) |
| Content rights | No third-party content is shown. The downloadable model is Apache-2.0 |

## Promotional text [170]

```
Wearing noise-cancelling headphones? Hearing Sense shows the sounds around you in the Dynamic Island and tells you when a siren, an alarm or a knock needs your attention.
```

## Description [4000]

```
Hearing Sense keeps you aware of your surroundings while you wear noise-cancelling headphones. Your iPhone listens for you and shows what it hears, without sending anything anywhere.

SOUNDS AROUND YOU
While listening is on, an icon in the Dynamic Island shows the sound of the moment: a doorbell, a dog, traffic, running water, speech nearby.

SOUNDS MADE TO BE NOTICED
Sirens, alarms, car horns, knocking and breaking glass ask for your attention: the Dynamic Island expands and the sound stays there until you tap Got It. You choose how much reaches you, with three levels (Quiet, Balanced, Sensitive) and a priority for each kind of sound.

WHAT WAS JUST SAID
Someone spoke to you and you missed it? Turn on speech transcription and ask for a summary of the last two minutes. The summary is written on your iPhone and checked against what was said, so that it does not add names, numbers or times nobody mentioned.

PRIVATE BY DESIGN
• Sound is analyzed on your iPhone, in memory. No audio is recorded, saved or uploaded.
• Speech is transcribed on your iPhone only while you turn transcription on, and kept in memory for two minutes. Only a summary you ask for is saved, on your iPhone, until you delete it.
• No account, no ads, no analytics, no tracking.
• The only time the app uses the network is to download the optional summary model, when you ask for it.

GOOD TO KNOW
• Hearing Sense is an awareness aid. It can miss a sound, name it wrongly or notice it late, and summaries can leave things out. It is not a safety or emergency alert system and does not replace smoke alarms, hearing assistance or emergency services. In traffic and wherever safety depends on hearing, take your headphones off or use transparency mode.
• iOS decides whether an alert expands the Dynamic Island. On an iPhone without a Dynamic Island, sounds are shown on the Lock Screen and in the app.
• Speech transcription and summaries are in English.
• Summaries need a language model on the iPhone. On iPhones with 8 GB of memory you can download an open model (Qwen3.5-4B, about 3.1 GB, Wi-Fi recommended). Otherwise summaries are written by Apple Intelligence where it is available.
• Listening uses the microphone continuously and uses battery while it is on. iOS shows the orange microphone indicator the whole time.
• Transcription captures other people's words. Tell the people you talk with, and follow the rules that apply where you are.
```

## Keywords [100]

```
sound recognition,noise cancelling,headphones,siren,alarm,doorbell,knock,ambient,awareness,captions
```

Not used on purpose: words already in the name; "AirPods" and other trademarks; "deaf", "hard of
hearing" and "hearing aid". The app was built and tested for people who wear noise-cancelling
headphones; it has not been evaluated with deaf or hard-of-hearing users and makes no
accessibility or medical claim (Guideline 1.4.1). Adding those words is the student's decision.

## What's New [4000]

```
Hearing Sense 2.0 is a new app for iPhone: sounds around you as icons in the Dynamic Island, alerts for sirens, alarms, horns, knocking and breaking glass, and on-device summaries of what was just said.
```

## Statements in the texts and what supports them

| Statement | Support |
|---|---|
| Nothing is sent anywhere; no analytics | Release build: server summaries compiled out (decisions D3); no network object before the Download tap (**physical iPhone**, D13); privacy manifest declares no collected data |
| The island expands and stays until Got It | **Physical iPhone**, Window 10 group C (2026-11-08/09), C1–C5 pass |
| Sirens, alarms, horns, knocking, glass | **Physical iPhone**, run 2 of group A: 14 of 25 alert-worthy clips alerted (siren 5/5, horn 3/5, alarm 3/5, knock 2/5, glass 1/5). The description promises that these sounds "ask for your attention", and the "Good to know" paragraph says they can be missed |
| The summary does not add names, numbers or times | `SummaryPostprocessing`, **Mac** benchmark; one synthetic-dialog summary on the iPhone on 2026-11-08. Not re-run on the release build (see `results/release_2_0_device/README.md`) |
| About 3.1 GB | 3.06 GB downloaded on the **physical iPhone** |
| Summaries by Apple Intelligence where available | Code path of Window 9; the test iPhone reports "not eligible", so it was not seen on this device on 2026-12-13 |
