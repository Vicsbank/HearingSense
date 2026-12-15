# App Review notes — Hearing Sense 2.0.0

Part 1 is the text for the "Notes" field of App Review Information (limit 4000 characters).
Part 2 is for us: the review risks that are still open.

## 1. Notes for the reviewer

```
Hearing Sense keeps people who wear noise-cancelling headphones aware of the sounds around them.
No account or sign-in is needed. Everything runs on the iPhone.

HOW TO TRY IT
1. Open the app and go through the short guide. Allow the microphone.
2. Tap Start Listening. A Live Activity appears; leave the app to see it in the Dynamic Island.
3. Play a siren, a smoke alarm or knocking near the iPhone (a video on another device works). The
   Dynamic Island shows the sound and expands for these warning sounds. The warning stays until
   you tap Got It or open the app.
4. Optional, for summaries: in the guide or under Settings > Summary Model, download the model
   (about 3.1 GB, Wi-Fi). Turn on Settings > Transcribe Nearby Speech, let someone speak English
   near the iPhone for half a minute, then tap Summary.

MICROPHONE
The microphone is the app's function: it recognizes sounds (Apple's SoundAnalysis framework) and,
only when the user turns transcription on, transcribes speech on the device (Apple's
SpeechTranscriber). Audio is analyzed in memory. It is never recorded, saved or uploaded. The
transcript of the last two minutes is kept in memory only; a summary is saved on the iPhone only
when the user asks for one. The app contains no analytics, no advertising and no tracking SDK.

BACKGROUND MODES
"audio": the user starts listening and puts the iPhone away, so the app keeps the microphone
session running in the background and reports through a Live Activity. iOS shows the orange
microphone indicator for the whole time. Tapping the Live Activity opens the app, where Stop
Listening switches the microphone off; the Action Button can be set to do the same.
"processing": Apple's sound classifier (SoundAnalysis) stops delivering results when the app is
in the background with "audio" alone, although the microphone keeps capturing. In our test on an
iPhone 17 with iOS 27.3 it produced 4 results in 164 seconds in the background without this mode
and about 1.3 per second with it. The mode is declared only so that sound recognition keeps
working while listening is on. The app registers no BGProcessingTask, schedules no background
work and does nothing in the background when listening is off.

NETWORK
The app makes no network request until the user taps Download for the optional summary model.
That download (Qwen3.5-4B, Apache-2.0, about 3.1 GB of model weights, no executable code) comes
from huggingface.co, pinned to one revision, and every file is checked against a SHA-256 hash
built into the app. The size is shown before the download, the app asks again on a metered
connection, and the download can be paused, resumed or deleted (Guideline 4.2.3). The single
notification the app sends says that this download has finished.

SUMMARIES
On iPhones with 8 GB of memory the downloaded model writes the summaries with the MLX runtime
(hence the increased-memory-limit entitlement). On other iPhones, and when the download is
skipped, Apple's on-device Foundation Models write them where Apple Intelligence is available;
where it is not, the app says that summaries are unavailable.

LIMITS WE STATE IN THE APP
The second screen of the guide and Settings > Privacy say that Hearing Sense is an awareness aid,
that it can miss or misname sounds, and that it is not a safety, medical or emergency alert
system. Transcription is English only. The app tells users to inform the people they talk with.

CONTACT
<first name, last name, phone, e-mail of the account holder>
```

## 2. Open review risks (not for the notes field)

| Risk | Guideline | State |
|---|---|---|
| `processing` background mode without a registered `BGProcessingTask` | 2.5.4 (background services only for their intended purpose) | **Decided: kept** (decisions D10). Device comparison on 2026-12-15 (`results/background_mode_2026-12-15/`): without it the classifier stops in the background. Identifier renamed to `org.hearingsense.HearingSense.listening`. The paragraph in part 1 explains the mode; if a reviewer still objects, the fallback is a statement that recognition only works with the app open |
| Model weights from a third-party host | 2.5.2, 4.2.3 | Weights are data, the size is disclosed and the user is asked. Apple-hosted Background Assets would remove the question (decisions D2); it needs the paid account |
| Summaries unavailable on an iPhone without Apple Intelligence when the download is skipped or huggingface.co cannot be reached | 2.1 (completeness) | The app says so in the guide and on the Summary page. A reviewer's device on a network that blocks huggingface.co would see no summaries |
| Recording other people's speech | 2.5.14, 5.1.1 | Nothing is recorded; the orange indicator and the Live Activity are always visible; the guide tells the user to inform others |
| Looks like a medical or safety product | 1.4.1 | No such claim in the app or the texts; the limits screen is the second screen of the guide |
| Reviewer cannot produce a siren | 2.1 | Step 3 above. There is no demo mode in Release (the island demo scenes are Debug-only); a short screen recording attached to the submission would help |
