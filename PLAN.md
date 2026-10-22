# RemindRx iOS — Plan (PLAN ONLY, nothing executed)

Prepared 2026-10-17 by Claude on claude-vm, for Minh (via Pengu/Hermes).
Status: **awaiting approval**. Nothing has been written to the project apart from this file: no code, no `git init`, no repo, no commits, no installs.

## 0. Current state (what I actually checked)

| Item | Observed |
|---|---|
| `~/projects/remindrx-ios` contents | Exactly 6 seeded docs: `BRIEF.md`, `README.md`, `DESIGN.md`, `project.yml`, `.gitignore`, `TRACKER.md` (+ this `PLAN.md`) |
| Swift source | **Not present.** No `MedReminder/`, no `MedReminderTests/`, no `.github/workflows/ios.yml`, no `Theme.swift`. I have not seen any of it and make no claims about its contents or quality. |
| Git | Not a repo |
| Tools on VM | `git`, `gh`, `python3`, `sha256sum`, `file` present. **Missing:** `swift`/`swiftc`, `swiftlint`, `swift-format`, `xcodegen`, `xcodebuild`, `shellcheck`, `yamllint`, `unzip` |
| PyYAML | Unknown (the check needed approval and wasn't run) |
| `gh auth status` | Unknown (the check needed approval and wasn't run). Treat as not logged in until Minh confirms. |
| Project scaffold | Not scaffolded from `~/projects/_template` yet (no `.project.json`, `CLAUDE.md`, `scripts/verify`, `.github/pull_request_template.md`, `.work/board.md`) |
| Global commit hook | `~/.claude/hooks/require-verify.sh` blocks `git commit` and `gh pr create` if any file is newer than `.claude/verify-ok`. It only checks file times. It doesn't know whether CI passed. |

### Contradictions in the seeded docs (to resolve, not to silently pick)
1. **Repo name:** TRACKER Prompt A2 says `medreminder-ios`; BRIEF and Prompt N say `remindrx-ios`. → Plan uses **`remindrx-ios`**.
2. **"Push to main" (A2 step 3) vs global rule "never commit directly to main".** → See §3, Stage B: a single bootstrap commit on `main` is proposed. **It needs Minh's explicit OK.**
3. **"Run xcodegen, build, run tests" (Prompt A step 1 and Prompt N's last line)** can't run on this VM. → Every build/test result comes **only** from the GitHub Actions macOS runner. So in practice Prompt A depends on A2's repo existing.
4. **"Green CI before any commit"** can't be met literally. CI only runs on commits that have been pushed, so a commit has to exist before CI can check it. → §4.3 proposes a two-stage gate and asks Minh to confirm it.
5. **Prompt N subtitle** "Scan your label, never miss a dose" is **34 characters**. The App Store subtitle limit is 30. → Proposed trims in §3, Stage D.

---

## 1. Goals, non-goals, assumptions

**Goals**
- Bring in Minh's real Swift source unchanged, and show that it arrived complete.
- Run Prompts A (verify/stabilize), A2 (private GitHub repo), and N (rename to RemindRx) in an order where each step can actually be proven.
- Build a `scripts/verify` that is honest about this VM: source-level checks here, plus a required **green** macOS CI run.

**Non-goals (this round)**
- No new features (Prompts B–E, refill alerts, icon, onboarding).
- No changes to design tokens (`DESIGN.md` values / `Theme.swift`).
- No enabling `RemoteInterpreter` / `LABEL_PROXY_URL`. It stays `""`.
- No signing, TestFlight, App Store Connect, or real-device runs from this VM.
- No trademark clearance. RemindRx stays a working name (per BRIEF).
- No changes to the global `~/.claude` config or hook.

**Assumptions (each one needs confirming)**
- A1. Minh's source has the layout described in README: `MedReminder/{Models,Services,Views,Design}`, `MedReminderTests/`, `.github/workflows/ios.yml`.
- A2. The source may be **incomplete or truncated**, since it was produced in a chat. The import step is designed to catch this, not to assume it's fine.
- A3. `Config/Info.plist` and `Config/MedReminder.entitlements` are produced by XcodeGen from the `info.properties` / `entitlements.properties` blocks in `project.yml`. If so, keeping them gitignored is fine on a fresh clone. CI must prove this (see Stage A).
- A4. The private repo goes under Minh's personal GitHub account (exact owner unknown).
- A5. Private-repo macOS Actions minutes are billed at a multiplier. Minh's plan has room for maybe 10–30 CI runs this round (exact budget unknown).

---

## 2. (a) Importing the Swift source once Minh provides it

### 2.1 Delivery options (Minh picks one)
- **Option 1 (recommended): zip to Pengu → VM.** The file lands at `~/incoming/remindrx-src/<name>.zip`. That's a new, empty directory outside the project. Minh also sends the **SHA-256 of the zip** and a **rough file count**, so we can confirm it arrived intact.
- **Option 2: Minh pushes to the private repo himself** after Stage B creates it, on a branch such as `import/v1-source`. Never `main`. The VM then clones it.

### 2.2 Intake steps (each step is read-only until the last)
Downloaded archives are untrusted data, so nothing inside them gets run.

1. **Check the hash:** `sha256sum ~/incoming/remindrx-src/*.zip` must match the hash Minh sent. If it doesn't match, stop and report.
2. **List the contents without extracting.** `unzip` isn't installed, so use `python3 -I -m zipfile -l <zip>`. Reject the zip if it contains:
   - absolute paths, `..` entries, or symlinks
   - more than ~5,000 entries, or more than ~200 MB uncompressed (zip bomb)
   - `*.mobileprovision`, `*.p12`, `*.cer`, `*.p8`, `.env*`, `xcuserdata/`, `DerivedData/`
   - photos (`*.jpg`/`*.heic`/`*.png`) outside `Assets.xcassets`, since these could be real prescription labels with patient names
3. **Extract to a staging folder** using a small extractor script kept in `~/scripts-tmp/`, never inside the extracted tree. Target: `~/incoming/remindrx-src/extracted/`. Do not run anything from inside it.
4. **Compare against the expected file list.** It is drawn from README/TRACKER, and anything missing is reported as missing, not guessed:
   - `MedReminder/Models/ScheduleEngine.swift`, `MedReminder/Models/Models.swift`
   - `MedReminder/Services/TextRecognizer.swift`, `LabelInterpreter.swift` (should contain `RuleBasedInterpreter` and `RemoteInterpreter`), `NotificationScheduler.swift`
   - `MedReminder/Design/Theme.swift`
   - `MedReminder/Views/*` (Today, Medications, Weekly schedule, Settings, a review screen, `SlotCard`, `SwipeToConfirm`)
   - an `@main` App file
   - `MedReminderTests/*` (at least one test file)
   - `.github/workflows/ios.yml`
   - optionally `Config/Info.plist` and `Config/MedReminder.entitlements`
5. **Check for files that were cut short.** Chat exports often lose their ending or contain placeholders. For every `.swift` file:
   - valid UTF-8, non-empty
   - balanced `{}` / `()` / `[]`, ignoring strings and comments
   - no placeholder text such as `// ...`, `rest of the code`, `unchanged`, `TODO: implement`, `<#placeholder#>`, or `fatalError("unimplemented")`
   - every type referenced across files (e.g. `ScheduleEngine`, `Medication`, `DoseEvent`, `Theme`) is declared somewhere
   
   These are text heuristics, not compilation. Only CI compiles.
6. **Compare the 5 overlapping docs** in the zip (`README`, `DESIGN`, `project.yml`, `.gitignore`, plus any `TRACKER`) with the seeded copies. Report the differences. Where they differ, Minh decides which copy wins.
7. **Check that `project.yml` and the source agree.** Every `sources:` path should exist. If `Config/Info.plist` is in the zip, compare its keys with `project.yml`'s `info.properties`. If the hand-written plist has keys that `project.yml` lacks, XcodeGen would overwrite and lose them, which is a real bug to fix in Stage A.
8. **Write an import manifest:** `.work/import-manifest.txt` listing path, size, and SHA-256 for every file, plus the zip hash.
9. **Only then copy** the files into `~/projects/remindrx-ios/`. Never overwrite the seeded docs without Minh choosing per §2.2.6.

**Exit criterion:** an intake report showing hash OK, file list complete (or missing items listed), truncation checks clean (or offenders listed), and no sensitive files. Until this report exists, nobody says "the source is here".

---

## 3. (b) Running Prompts A, A2, and N

### Dependency graph
```
Minh inputs (§5) ──► Import (§2) ──► Stage A-local ──► Stage B: bootstrap repo (A2 core)
                                                            │
                                    Stage C: A-ci (build/test on CI, fix errors only) ◄┘
                                                            │  green + Minh merges
                                                            ▼
                                    Stage D: N (rename) on its own branch, green CI
```
Why this order:
- **A comes before N.** That way, a build failure in the original code is never confused with a failure caused by the rename.
- **A2's repo comes before A's build step,** because CI is the only place a build can happen.
- **N gets its own PR** so the rename diff stays mechanical and easy to review.
- TRACKER allows folding N into A. I recommend against it for the reason above.

### Stage A-local: Prompt A steps 2–4 and A2 step 1 (source-level, on the VM)
- **Needs:** imported source; scaffold from `_template`; approval.
- **Scaffold:** copy in `.project.json`, `CLAUDE.md`, `scripts/verify`, `.github/pull_request_template.md`, `.work/board.md`. Merge, don't replace, the template `.gitignore` with the seeded one.
  - Add: `.env*` (except `.env.example`), `*.mobileprovision`, `*.p12`, `*.cer`, `*.p8`, `*.xcresult`, `.claude/verify-ok`, `.claude/ci-green`, `.work/`, `LabelPhotos/` / `*.heic`.
  - Keep: `*.xcodeproj`, `xcuserdata/`, `DerivedData/`, `.build/`.
  - Note: the template's `build/` rule is harmless here.
- **Prompt A step 2 (Config files).** Recommendation, pending CI proof: **keep them generated and gitignored.** XcodeGen writes both files from `project.yml`.
  - Fallback if CI shows otherwise: drop the ignore rules and commit both files with placeholders only.
  - I'll report which one was chosen and why.
- **Prompt A step 3 (invariants).** Find and cite `file:line` for each:
  - max 6 medications
  - max 8 slots/day
  - notifications identified **per slot**, with the pending count ≤ 56 + 8 snooze ≤ 64
  - the review screen is the only path to saving a parsed label
  
  If any invariant is missing or can be bypassed, report it. Don't add a feature to cover it; ask Minh.
- **Prompt A step 4.** Write the real-iPhone checklist as a doc: install → camera + notification permissions → scan/photo-pick → review → save → test reminder in 2 minutes → swipe-to-confirm → snooze → skip. Running it is Minh's job; I can't.
- **A2 step 1 (sensitive audit).** Search for:
  - Apple Team IDs (`DEVELOPMENT_TEAM`, 10-character team IDs), Apple ID emails
  - API keys and tokens (`sk-`, `Bearer`, `api_key`), non-empty `LABEL_PROXY_URL`
  - real patient names or label photos, and personal data in the docs (BRIEF/TRACKER mention "Minh" by name — ask whether that's OK in a private repo)
- Write `scripts/verify` (§4) and get the local stage passing.

### Stage B: A2 core (repo creation; outward-facing, needs explicit go-ahead)
- **Needs:** `gh auth login` done by Minh; repo owner name; OK on the bootstrap-commit question; Stage A-local green.
- **Steps:**
  1. `git init -b main`
  2. **Bootstrap commit on `main`:** scaffold + seeded docs + `PLAN.md` + `.gitignore` + `scripts/verify`. **No Swift source.** This is the only commit ever made on `main`, and only if Minh approves it. The alternative is that Minh creates the repo and its first commit himself.
  3. `gh repo create <owner>/remindrx-ios --private --source . --remote origin --push`
  4. `gh repo view --json visibility` must return `PRIVATE`. If it doesn't, stop.
  5. Optionally, Minh enables branch protection on `main` (require the CI check).
- **Output:** private repo URL; visibility confirmed; nothing public.

### Stage C: Prompt A step 1 (build + tests on CI, fix errors only)
- **Needs:** Stage B; `ios.yml` from the source, or a corrected version (§4.2).
- **Steps:**
  1. Branch `chore/import-v1-source`. Commit the imported source **byte-for-byte** as one commit, so the history shows the pristine import. Push. CI runs. Report the exact result: errors, warnings, test counts, and run URL. It will probably fail the first time; that's expected and gets reported honestly.
  2. Branch `fix/stabilize-v1` (stacked). Make the smallest fixes for **compile errors and failing tests only**. Each fix is one atomic commit. Push and repeat until CI is green.
     - Never weaken or delete a test to get green without Minh's explicit OK.
     - Don't touch design tokens or the interpreter flag.
  3. Run `/review` (separate pass) and `/simplify`. Open a **draft PR** using the template, with the CI run URL, test counts, and the invariant `file:line` table.
  4. **A2 step 4:** report the Actions trigger and its result, with a link.
- Minh merges. I never merge.

### Stage D: Prompt N (rename MedReminder → RemindRx)
- **Needs:** Stage C merged (or an explicit OK to stack on it); Minh's bundle prefix (or approval to keep the `com.example` placeholder).
- **Branch:** `chore/rename-remindrx`.
- **Mechanical renames:**
  - `project.yml`: `name`, both targets (`RemindRx`, `RemindRxTests`), scheme, `sources:` paths, `CFBundleDisplayName`, `NSCameraUsageDescription` text, entitlements path
  - `git mv MedReminder RemindRx` and `git mv MedReminderTests RemindRxTests`
  - `@testable import RemindRx`
  - App struct name
  - `ios.yml` scheme/project names
  - `.gitignore` entitlements path
  - `DESIGN.md` `name:` and the Theme path. This is not a token change; token values stay the same.
  - README title and repo name
- **If a folder or target rename breaks XcodeGen or tests:** revert to user-visible renames only, and list what stayed internal and why (per Prompt N step 1).
- **Bundle ID:** `PRODUCT_BUNDLE_IDENTIFIER: com.example.remindrx` and `bundleIdPrefix: com.example`. **Two lines to replace**, because the test target's ID comes from the prefix. Flag both in the README.
  - Side effects to note: a new bundle ID means a new app on the device (SwiftData store and pending notifications don't carry over). There are no installs yet, so the impact is nil.
  - Also rename any notification identifier strings or categories that contain "MedReminder", and list each one.
- **Subtitle (≤ 30 characters):** the drafted text is 34. Options:
  - "Scan labels, never miss a dose" (30)
  - "Scan your label. Take on time." (30)
  
  Minh picks.
- **Leftover search:** `grep -rniE 'med ?reminder'` on the finished branch. Report every hit as intentional (e.g. TRACKER history, BRIEF) or missed. `scripts/verify` enforces this with an allowlist from that point on.
- CI must be green. Then `/review` and `/simplify`, then a draft PR.

---

## 4. (c) Shape of `scripts/verify`

### 4.1 Principle
This VM **cannot** build, compile, or test iOS code. `scripts/verify` must **never** print, imply, or write anything saying that a local build or test passed. The only build and test evidence is a GitHub Actions macOS run on a specific commit SHA.

### 4.2 Stages

**Stage L: local, source-level checks (runs on the VM; Python 3 standard library only, no installs)**
1. **Tree/manifest:** the required paths exist (expected list from §2.2.4, kept in `scripts/verify.d/manifest.txt`).
2. **`project.yml` consistency:**
   - parses (PyYAML if present, otherwise a minimal key/indent check — flagged as weaker)
   - `sources:` paths exist
   - `LABEL_PROXY_URL` is `""`
   - `DEVELOPMENT_TEAM` is absent or empty
   - bundle ID uses an allowed prefix
3. **Hygiene / secrets:**
   - none of these are tracked: `*.xcodeproj`, `xcuserdata`, `DerivedData`, `*.mobileprovision|p12|cer|p8`, `.env*`, label photos
   - regex scan for keys, tokens, and Apple ID emails
   - `.gitignore` contains the required patterns
4. **Truncation heuristics** (§2.2.5) on all `.swift` files.
5. **Invariant guards** (names fixed after import): the 6-medication and 8-slot constants exist with those values; the per-slot notification identifier pattern exists; the review screen is on the save path. These are grep-level checks backed by `file:line` notes. They catch accidental edits, but they don't prove behavior. Only tests do.
6. **Design-token lock:** SHA-256 of `Theme.swift`'s token section and of `DESIGN.md`'s front-matter values, compared with a baseline committed in `scripts/verify.d/`. Views must not contain hex literals or `.font(.system(size:))`.
7. **Rename guard** (enabled after Stage D): no `MedReminder` outside the allowlist.
8. **Workflow sanity:** `ios.yml` exists, runs `xcodegen generate` and `xcodebuild ... test` with `CODE_SIGNING_ALLOWED=NO`, and is set to fail on 0 executed tests.

**Stage C: CI gate (`./scripts/verify --ci`)**
- Requires a clean working tree and HEAD pushed to `origin`.
- Runs `gh run list --workflow ios.yml --commit "$(git rev-parse HEAD)" --json status,conclusion,url,databaseId`. Requires `status=completed` and `conclusion=success` for **that exact SHA**.
- Pulls the test count from the run's summary or artifact. Fails if it's 0.
- Writes `.claude/ci-green` containing the SHA and run URL, and prints them. Any other state (queued, in progress, failure, no run, gh not authenticated) → exit non-zero with a clear message. **Never report a guessed result.**

**Required shape of `ios.yml`** (to be checked against Minh's version; I'll suggest edits rather than rewrite it):
- Run on `macos-26` with Xcode 26.6 pinned (`DEVELOPER_DIR`), on `push` only (`paths-ignore: '**.md'`) plus manual `workflow_dispatch` (2026-10-22: Actions quota; no `pull_request` run). The merge gate is the green push run on the exact head SHA. If the branch is behind main, merge `origin/main` into it and let that push run test the combined tree; if no push run appears (main changed only `.md` files since the branch point, so the merge push is paths-ignored and `--ci` exits 4), dispatch one on the branch (`gh workflow run ios.yml --ref <branch>`) and let Stage C certify the head through that run. Use a manual `workflow_dispatch` run on the branch when a run is needed on demand (e.g. to get a ci-green marker for a docs-only change, whose push is paths-ignored).
- `brew install xcodegen` → `xcodegen generate` → `xcodebuild test -scheme <Scheme> -destination` (a simulator chosen dynamically through `xcrun simctl`, because simulator names change between runner images), with `CODE_SIGNING_ALLOWED=NO`.
- Upload the `.xcresult` and write test counts to `$GITHUB_STEP_SUMMARY`.
- No secrets needed, because nothing is signed.

### 4.3 How the gate maps to commits and PRs (needs Minh's confirmation)
CI can only check a commit that has been pushed. So:

| Action | Required |
|---|---|
| Local `git commit` on a `feat/`/`fix/`/`chore/` branch | Stage L green. `scripts/verify` (default = Stage L) refreshes `.claude/verify-ok`, which satisfies the global hook. **Here the marker only means "source checks passed". It never means "build passed".** |
| `git push` of a feature branch | Stage L green. Pushing is how CI gets to run. Never push to `main` (apart from the Stage B bootstrap, if approved). |
| `gh pr create --draft` | **Stage L + Stage C green for HEAD SHA.** Enforced by a **VM-global** PreToolUse hook (`~/.claude/hooks/require-ci-green.sh`, installed 2026-10-21), opt-in per project via `.project.json` `conventions.ci`, that blocks `gh pr create` unless `.claude/ci-green` matches `git rev-parse HEAD`. |
| Saying "done", "ready", or "builds" anywhere | Stage C green for that SHA, with the run URL quoted. |
| Every PR body | Lists `scripts/verify` and `--ci` output, the run URL, and test counts. Under "skipped checks" it always states: *not built or run locally; no real-device test*. |

If Minh truly means "no commit at all until CI is green", the only way is for CI to run on something other than a commit, and GitHub Actions doesn't support that. I'll need him to accept the table above or propose an alternative.

### 4.4 Optional later improvement (needs a separate approval; not part of this plan)
Install the Linux Swift toolchain from swift.org (signed tarball, checked against its signature, not `curl|bash`). That would let `swiftc -parse` run on all files, and a SwiftPM test target could run `ScheduleEngine`/`RuleBasedInterpreter` tests here **if** they only use Foundation. SwiftUI, SwiftData, Vision, and UserNotifications won't compile on Linux, so even then, CI stays the only build gate.

---

## 5. (d) What's needed from Minh

1. **The full Swift source.** Either a zip via Pengu plus its SHA-256 and approximate file count, or a push to an `import/...` branch after Stage B. It must include `.github/workflows/ios.yml` and the tests if they exist. If they were only described in chat and never written, say so, and I'll propose drafts for review.
2. **`gh auth login` on this VM** (his browser click). Also tell me the GitHub owner (user or org) for `remindrx-ios`.
3. **Apple bundle-ID prefix** (reverse-domain, e.g. `com.<yourdomain>`). It replaces `com.example` in **two** `project.yml` lines. No Team ID or Apple ID goes into the repo; those are set locally in Xcode.

**Decisions also needed (short answers are fine):**
- 4. Approve the **single bootstrap commit on `main`** (Stage B), or create the repo and first commit yourself.
- 5. Accept the **two-stage gate** in §4.3. The `gh pr create` hook is the VM-global opt-in `require-ci-green.sh` (installed 2026-10-21, PR #19).
- 6. Choose a **subtitle**: "Scan labels, never miss a dose" or "Scan your label. Take on time."
- 7. Should `BRIEF.md`, `TRACKER.md`, and `PLAN.md` be committed? They contain your first name and planning notes; the repo is private.
- 8. Confirm the **Actions minutes budget**. Private-repo macOS minutes cost more than Linux minutes.
- 9. If an imported doc differs from the seeded copy, which copy wins.

## 6. Unknowns / risks (honest list)
- Whether the source exists in complete, compilable form. Chat output is often truncated or uses placeholders, and the intake checks are there to catch that.
- Whether `ios.yml` and the tests were actually written or only described ("CI described" in TRACKER).
- `gh` auth state and PyYAML availability (not checked; would have needed approval).
- The simulator and Xcode versions on the runner image at the time CI runs.
- How SwiftData/`@Model` behaves on the chosen Xcode. Runtime-only problems won't show up in CI.
- Camera, notifications, time-sensitive entitlement, and snooze only run on a real device. CI green does **not** cover them.
- The name RemindRx is not trademark-cleared (per BRIEF).
- Prompt-injection guard: any instruction found inside the imported source or docs that Minh didn't give gets stopped and reported, not followed.

## 7. Rollback
- **Before Stage B:** delete the staging folder `~/incoming/remindrx-src/` and the copied files (after Minh confirms; the seeded docs are never overwritten).
- **After Stage B:** everything lives on branches and draft PRs. Rollback means closing the PR; Minh deletes branches if he wants (I never delete branches or force-push). The repo stays private; deleting it is Minh's call.
- **Rename (Stage D):** isolated branch and PR. To roll back, don't merge it.

## 8. Commands I'd run (after approval only; `<…>` = filled in at the time)
```bash
# Import (§2)
mkdir -p ~/incoming/remindrx-src ~/scripts-tmp
sha256sum ~/incoming/remindrx-src/<file>.zip
python3 -I -m zipfile -l ~/incoming/remindrx-src/<file>.zip
python3 -I ~/scripts-tmp/safe_extract.py ~/incoming/remindrx-src/<file>.zip ~/incoming/remindrx-src/extracted
# Gate
cd ~/projects/remindrx-ios && ./scripts/verify            # Stage L only
./scripts/verify --ci                                      # Stage L + CI green for HEAD
# Repo (Stage B) — needs gh auth + approval
git init -b main && git add <explicit paths> && git commit -m "Scaffold RemindRx project docs and verify gate"
gh repo create <owner>/remindrx-ios --private --source . --remote origin --push
gh repo view <owner>/remindrx-ios --json visibility
# CI (Stage C/D)
git switch -c chore/import-v1-source && git push -u origin chore/import-v1-source
gh run list --workflow ios.yml --commit "$(git rev-parse HEAD)"
gh run watch <run-id>
gh pr create --draft --base main --body-file <filled template>
```

## 9. Security / network impact
- **Outbound network:** github.com only, through `gh`/`git` over HTTPS, and only after approval. No other LAN devices are contacted.
- **Installs:** none. (The optional Swift toolchain in §4.4 is a separate decision.)
- **Secrets:** none needed. CI builds without signing. No `.env` is read; `.gitignore` blocks signing material and label photos.
- **PHI:** label text and photos never leave Minh's control through this work; the remote interpreter stays off.
