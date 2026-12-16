# Hearing Sense — project rules for agents

Hearing Sense iOS 2.0: an iPhone app that keeps people wearing noise-cancelling headphones aware of
their surroundings, fully on device. Read `README.md`, then `docs/PRODUCT_ARCHITECTURE_FINAL.md` and
the top of `docs/PROJECT_HANDOFF.md`.

## Repository

- `main` holds Windows 1–9 and the Window 10 work. Older work is in the `archive/*` tags. Documents
  written before 2026-11-08 name branches and `.claude/worktrees/...` folders that no longer exist.
- Remote: `origin` = `github.com/Vicsbank/HearingSense` (**public** since 2026-11-22). Everything
  pushed is published: commit with the GitHub noreply author address used in the existing history
  (not the address in the local Git config), and keep absolute paths of this Mac out of committed
  files (`docs/COMMIT_HASH_MAP.md`).

## Parallel sessions (the student's rule, 2026-12-15)

- One **coordinating session** assigns tasks to the other sessions, and alone merges into `main`,
  pushes and installs the Release build on the iPhone 17. It does this without asking the student.
  Other sessions do not commit to `main`, push, or install a Release build.
- Every assigned task runs on its own branch in its own worktree beside the repository, never in
  the main checkout: `git worktree add ../HearingSense-<feature> -b <feature>` (from the repository
  root). The session edits and commits only there. Not-in-Git assets (`data/`,
  `packages/RuntimeDependencies/`) are linked or copied into the worktree, never moved.
- When a session reports its task done, the coordinator builds the branch and runs the full tests
  (`swift test` in `packages/HearingSenseKit`, the app build, and the UI tests the change touches).
  Only if all pass: merge into `main`, push, install one Release build on the iPhone 17. If
  anything fails, nothing is merged; the session that owns the branch fixes it.
- After the merge: confirm that every change on the branch is committed and contained in `main`
  (`git status` clean in the worktree, `git branch --merged main` lists it), then remove the worktree
  (`git worktree remove`) and delete the branch. Never remove a worktree with uncommitted or
  unmerged work.
- No two sessions edit the same file at the same time; the coordinator assigns tasks with
  non-overlapping files.
- Not in Git: `data/`, the Qwen checkpoint, `packages/RuntimeDependencies/` (patched MLX sources,
  from `tools/prepare_qwen_runtime.py`), build folders and `.venv/`.

## Hard constraints

- **No model training or fine-tuning** without a separate approval request (model and dataset, M1 Max
  time estimates, resources, expected benefit, checkpoint plan, the student's maximum time).
  Forward-only inference, evaluation and model inspection are allowed.
- The Mac (M1 Max, 32 GB) is the student's daily school computer: no long or background workloads
  without approval; large downloads need approval with sizes shown.
- Do not delete, move or overwrite research assets (`models/`, `results/`, `data/`, `docs/` reports,
  `ml/`, `src/`, `tools/`).
- Do not fabricate results. Label evidence as Mac, Simulator or physical iPhone; never claim device
  validation from the Simulator.
- No access to the physical iPhone, and no microphone recording or transcription of real
  conversations, without the student's authorization in chat.
- Apple-native frameworks first; no new third-party dependencies without a reason.
- Communicate with the student in Chinese; code, comments and docs in English.

## Privacy

No audio is stored or uploaded. Raw transcript text never goes to logs, diagnostics, exports,
committed fixtures or reports; use synthetic sentences in tests.

## Build and test

```bash
cd packages/HearingSenseKit && swift test
xcodebuild build -project apps/ios/HearingSense.xcodeproj -scheme HearingSense -destination 'platform=iOS Simulator,name=iPhone 17'
```

More commands in `docs/PROJECT_HANDOFF.md` §10.

## Summary postprocessing subagent

`summary-postprocessing-xhigh` (`.claude/agents/summary-postprocessing-xhigh.md`; edit tools only, no shell).

Delegate to it whenever a task involves:

- implementing or changing summary postprocessing logic (grounding checks, semantic-equivalence
  checks, restatement, fail-closed fallbacks);
- reviewing such code, or reviewing a summarizer's outputs for hallucination risk;
- deciding what transcript-derived data may be logged, exported or persisted.

Do not delegate Qwen runtime integration, Swift wiring or UI, builds, test runs, the Simulator, Git or
coordination. Each brief names the goal, the exact files the subagent may edit, the call sites to
read and the invariants to keep.

Several edit-capable subagents may run at the same time (the student's decision, 2026-12-15) as long
as no two of them, and not the main agent, edit the same file. Before delegating, check
`git status --short` for uncommitted changes in the files a subagent may edit. After it returns,
review the `git diff`, then build and test before accepting.
