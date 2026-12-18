# Setting up Hearing Sense on another Mac

Written 2026-12-17 for moving development of `feature/diarization-v2` to another Mac. Every step
below was run on a clean clone on the development Mac that day (Mac evidence: runtime
dependencies generated and identical to the ones in use, both model sets fetched and checked,
test signals cut, package tests, Simulator build).

Git holds the code, the scripts, the tests and the documents. Model files, datasets and generated
dependencies are not in Git; the scripts below fetch or generate them, pinned and checksummed.

## 1. Tools

| Tool | Version used | Notes |
|---|---|---|
| macOS | 27.2 | Apple silicon |
| Xcode | 27.3 (27C47) | iOS 27 SDK, an iPhone 17 Simulator |
| Metal toolchain | for the same Xcode build | `xcodebuild -downloadComponent MetalToolchain` (838.9 MB). Needed by `mlx-swift`; without it the app does not build. After an Xcode update it has to be fetched again. If the download stalls: `tools/setup_metal_toolchain.sh` |
| Python | 3 (system `python3` is enough for the scripts below) | The old ML code under `ml/` and `src/` needs Python 3.12 and `requirements.txt`; the app does not |
| Git, `gh` | any | |

## 2. Code

```bash
git clone https://github.com/Vicsbank/HearingSense.git
cd HearingSense
git worktree add ../HearingSense-diarization-v2 feature/diarization-v2
cd ../HearingSense-diarization-v2
```

`main` holds Windows 1–10. `feature/diarization-v2` holds the speaker work (it contains
`feature/speaker-diarization`) and is not merged. Project rules: `CLAUDE.md`. Commit with the
GitHub noreply author address used in the history.

## 3. What is not in Git, and how to get it

Run in the worktree, in this order.

### 3.1 Runtime dependencies (`packages/RuntimeDependencies`, 38 MB, generated)

Two pinned upstream packages with the reviewed Simulator patches of `tools/runtime_patches`:

```bash
mkdir -p ~/hs-checkouts && cd ~/hs-checkouts
git clone https://github.com/ml-explore/mlx-swift
git -C mlx-swift checkout 19601207e9a0de51e03ee6ec0c3c5f3784275075
git -C mlx-swift submodule update --init --recursive
git clone https://github.com/ml-explore/mlx-swift-lm
git -C mlx-swift-lm checkout 3b339ad6e3b3f44c8121ecff5131c7fd55e075e6
cd -   # back to the worktree
python3 tools/prepare_qwen_runtime.py --checkouts ~/hs-checkouts
```

About 150 MB of clones; they can be deleted afterwards. A second worktree can link to the first
one's folder instead (`ln -s ../../HearingSense-diarization-v2/packages/RuntimeDependencies packages/RuntimeDependencies`).

### 3.2 Speaker models (`apps/ios/HearingSense/Resources/SpeakerDiarizationModels.bundle`, 120 MB)

```bash
python3 tools/prepare_diarization_models.py    # pyannote community-1, 21.5 MB
python3 tools/prepare_sortformer_model.py      # Sortformer high context v2.1, 104 MB, and its licence files
```

Both come from huggingface.co at pinned revisions with SHA-256 checks. The first script replaces
the whole folder when its files are incomplete, so keep this order. Without the Sortformer model
the app uses the pyannote pipeline alone.

### 3.3 Test audio for the speaker evaluation (`data/`)

```bash
python3 tools/diarization_test/fetch_ami.py              # 209 MB into data/downloads/ami
python3 tools/diarization_test/prepare_ami_excerpts.py   # data/test_signals/diarization_v1
python3 tools/diarization_test/make_synthetic_dialog.py  # synthetic voices (macOS `say`)
python3 tools/diarization_test/make_far_speaker_mix.py
python3 tools/diarization_test/prepare_ami_farfield.py   # data/test_signals/diarization_v2 (12 windows + background mixes)
python3 tools/diarization_test/make_enrollment.py        # enrollment clips; also runs the own-voice test
```

`fetch_ami.py` takes the nine files from this repository's release `test-data-ami-v1` (unchanged
copies of the AMI Meeting Corpus files, CC BY 4.0, with the attribution in the release notes;
the corpus mirror answered 503 on 2026-12-17) and falls back to the corpus mirror. Every file is
checked against its SHA-256.

`data/summary_regression/en_judged_v1.json` (synthetic conversations with judged summaries, read by
the package tests) is in Git.

Other datasets (ESC-50 for sound tests, LibriSpeech and so on): `tools/download_datasets.py`,
see `data/README.md`. The summary model (Qwen, 3.1 GB) is downloaded by the app itself; see
`docs/PROJECT_HANDOFF.md`.

## 4. Build and test

```bash
cd packages/HearingSenseKit && swift test
cd ../..
xcodebuild build -project apps/ios/HearingSense.xcodeproj -scheme HearingSense -destination 'platform=iOS Simulator,name=iPhone 17'
```

Xcode rewrites `apps/ios/HearingSense.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`
on every build in a worktree: `git checkout --` it before committing.

Evaluation tools (Mac, forward-only):

```bash
(cd packages/SpeakerDiarizationRuntime && swift build -c release)   # builds hs-diarize: engines pyannote, sortformer-high, fused
python3 tools/diarization_test/evaluate.py data/test_signals/diarization_v2   # one table over all windows
(cd packages/HearingSenseKit && swift run hs-semantic-eval recap --split dev) # summary checks on synthetic scenes
swiftc -O tools/diarization_test/simulate_room.swift -o /tmp/simulate_room    # reverberation, noise, automatic gain
```

More commands: `docs/PROJECT_HANDOFF.md` §10. Results so far: `docs/DIARIZATION_V2_NOTES.md`.

## 5. The iPhone

1. Sign in to Xcode with the Apple ID of the development team, connect the iPhone 17 by cable,
   trust the Mac, enable Developer Mode.
2. Build and install (replace `<UDID>`; `xcrun devicectl list devices` shows it):

   ```bash
   xcodebuild build -project apps/ios/HearingSense.xcodeproj -scheme HearingSense -destination 'platform=iOS,id=<UDID>' -derivedDataPath /tmp/hs-dd -allowProvisioningUpdates
   xcrun devicectl device install app --device <UDID> /tmp/hs-dd/Build/Products/Debug-iphoneos/HearingSense.app
   ```

3. Launching for a test (Debug builds; the phone must be unlocked):

   ```bash
   xcrun devicectl device process launch --device <UDID> --terminate-existing org.hearingsense.HearingSense \
       --hs-export-diagnostics --hs-autostop-after 200 --hs-audio-policy builtin-mic-measurement \
       --hs-test-mode locked --hs-test-allow microphone,transcription
   ```

   The device test mode gives the real microphone only to a start a person makes: tap Start
   Listening. `--hs-autostart` starts with synthetic audio. Reports are read with
   `xcrun devicectl device copy from --device <UDID> --domain-type appDataContainer --domain-identifier org.hearingsense.HearingSense --source Documents/<file> --destination <file>`:
   `hearing-sense-diagnostics.txt` (metadata only), `hearing-sense-diarization-selftest.txt`,
   `hearing-sense-diarization-engines.txt`, `hearing-sense-diarization-mictest.txt`.
4. Speaker self-tests on the phone read their audio from `Documents/diarization-test` and
   `Documents/diarization-test-v2` (copy the recordings there with `devicectl device copy to`): `--hs-diarization-selftest`,
   `--hs-diarization-engines`, `--hs-diarization-mictest <default|measurement> --hs-mic-test-file <window>`.
5. Rules that hold for device tests (`CLAUDE.md`): the student authorizes microphone tests in
   chat; test audio is played once and announced first; no audio or transcript text is stored.

## 6. Working with an agent

`CLAUDE.md` and `.claude/agents/` are in Git. The agent's memory files and the tool that drives
the iPhone's screen from the Mac are per machine and are set up again there; the facts an agent
needs are in `CLAUDE.md`, this file and `docs/DIARIZATION_V2_NOTES.md`.

## 7. Where the work stands

`docs/DIARIZATION_V2_NOTES.md`, sections "Not done yet" and the last dated sections. In short
(2026-12-17): fused engine (Sortformer with pyannote filling in), word-level cuts, background
voices by level, fixed-gain input policy as the default on this branch; open are word attribution
under reverberation, the held-out summary scenes (negations), the listener's own voice, and the
check of media playback on AirPods with the fixed-gain policy.
