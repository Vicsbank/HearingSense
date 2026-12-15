# Decisions taken while preparing the App Store release

Started 2026-12-12. The student asked for autonomous work towards a submission by 2026-12-20 and
for a record of every decision: what was chosen, what was not, and on what evidence. Each entry
says where its evidence comes from (**Mac**, **Simulator**, **physical iPhone**) and how to undo it.
Entries marked **open** wait for a device experiment that could not run (see "Blocked" at the
end). Device evidence of 2026-12-13 is in `results/release_2_0_device/README.md`.

## D1 — An episode whose alert request was lost may ask again

- **Problem.** Window 10, group B, round 3 (physical iPhone, 2026-11-08): a siren's tail was read
  as a foghorn while the siren was in front; that request was lost when the foghorn ended; a real
  car horn then joined the foghorn's episode and got no alert, because the episode still counted
  as alerted.
- **Chosen.** When a pending request is lost, `IslandPipeline` puts the episode's
  `alertedPriority` back to what it was before that request (`pendingAlerts[…].alertedBefore`).
- **Not chosen.** (a) Clearing `alertedPriority` to nil, the candidate noted in
  `results/window10_alerts/README.md`: an episode that had already alerted at *high* and lost a
  later *urgent* request would alert again at *high*. (b) Sending the lost request late, when the
  other episode leaves: the sound is over by then, which is the reason the loss rule exists.
- **Evidence.** **Mac**: `anEpisodeWhoseRequestWasLostAsksAgainWhenItsSoundContinues` replays the
  device log's order of events; `aLostRequestKeepsThePriorityThatWasAlreadyAlerted` covers (a).
  130 island tests pass. Not yet replayed on the iPhone.
- **Undo.** Remove the `items[id]?.alertedPriority = pending.alertedBefore` line.

## D2 — The summary model is downloaded from Hugging Face, pinned to one commit

- **Chosen.** `https://huggingface.co/mlx-community/Qwen3.5-4B-MLX-4bit/resolve/<commit>/<file>`,
  commit `32f3e8ec…` (the checkpoint validated on the iPhone in Window 9), every file checked
  against a SHA-256 compiled into the app (`ModelSource.qwen35`).
- **Not chosen.** (a) *Apple-hosted Background Assets* (iOS 26, 200 GB per app in the Developer
  Program): the better home, because no third-party host is contacted and Apple serves it with the
  app. It needs a paid developer account and an App Store Connect upload, neither of which exists
  yet (see B1). `ModelSource` is the only place that changes when it does. (b) A server of the
  student's own: cost and operations for a file that already has a public, versioned host.
  (c) Shipping the model in the app: 3.06 GB, over the limits and against the student's instruction.
- **Evidence.** **Mac**: the host answers ranged requests through its redirect (HTTP 206, correct
  `Content-Range`); its `X-Linked-ETag` for the weights equals the SHA-256 of the validated copy;
  `LiveServerTests` fetched the ten small files (27 MB, 15 pieces) from the real host in 2.4 s and
  verified them. **Physical iPhone** (iPhone 17, iOS 27.3, Release build, Wi-Fi, 2026-12-13): the
  whole checkpoint (3.06 GB, 101 pieces) was downloaded, verified against the compiled-in SHA-256
  values and installed in about two minutes, with a pause in the middle and the app in the
  background at the end; "Summaries Written By: Qwen3.5-4B" afterwards, without a relaunch.
- **Not known.** Whether huggingface.co is reachable for every user (it is not from mainland China
  without a proxy; this iPhone reached it at 33–37 MB/s). A user who cannot reach it keeps Apple's
  model where that exists, and has no summaries where it does not (D15, last point).
- **Consequences.** The privacy policy has to say that the download contacts huggingface.co (an IP
  address and a user agent, as for any download; no account, no identifier, no user data). The
  model is Apache-2.0; its model card (`README.md`) is downloaded with it.
- **Undo.** Change `ModelSource.qwen35.baseURL`.

## D3 — Server summaries are not in the App Store build

- **Found.** The working tree holds an uncommitted, opt-in feature from 2026-11-11: summaries by a
  model behind an HTTP API (a cloud model or the user's own Mac), with `NSAllowsLocalNetworking`
  and `NSLocalNetworkUsageDescription`.
- **Chosen.** It stays in Debug builds (Settings > Summary Model > Developer > Server API) and is
  compiled out of Release (`#if DEBUG` around `ServerSummarySettings`, its view and the branch in
  `SummarizationSetup`). Release uses `Config/HearingSense-Info-Release.plist`, the same file
  without the two local-network keys.
- **Why.** The release rule is "no new features"; the feature has never run on the iPhone; with it,
  "nothing leaves the iPhone" would need an exception in the description, the privacy policy, the
  privacy label discussion and the review notes; a local-network permission and an ATS exception
  invite review questions.
- **Not chosen.** Shipping it (the student built it and may want it), or deleting it (it is the
  student's work and stays intact).
- **Undo.** Remove the three `#if DEBUG` pairs and point Release back at `HearingSense-Info.plist`.

## D4 — The download is many ranged pieces, not one task with resume data

- **Chosen.** Files above 32 MiB are fetched as 32 MiB pieces, each its own background download
  task (101 tasks for the checkpoint, four connections). A piece that arrived is a file on disk;
  "resume" is "request what is missing". Pieces are joined and hashed at the end and deleted while
  they are joined, so the peak disk use is the checkpoint plus one piece.
- **Not chosen.** One download task per file with `URLSession` resume data: resume data is opaque,
  is lost when the user force-quits during a background session, carries the original request's
  cellular permission (so "now allow cellular" would mean starting over), and loses the whole
  3 GB when it is invalid.
- **Evidence.** **Mac**, 16 tests with a stub server: interruption and continuation in a new
  process, retries, a tampered file, a server that ignores ranges, HTTP errors, too little free
  space, removal, a cut-off assembly.
- **Device measurement (physical iPhone 17, Wi-Fi, Debug build, 2026-12-13 00:15–00:20).** 45 s of
  the real download from nothing, steady rate from 5 s after the first byte, `--hs-model-pieces`:

  | Pieces at a time | Steady rate |
  |---|---|
  | 2 | 33.7 MB/s |
  | 4 | 37.1 and 33.3 MB/s (two runs) |
  | 8 | 33.0 MB/s |
  | all 101 (what the session did by itself) | 32.6 MB/s |

  The number of pieces makes no difference to the speed here (the two runs with 4 differ by more
  than the configurations do): the connection is the limit. The piece size was not varied: with
  speed out of the picture it only sets how much one interrupted piece can lose (32 MiB, one
  second of this connection). Energy was not measured (the iPhone was on USB power).
- **Chosen from it.** See D14: the count is chosen for what an interruption loses, not for speed.

## D5 — Notifications are asked for only when a download is on the way

- **Asked for.** The student's list of permissions includes notifications.
- **Found.** The app sent no notification anywhere: alerts are Live Activity updates.
- **Chosen.** One real use was added with the download: a local notification when the model has
  finished (or stopped) while the app is not on screen. The guide asks for the permission right
  after the user starts a download, says that this is the only notification, and skips the screen
  when no download is running or the question was answered before.
- **Not chosen.** (a) Asking every new user for a permission the app has no use for (App Review
  5.1.1; it also teaches people to tap "Don't Allow"). (b) Not asking at all, against the list.
- **Undo.** Delete `NotificationsStep` and `notifyIfInBackground`.

## D6 — No system prompt for speech recognition

- **Chosen.** The speech screen of the guide is the app's own switch ("Turn On Transcription" /
  "Not Now"), off by default. `SFSpeechRecognizer.requestAuthorization` is not called.
- **Why.** The app transcribes with on-device `SpeechTranscriber`, which shows no prompt (handoff
  §8: the student saw none on the iPhone). The old API's prompt says speech may be sent to Apple,
  which is not what this app does. `NSSpeechRecognitionUsageDescription` stays in the Info.plist
  in case a future iOS asks.
- **Confirmed (physical iPhone, fresh install, 2026-12-13).** "Turn On Transcription" showed no
  system prompt; the next screen came at once.

## D7 — The model download is offered only on iPhones with 8 GB of memory

- **Chosen.** `physicalMemory >= 7 GB`. Other iPhones are told that Apple Intelligence writes the
  summaries (or that summaries are unavailable), and nothing is downloaded.
- **Evidence.** **physical iPhone** (Window 9): MLX peak 3.03 GB; the engine refuses a cold load
  below 3.6 GB of available process memory. Only an 8 GB iPhone has been tested.
- **Risk.** An 8 GB iPhone under memory pressure still falls back to Apple's model per request.

## D8 — Shape of the first-launch guide

- Order: welcome → "an awareness aid, not a safety system" (its own screen, button "I Understand")
  → microphone → Live Activity → speech → summary model → (notifications) → ready.
- Every step can be passed ("Not Now"); the last screen offers "Start Listening" when the
  microphone is allowed, so the guide ends in the working app.
- Live Activities have no permission API: the screen explains the system's own question on the
  Lock Screen and shows a Settings link when they are switched off.
- The download continues while the user goes on; summaries use Apple's model until it is ready.
- Existing installations see the guide once after the update. Debug launches with `--hs-…`
  arguments (device tests, UI tests) skip it; `--hs-onboarding [step]` forces it.
- **Verified (physical iPhone 17, Release build, deleted and installed again, 2026-12-13).** Every
  screen was walked and captured: `results/release_2_0_device/onboarding/`. The guide ended in the
  app with "Listening" and a Live Activity. Not walked: the "Not Now" branches, the screens for an
  iPhone that cannot run the model, Live Activities switched off, and the metered-connection
  question (it needs Wi-Fi off, a system setting that was left alone).

## D9 — Release configuration

- Version 2.0.0 (1). `ITSAppUsesNonExemptEncryption = NO` (HTTPS through the system only).
- `PrivacyInfo.xcprivacy`: no tracking, no collected data; required-reason APIs `UserDefaults`
  (CA92.1), disk space (E174.1, before the download) and system boot time (35F9.1, elapsed-time
  measurement, also inside the statically linked MLX runtime).
- Usage descriptions reworded to say what is recognized and when.

## D10 — `processing` background mode: kept (decided 2026-12-15)

- Declared since Window 4 from one run on iOS 27.2 in which Apple's sound classifier stopped in
  the background with `audio` alone. No `BGProcessingTask` is registered.
- **Experiment, physical iPhone 17, iOS 27.3, 2026-12-15** (`results/background_mode_2026-12-15/`):
  the same Debug bundle with and without `processing`, started by a tap, then background and
  locked. `audio` alone: 4 windows in 164 s, 37 analyzer failures; with `processing`: about 1.33
  windows/s for 139 s, one analyzer segment, 0 failures. One run each.
- `processing` stays; the review notes explain it with these numbers. The permitted identifier was
  renamed from `…experiment.processing` to `org.hearingsense.HearingSense.listening` (no runtime
  effect: nothing is registered under it).

## D11 — Left as they are

Nothing was retuned: detection thresholds, the priority of "Door or knock" (the largest
false-alert source), the rule that a normal-priority warning behind a waiting high-priority one is
kept but not shown. Changing them needs held-out data or the student's product decision, not a
release week.

## D12 — An interrupted session comes back when the app is opened

- **Problem (inventory 1.5).** After an interruption that ends without iOS's "should resume" (or
  whose end iOS never reports, which it does not promise), the session stayed "Paused by the
  system" with the microphone off until the user noticed and pressed Start.
- **Chosen.** `ListeningSessionMachine` gets two inputs: `interruptionEnded(resumeSuggested:
  appIsInBackground:)` and `appBecameActive`. The microphone comes back when iOS suggests it (as
  before), when the interruption ends while the app is on screen, and whenever the app comes to the
  front with a session still interrupted. Without iOS's suggestion the attempt is "soft": if iOS
  refuses the audio session (a call is still going on), the session stays paused instead of ending.
- **Not chosen.** (a) Resuming in the background without iOS's suggestion: iOS leaves the
  suggestion out when another app still uses the audio, and taking the microphone back behind the
  user's back is what the option exists to prevent. (b) Ending the session: the Live Activity would
  vanish and the user would have to start again.
- **Evidence.** **Mac**: four new state-machine tests. **Not on a device**: no interruption was
  produced on the iPhone (a call or an alarm is needed).
- **Undo.** Remove the `appBecameActive` call in `scenePhaseChanged` and restore the old branch.

## D13 — The app does not touch the network until the user taps Download

- **Found (physical iPhone, 2026-12-13).** On this iPhone iOS asks "Allow “Hearing Sense” to use
  wireless data?" at an app's first use of the network. The first build showed that question over
  the welcome screen (`results/release_2_0_device/findings/`), because the model controller created
  its download session and network monitor at launch.
- **Chosen.** Both are created when the user taps Download (`connectionForDownload`), or at launch
  only when a download the user asked for earlier is still going on. What is on disk is read
  without the network.
- **Evidence.** **Physical iPhone**: with the debugger attached to the fixed Debug build, 65 s
  after launch without one call of `connect`, `connectx`, `getaddrinfo`, `sendto`,
  `necp_client_action`, `nw_path_monitor_start` or `nw_connection_start`. On the next fresh install
  of the Release build the question appeared after the tap on Download and not before
  (`onboarding/08-…png`). (One install in between still showed it at launch: the question raised by
  the first build was pending unanswered.)
- **On the test iPhone** the question was answered "WLAN Only", so a test download cannot use
  mobile data. Change it in Settings > Cellular if the metered path is to be tried.

## D14 — Pausing suspends the transfers; four pieces at a time on screen

- **Found (physical iPhone, 2026-12-13).** The background session ran all 101 pieces at once (one
  HTTP/2 connection; `httpMaximumConnectionsPerHost` does not limit streams). No piece finishes
  until near the end, so "Pause" at 865.7 MB, which cancelled the tasks, kept 6.8 MB.
- **Chosen.** (1) `pause()` suspends the tasks and `start` resumes them; a suspended task keeps what
  it has received. A paused transfer asked for under another cellular rule is requested again.
  (2) While the app is on screen four pieces are requested at a time, so pieces finish one after
  another; when the app is about to leave the screen (`willResignActive`) every remaining piece is
  handed to the session, because a background session goes on without the app only with tasks it
  already has.
- **Not chosen.** (a) Resume data for cancelled pieces: opaque and unreliable for ranged requests
  (D4). (b) Four at a time in the background as well: the session wakes the app only when all its
  tasks are done, and tasks created in the background are discretionary, so the download would
  crawl. (c) All at once always: a force-quit or a crash at 90 % loses nearly everything.
- **Evidence.** **Mac**: five new tests (22 in the target; 25 consecutive runs without a failure
  after a double count of a finished piece was fixed). **Physical iPhone**, Release build: paused at
  779.9 MB, still 779.9 MB six seconds later, 804.2 MB three seconds after "Continue Download";
  finished and installed with the app in the background; one notification "Summary model ready".
- **Not tested on the device.** Force-quit, loss of the connection, and a relaunch in the middle.
- **Speed.** No cost: see the table in D4.

## D15 — Apple's speech model is downloaded when transcription is switched on

- **Found by reading the code** while looking for the reason of an empty transcript on the iPhone
  (the reason turned out to be B4): the only "Download speech model" button was in the Debug-only
  diagnostics screen. A Release user whose iPhone does not have Apple's English speech model could
  switch transcription on and would never get a word, with no message.
- **Chosen.** Switching transcription on (guide or Settings) downloads the model when it is missing
  (`AssetInventory`, a system download from Apple), once per launch; the guide and the privacy
  screen say so; Settings, "Speech data and privacy" and the Summary page show why there is no text
  ("Downloading Apple's speech model…", "could not be downloaded" with a "Download Speech Model"
  button, "not available on this iPhone").
- **Evidence.** Compiles; **not exercised on a device**: this iPhone already has the model
  ("Transcription: Available (on device)" in the Debug diagnostics), so the missing-model path has
  never been seen running.
- **Also found.** This iPhone reports "Device not eligible for Apple Intelligence". The guide then
  says that summaries are unavailable until the model is downloaded, which is true; the
  "Apple Intelligence writes the summaries when the download is skipped" path has not been seen on
  a device since Window 9.

## D16 — Release bundle

- `ProbeTiny.mlpackage` (a random-weight model of a Debug-only experiment) was compiled into
  Release; it is excluded now (`EXCLUDED_SOURCE_FILE_NAMES`). The Release app is 54 MB.
- Checked in the built Release app: no Developer section in Settings, no `--hs-…` test switches
  except `--hs-qwen-model-dir` and `--hs-transcription-off` (neither can be passed by a user), no
  local-network keys, privacy manifest present, iPhone only.
- The app icon (a white dot with sound waves on teal, 1024 px, no alpha) is the student's and is a
  complete icon; it was kept.
  **Replaced on 2026-12-13 at the student's request:** six white level bars on a mint-to-blue
  gradient, drawn by `tools/make_app_icon.swift` (1024 px, no alpha). The Dynamic Island's listening
  glyph (`IslandBrandMark`) is the same six bars. The old icon is in Git history (`957c492`).

## D17 — Deleting the app from the test iPhone

The brief asked for a delete-and-reinstall walk-through. Before the first delete the saved test
summaries of November were copied to `data/device-backups/2026-12-12/` (not in Git). The old
sideloaded model (2.83 GB) was deleted with the app and downloaded again by the new code. The app
was deleted and installed four times in all.

## Blocked or not done (2026-12-13)

- **B1 — Developer account.** The signing team is a free Personal Team (the provisioning profile
  expires on 2026-12-20). It cannot upload to App Store Connect. Enrolling in the Apple Developer
  Program needs the student (or a parent, under 18): payment and agreements. Nothing else on this
  list stops a submission as hard as this one.
- **B2 — resolved.** The iPhone was found unlocked later in the session and the build launched.
  WebDriverAgent is still not signed, so the phone was driven by coordinates (CoreDevice HID) and
  captured with `devicectl device capture screenshot`.
- **B3 — resolved (2026-12-13, afternoon).** The student granted access to the iPhone 18 Pro Max
  and iPhone 17 Simulators. `IslandWarningLayoutTests` (7) and `SummaryNavigationTests` (4) pass in
  both; store screenshots were taken in both sizes (`docs/appstore/SCREENSHOTS.md`). The iPhone 18
  Pro Max is used only because the store needs a large-display size; development stays on the
  iPhone 17. Until then the Simulator evidence of this work was builds only.
- **B4 — The microphone delivers silence while the iPhone is driven over USB.** In every session
  started by a remote tap, the app captured audio (48 kHz, no dropped buffers) and the level meter
  showed −120 dBFS: digital zero, not a quiet room. 250 classifier windows over four minutes with a
  chime and speech from the Mac at full volume gave 0 candidates. The speech model was available
  and the microphone permission granted. It is not a regression of this work: the committed build
  of November (`957c492`, 0.1.0, Debug), which alerted on real sound on this iPhone then, read
  −120 dBFS too when installed and started the same way a minute after the current build
  (`results/release_2_0_device/findings/microphone-level-zero-…png`). The cause was not found; the remote-control session
  (CoreDevice HID and screen capture, visible as the screen-sharing mark in the Dynamic Island) is
  the suspect, as with iPhone Mirroring, which also disables the microphone. Whatever the cause,
  **nothing that needs the microphone could be validated in this session**: a summary of spoken
  words on the Release build, alert reliability and the replay for D1, inference while locked,
  D10's comparison, battery and heat. The first check by hand: start listening on the iPhone
  itself, speak, and look at Settings > Speech Data & Privacy > "Held right now".
- **B5 — Sound from the Mac.** The student asked for the playback to stop (00:38). No further
  sound was played and no microphone test was attempted after that.
- **Battery.** Not measurable while the iPhone hangs on the Mac's USB power, whatever B4 is.
