# Release inventory — Hearing Sense iOS 2.0 (App Store submission)

Written 2026-12-12 on `main` (`957c492` plus 54 uncommitted files from 2026-11-09 to 2026-11-11).
Goal set by the student: ready to submit for App Review by 2026-12-20; no new features, finish
what exists. Decisions taken on the way are in [`decisions.md`](decisions.md).

Sources read: `README.md`, `docs/PROJECT_HANDOFF.md` (top, §8, §9, §12),
`docs/PRODUCT_ARCHITECTURE_FINAL.md`, `docs/testing/WINDOW10_DEVICE_TEST_PLAN.md`,
`results/window10_alerts/README.md`, `results/summary_benchmark_v1/README.md`, the working tree
(`git status`, `git diff`), the project file and the Info.plists.

- GitHub issues open: **0** (`gh issue list --state open`, 2026-12-12).
- `TODO` / `FIXME` / `XXX` / `HACK` in Swift, Python, Markdown and plist files: **0**.
- Package tests at the start (Mac, working tree as found): pass, exit code 0.

Priorities: **P0** blocks a submission or would be rejected in review; **P1** is a known defect a
user can meet; **P2** is unverified behaviour that needs a device result; **P3** is cosmetic or
can ship as a documented limit.

## P0 — blocks submission

| # | Item | Where it comes from | Plan |
|---|---|---|---|
| 0.1 | Signing identity is one "Apple Development" certificate; the handoff calls the team a Personal Team (apps expire after 7 days). A Personal Team cannot upload to App Store Connect | `security find-identity`, handoff §8 | Verify the team's type from a provisioning profile; if it is free, enrolling in the Apple Developer Program is the student's step (payment, legal agreement) |
| 0.2 | A new user has no language model: the Qwen checkpoint (2.9 GB) is installed by a Debug-only launch argument from the Mac | `QwenModelInstall.swift`, `QwenModelLocator.swift` | Step 3: first-launch download with progress, a cellular warning, resume; Apple Foundation Models when skipped |
| 0.3 | No onboarding: permissions are requested when Start is first pressed, without an explanation screen; no "not a safety system" statement before use | `ListeningController`, `HomeView` | Step 3 |
| 0.4 | Uncommitted "server summaries" (opt-in, sends a transcript excerpt to a server the user configures; `NSAllowsLocalNetworking`, `NSLocalNetworkUsageDescription`) contradicts "nothing leaves the iPhone" in every store text and changes the privacy label | working tree, `PRODUCT_ARCHITECTURE_FINAL.md` §10 | Decide: ship it or leave it out of the 2.0 release build (decisions.md) |
| 0.5 | `UIBackgroundModes` declares `processing` with a permitted identifier `…experiment.processing` and no registered task. Adopted from one device run on iOS 27.2; App Review implications never checked | `HearingSense-Info.plist`, handoff §8 (W4) | Device experiment on iOS 27.3: does the classifier keep running in the background with `audio` alone? Keep `processing` only if it is needed |
| 0.6 | Version is 0.1.0 (1); no privacy manifest (`PrivacyInfo.xcprivacy`); no `ITSAppUsesNonExemptEncryption`; empty copyright | project file | Step 5 |
| 0.7 | App icon is the placeholder of Window 1 (10 KB PNG) | handoff §8 | Look at it; replace if it is not presentable |
| 0.8 | Release build may contain debug screens, synthetic scenes and the experiment model (`ProbeTiny.mlpackage`) | handoff §8 (W4) | Audit the Release bundle; gate what is left |

## P1 — known defects

| # | Item | Evidence so far | Plan |
|---|---|---|---|
| 1.1 | An episode whose expansion request was lost behind an active warning keeps its "alerted" mark; a real horn that joins it gets no alert (finding 3 of group B) | physical iPhone, 2026-11-08, `results/window10_alerts/README.md` | Fix in `IslandPipeline` with a test; replay the group B scene on the iPhone |
| 1.2 | Expanded island: Got It and Summary were cut off by the system's content mask | Second fix uncommitted; 7 of 7 pixel checks on Simulator and iPhone at the default text size | Re-run the UI test on the iPhone with the release candidate; commit when the student asks |
| 1.3 | Uncommitted summary postprocessing repairs (unsaid AM/PM, month, channel word, commentary clauses, recognizer clock forms) | Mac only: held-out must-not hits 8 → 3 | Tests must stay green; one device summary in step 4 |
| 1.4 | A normal-priority warning behind a waiting high-priority one is kept but never shown | physical iPhone, C8 | Decide and record |
| 1.5 | An audio interruption that ends without `shouldResume` leaves the state "Paused" | untested path (handoff §8) | Read the code, add a test, try a real interruption on the device |
| 1.6 | A stopped or crashed app leaves the last icon on the island for up to 15 minutes | seen with demo scenes | Check the stale date; shorten if cheap |
| 1.7 | "Door or knock" is the largest false-alert source (26 of 62 offline; 2 room knocks in run 2) | Mac offline, physical iPhone | Decide whether knock stays *high* in Balanced; no retuning without a held-out check |
| 1.8 | Got It on a truly locked iPhone (no Face ID) is not covered | C4 caveat | Device check in step 4 |

## P2 — "not yet verified" (README status, test plan groups D–F)

| # | Item | Plan group | Needs |
|---|---|---|---|
| 2.1 | Summary inference while the iPhone is locked or the app is in the background (Metal) | E1–E4 | Device, synthetic speech from the Mac's speaker |
| 2.2 | Battery and heat over a long run | F1–F3 | Device off the charger: the USB cable charges it, so the run needs Wi-Fi debugging or reading the export afterwards |
| 2.3 | Summaries of real conversation | D3 | Only synthetic speech (`say`) is allowed by the project rules; "real" here is real audio through the air |
| 2.4 | Alert reliability | A, B | Repeat run 2 with the release candidate |
| 2.5 | The Action Button itself (hardware press) | C7 | Cannot be pressed by tooling; intent verified only |
| 2.6 | The acknowledgement rule and the pipeline fix on the release candidate | B, C | Device |

## P3 — ship as documented limits

English only; ESC-50 detection rates (siren 5/5, horn 3/5, alarm 3/5, knock 2/5, glass 1/5 through a
loudspeaker in one room); the lock state is an estimate; no haptics; ~0.5 s media stall at
Start/Stop; summaries can omit facts. These go into the review notes and the store description as
limits, not into code.

## Order of work

1. P0.1 (find out now, because it decides whether 12-20 is possible at all), P0.4, P0.5.
2. P1.1, P1.5, P1.6 with tests; P1.2 and P1.3 verified.
3. Onboarding and model download (P0.2, P0.3).
4. Device validation (P2).
5. Store material (P0.6–P0.8 and the texts).

## Status on 2026-12-13

Evidence labels: **Mac**, **Simulator**, **physical iPhone** (iPhone 17, iOS 27.3). Simulator
evidence in this round: builds, 11 UI tests and the store screenshots. Details: [`decisions.md`](decisions.md),
`results/release_2_0_device/README.md`, [`appstore/README.md`](appstore/README.md).

| # | State | Evidence |
|---|---|---|
| 0.1 | **Blocked.** The team is a free Personal Team (decisions B1). The student's step | provisioning profile |
| 0.2 | Done: download in the guide and in Settings | **physical iPhone**: 3.06 GB downloaded, verified, installed, in use; pause, continue, background. **Mac**: 22 tests |
| 0.3 | Done: eight-screen guide | **physical iPhone**: fresh install walked and captured |
| 0.4 | Done: compiled out of Release (D3) | built Release app inspected |
| 0.5 | Decided 2026-12-15: `processing` kept, identifier renamed (D10) | **physical iPhone**: `audio` alone 4 windows in 164 s in the background; with `processing` ~1.33/s, 0 failures (`results/background_mode_2026-12-15/`) |
| 0.6 | Done: 2.0.0 (1), privacy manifest, encryption declaration. Copyright line waits for the account holder | built Release app inspected |
| 0.7 | Icon kept: it is a finished icon (D16) | looked at |
| 0.8 | Done: probe model excluded, no debug screens in Release (D16) | built Release app inspected |
| 1.1 | Fixed (D1) | **Mac** tests. Not replayed on the iPhone |
| 1.2 | Unchanged since the second fix | **Simulator**, 2026-12-13: `IslandWarningLayoutTests` 7 of 7 on iPhone 17 and iPhone 18 Pro Max. Not re-run on the iPhone |
| 1.3 | Unchanged; tests green | **Mac** only |
| 1.4 | Left as it is (D11) | — |
| 1.5 | Fixed (D12) | **Mac** tests. No interruption produced on the iPhone |
| 1.6 | Left as it is: the Live Activity's stale date is 15 minutes because a healthy session refreshes it every 10; shortening it would mark live sessions stale | read in code |
| 1.7 | Left as it is (D11) | — |
| 1.8 | Not done | — |
| 2.1–2.4, 2.6 | **Not done**: the microphone delivered silence in the device session (decisions B4), and the student stopped the playback | `results/release_2_0_device/README.md` |
| 2.5 | Not possible by tooling | — |

Found and fixed during the device session (all **physical iPhone**): the wireless-data question
over the welcome screen (D13); a pause that lost the download (D14). Found by reading the code and
fixed without a device run of the failing case: no way to get Apple's speech model in Release
(D15); a download total that could step back for a moment.

Package tests: 857 pass (**Mac**). Builds: Simulator Debug, device Debug and device Release
succeed. Nothing is committed.
