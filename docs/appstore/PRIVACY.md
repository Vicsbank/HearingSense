# Privacy — policy text, App Store privacy label, usage descriptions

Written 2026-12-13 for the Release configuration of 2.0.0 (1). If server summaries (decisions D3)
or any analytics are ever added to a release build, every section below changes.

## 1. Privacy policy (text to publish)

Published form: `site/privacy/index.html` → `https://vicsbank.github.io/HearingSense/privacy/`,
also linked in the app (Settings > About > Privacy Policy). Keep the two texts in step.

The policy needs a public URL (App Store Connect field "Privacy Policy URL") and a contact. Both
are the account holder's to supply; the placeholders are in angle brackets.

```
Hearing Sense — Privacy Policy
Effective 15 December 2026

Hearing Sense is an iPhone app that recognizes sounds around you and, if you turn it on, writes
short summaries of nearby speech. It works on your iPhone. We, the developer, receive no data
from the app: no audio, no text, no usage statistics, no identifiers.

What the app does with sound
While listening is on, the app analyzes the microphone's sound on your iPhone, in memory, to
recognize sounds such as sirens, alarms and knocking. Audio is never recorded, saved or sent
anywhere.

What the app does with speech
Speech is transcribed only while "Transcribe Nearby Speech" is on. Transcription happens on your
iPhone with Apple's on-device speech recognition; speech is not sent to Apple or to anyone else.
The transcript of the last two minutes is kept in memory and is discarded as it gets older, when
you stop listening and when you turn transcription off. It is never written to storage.

Summaries
When you ask for a summary, it is written on your iPhone by a language model that runs on the
iPhone. The summary (not the transcript) is saved on your iPhone so that you can read it again
under History. Saved summaries are excluded from iPhone backups. You can delete one summary or
all of them in the app, and deleting the app deletes them.

What the app shows outside itself
While listening is on, a Live Activity shows icons in the Dynamic Island and on the Lock Screen.
The Lock Screen shows icons only, never words that were spoken.

When the app uses the network
The app uses the network for one thing: downloading a language model, when you ask for it.
- The optional summary model (Qwen3.5-4B, about 3.1 GB) is downloaded from huggingface.co, a
  public file host run by Hugging Face, Inc. As with any download, that host receives your IP
  address and standard request information. The app sends no account, no identifier and no
  information about you or your use of the app. Hugging Face's handling of that request is
  described in its own privacy policy.
- When you turn transcription on for the first time, iOS may download Apple's speech model for
  English from Apple.
Nothing else is sent or received. There are no ads, no analytics and no tracking, and the app
does not share data with third parties.

Permissions
- Microphone: to recognize sounds and, if you turn it on, to transcribe speech. You can revoke it
  in Settings; the app then cannot listen.
- Notifications: only to tell you that the summary model has finished downloading.

Other people
Transcription captures the words of people near you. Tell the people you talk with, and follow
the rules that apply where you are.

Children
The app collects no personal data from anyone, including children.

Changes
If this policy changes, the new version is published at this address with a new date.

Contact
Questions about this policy: open an issue at github.com/Vicsbank/HearingSense/issues.
```

## 2. App Store privacy label ("App Privacy" questionnaire)

| Question | Answer |
|---|---|
| Do you or your third-party partners collect data from this app? | **No** → the label reads "Data Not Collected" |
| Tracking (App Tracking Transparency) | No tracking; no `NSUserTrackingUsageDescription`; `NSPrivacyTracking = false` |

Why "No" holds for each thing the app touches:

| Data | Where it goes | Collected? |
|---|---|---|
| Microphone audio | Analyzed in memory on the iPhone | No. Apple's definition of "collect" is transmitting data off the device; nothing is transmitted |
| Transcript (120 s, memory) | Stays on the iPhone | No |
| Saved summaries | App container on the iPhone, excluded from backup | No |
| Settings | `UserDefaults` on the iPhone | No |
| Model download request | huggingface.co sees an IP address and a user agent | Not collected by the developer, and Hugging Face is not a partner that receives app data: the request carries nothing about the user. It is disclosed in the policy and in the app (Settings > Summary Model) all the same |
| Diagnostics | Debug builds only; not in Release | No |

Two points to re-check when the questionnaire is filled in: Apple's wording of "collect" at that
time, and that the build uploaded is the Release configuration (the Debug build can send a
transcript excerpt to a server the user configures).

## 3. Privacy manifest (`apps/ios/HearingSense/PrivacyInfo.xcprivacy`)

`NSPrivacyTracking` false, no tracking domains, no collected data types. Required-reason APIs:
`UserDefaults` (CA92.1), disk space (E174.1, checked before the model download), system boot time
(35F9.1, elapsed-time measurement, also inside the statically linked MLX runtime).

## 4. Info.plist usage descriptions (read from the built Release app, 2026-12-13)

| Key | Text | When iOS shows it |
|---|---|---|
| `NSMicrophoneUsageDescription` | "Hearing Sense listens through the microphone to recognize sounds around you, such as sirens, alarms and knocking, while listening is on. Audio is analyzed on this iPhone and is never recorded or uploaded." | On "Allow Microphone" in the guide, or on the first Start Listening. Seen on the **physical iPhone** (`results/release_2_0_device/onboarding/04-…png`) |
| `NSSpeechRecognitionUsageDescription` | "When you turn on speech transcription, Hearing Sense transcribes nearby speech on this iPhone so it can write a summary you ask for. Speech is not sent to Apple or anyone else, and no audio or transcript is saved." | Not shown on iOS 27.3: on-device `SpeechTranscriber` asks nothing (decisions D6). Kept in case a later iOS asks |
| Notifications | No Info.plist key exists for notifications. The app's own screen explains the single use before the system question | After a download has been started in the guide |
| Live Activities | `NSSupportsLiveActivities = YES`; no usage description exists for them | iOS asks on the Lock Screen by itself |

Other declarations a reviewer sees: `UIBackgroundModes` = `audio`, `processing`;
`BGTaskSchedulerPermittedIdentifiers` = `org.hearingsense.HearingSense.listening`
(decisions D10); entitlement `com.apple.developer.kernel.increased-memory-limit` (for
the on-device language model). Release has no local-network keys and no ATS exception.
