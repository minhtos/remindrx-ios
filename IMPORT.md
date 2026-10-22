# RemindRx iOS — Import intake report

Run: 2026-10-17, Claude on claude-vm, per PLAN.md §2.2 (import stage only). This replaces the earlier
BLOCKED / NOT RUN version, whose source `/tmp/tmm.zip` was unreadable from the sandbox.
Source: `~/incoming/remindrx-src/tmm.zip` (37,373 bytes).
Expected SHA-256: `b81c7872d7104b3c0eae16deb2168d22cd115485f11c7c8625f5d720773c2fa2`.

No git init, no repo, no commits, no pushes, no rename. No Swift code written or changed.

## Result: INTAKE PASSED → imported byte-for-byte. `scripts/verify` Stage L: **FAIL (1 check)**

| # | Check | Result |
|---|---|---|
| 1 | SHA-256 re-verify | **PASS** |
| 2 | Listing safety | **PASS** |
| 3 | Inventory vs expected | **PASS** |
| 4 | Truncation / placeholder heuristics | **PASS** |
| 5 | Type cross-references | **PASS** |
| 6 | project.yml ↔ source agreement | **PASS** |
| 7 | Config/ gap | **FINDING (confirmed absent)** → resolved by decision (a), see below |
| 8 | FollowUpPlanner discrepancy | **FINDING** → flagged for README/TRACKER; nothing rewritten |
| 9 | Seeded-doc archive + diffs | **PASS** (all 4 byte-identical; archived) |

How it ran: tools are in `.work/tools/` (outside the extracted tree). Every Python call used
`python3 -I`. Nothing from the zip was executed. Extraction went to a fresh
`~/incoming/remindrx-src/extracted/`, using only regular files and dirs, with path-escape checks.
`python3 -m zipfile`, `zipdetails` and `busybox unzip` all needed approval this session, so the
listing was done by `.work/tools/zip_inspect.py` (stdlib `zipfile`, read-only).

### 1. SHA-256: PASS
`sha256sum` gave `b81c7872…0c2fa2`, an exact match.

### 2. Listing safety: PASS
32 entries (10 dirs, 22 files). Checked, with 0 problems found:
- absolute paths, `..`, symlinks (unix mode bits: all `0o100666` files / `0o40777` dirs), encrypted entries, duplicate names
- entry count (32, limit 5000), uncompressed total (91,412 B, limit 200 MB), per-entry compression ratio (max ~3.4×, limit 100×)
- CRC (`testzip`)
- forbidden types: `*.mobileprovision|p12|cer|p8`, `.env*`, `xcuserdata/`, `DerivedData/`, `*.xcodeproj/`, `jpg/jpeg/heic/png`

### 3. Inventory: PASS
22 files, 91,412 bytes, all under the `tmm/` prefix. Matches the expected 14 app Swift + 3 test Swift + ios.yml + 4 docs.

| Path (minus `tmm/`) | Bytes | SHA-256 (first 12) |
|---|---:|---|
| `.github/workflows/ios.yml` | 344 | 8c66725bc55b |
| `.gitignore` | 105 | c0291bd966b3 |
| `DESIGN.md` | 2597 | f59104ee9bdb |
| `README.md` | 2635 | 32400d4a9182 |
| `project.yml` | 1183 | 179d24d242ad |
| `MedReminder/App/MedReminderApp.swift` | 1775 | d1546ced9c2d |
| `MedReminder/Design/Theme.swift` | 4009 | 4b22f005780d |
| `MedReminder/Models/FollowUpPlanner.swift` | 4232 | 3a823cbdd433 |
| `MedReminder/Models/Models.swift` | 6958 | 6bb879c46189 |
| `MedReminder/Models/ScheduleEngine.swift` | 4895 | 49d901a39fb3 |
| `MedReminder/Services/LabelInterpreter.swift` | 8116 | df0e5dd960f2 |
| `MedReminder/Services/NotificationScheduler.swift` | 9488 | b71cae431f51 |
| `MedReminder/Services/TextRecognizer.swift` | 3433 | 7f5352325e88 |
| `MedReminder/Views/AddMedicationView.swift` | 4888 | 4f8fca92914a |
| `MedReminder/Views/MedicationFormView.swift` | 6449 | 5cd378d17698 |
| `MedReminder/Views/MedicationsView.swift` | 4897 | a07acc2b03dc |
| `MedReminder/Views/SettingsView.swift` | 4070 | 581556559778 |
| `MedReminder/Views/SwipeToConfirm.swift` | 2328 | 5898afc250bf |
| `MedReminder/Views/TodayView.swift` | 9693 | edfc128ec281 |
| `MedReminderTests/FollowUpPlannerTests.swift` | 3312 | 1398f33de0f5 |
| `MedReminderTests/LabelInterpreterTests.swift` | 2500 | 9d87e56f0a5a |
| `MedReminderTests/ScheduleEngineTests.swift` | 3505 | 266e61a8f853 |

Full hashes are in `scripts/verify.d/manifest.txt`.
- Swift per folder: App 1, Design 1, Models 3, Services 3, Views 6, Tests 3. That is 17 files and 2,035 lines.
- Test methods: ScheduleEngine 14, LabelInterpreter 16, FollowUpPlanner 8, so **38 total**. This count comes from the text, not from running anything.
- No `Config/`, no `Assets.xcassets` (so no app icon, consistent with Roadmap), no `.xcodeproj`.
- PLAN §2.2.4 expected files: all present. The review screen is `MedicationFormView` (used by Add and Edit). `SlotCard` lives in `TodayView.swift`. The weekly schedule is `WeeklyScheduleView` in `MedicationsView.swift`. `@main` is in `MedReminderApp.swift`.

### 4. Truncation / placeholders: PASS
For all 17 `.swift` files:
- valid UTF-8, non-empty
- `{}`/`()`/`[]` balanced, with comments and string literals stripped by a small Swift-aware lexer (handles `"""`, `#"raw"#`, nested quotes inside `\( )`)
- no unterminated strings
- no `// ...`, bare `...`, "rest of the code", "unchanged", TODO/FIXME, `<#…#>`, `fatalError("unimplemented")` or "implement me"
- every file ends with `}` and a trailing newline

**I checked that the heuristics catch problems** (`.work/tools/selftest_heuristics.py`). A half-cut file, a dropped final brace, `// ...`, `fatalError("unimplemented")`, a TODO stub and an unterminated string are each flagged. Braces inside strings and nested quotes in interpolation correctly don't trip them. These are text heuristics only. Nothing was compiled.

### 5. Type cross-references: PASS
- 46 top-level project types, plus 9 nested ones (`Theme.Palette/Space/Radius/Size/Font`, `MealTimes.Key`, `FollowUpSettings.Key`, `SlotCard.Phase`, `DocumentCamera.Coordinator`, `RemoteInterpreter.Response`).
- No duplicate top-level declarations.
- Every capitalised identifier is either declared in the project or on a curated Apple SDK allowlist. 0 unresolved names remain. The first pass flagged `ToolbarItem` and `State(initialValue:)`; both are SwiftUI and were added to the allowlist.
- All 3 test files `@testable import MedReminder`, which matches the app target name.
- Key cross-file links all resolve, e.g. `ParsedLabel` (Services) ← `MedicationDraft.init(parsed:)` (Models), `FollowUpSettings` ← `MealTimes.defaultsDictionary`, and `Rescheduler` ← App and 4 views.

### 6. project.yml ↔ source: PASS (parsed with PyYAML, which is installed)
- Targets: `MedReminder` (application, `sources: [MedReminder]`) and `MedReminderTests` (`sources: [MedReminderTests]`, depends on `MedReminder`). Both dirs exist.
- Every `.swift` file is inside one of them. Directory globs mean the new `FollowUpPlanner.swift` and its tests are covered with no project.yml change.
- The scheme `MedReminder` references only existing targets.
- `LABEL_PROXY_URL: ""`. There is no `DEVELOPMENT_TEAM`.
- Bundle `com.example.medreminder` and prefix `com.example` are placeholders.
- The only paths project.yml references that are absent are `Config/Info.plist` and `Config/MedReminder.entitlements` (→ check 7).

### 7. Config/ gap: FINDING, confirmed absent from the zip → resolved with option (a)
The zip has no `Config/` entries. project.yml references `Config/Info.plist` (`info.path`) and
`Config/MedReminder.entitlements` (`entitlements.path`), and `.gitignore` ignores both.

**Decision: (a) XcodeGen generates both files from project.yml. Keep them gitignored. No templates committed. No file changed.**

Why:
- Both blocks carry a complete `properties:` map. For the app's Info.plist that is `CFBundleDisplayName`, `UILaunchScreen`, orientation, `NSCameraUsageDescription` and `LabelProxyURL: $(LABEL_PROXY_URL)`. For entitlements it is `com.apple.developer.usernotifications.time-sensitive: true`. When `properties:` is present, `xcodegen generate` writes the file at `path`.
- `ios.yml` runs `xcodegen generate` before `xcodebuild`, so a fresh clone and CI produce both files.
- No hand-written plist exists, so there are no extra keys that regeneration could silently drop (the PLAN §2.2.7 concern doesn't apply).
- One source of truth (project.yml) means a committed plist can't drift away from it.
- The test target uses `GENERATE_INFOPLIST_FILE: YES` and needs no plist.
- Committing templates (option b) would duplicate project.yml, and XcodeGen would overwrite them on every generate anyway.

**Caveat:** this is proven only by reading the files, not by a build. Stage C's first CI run must confirm it. If it fails, fall back to (b): drop the two ignore lines and commit placeholder-only files.

`scripts/verify` now enforces the decision: both `properties` blocks must be non-empty and both paths must stay gitignored.

### 8. FollowUpPlanner: FINDING (implemented in code, absent from the seeded docs)
**What it does** (`MedReminder/Models/FollowUpPlanner.swift`, a pure planner with no UIKit/notification imports):
- It plans "Missed dose?" / "Still not confirmed" reminders for doses not yet taken or skipped (`ResolvedDose` = day + slot minute + medication).
- For each slot over `horizonDays` (default 3), it plans up to `count` attempts every `intervalMinutes` after the slot time. For today, a pending snooze moves the start point.
- It keeps only attempts that are in the future **and** before the next slot that day (or midnight), so they never stack on the next dose.
- Results are sorted nearest-first and cut to a `budget`.
- Settings (`FollowUpSettings`, UserDefaults): enabled = true, interval = 30 min, count = 2. Users edit them in Settings → "Missed doses" (15/30/60 min, 1–3 repeats).

**Wiring:**
- `NotificationScheduler.reschedule` (lines 63–71) gives it `budget = 64 − slotRequests − 8`.
- `snooze()` (lines 107–117) re-adds follow-ups after a snooze.
- `clear()` removes today's follow-ups when a slot is confirmed or skipped.
- `MealTimes.defaultsDictionary` registers its defaults.

**Test coverage:** `FollowUpPlannerTests`, 8 methods (not run here):
- intervals after a slot
- skips attempts already in the past
- a resolved dose gets none
- stops before the next slot
- snooze shifts the start
- disabled or count = 0 gives none
- budget keeps the nearest first
- lists only unconfirmed meds

**Not covered:**
- the last slot of the day running up to midnight
- days a medication doesn't run (weekday filter)
- DST / time-zone changes
- `budget = 0`
- the `NotificationScheduler.snooze()` path, which is not unit-testable as written

**Flag for README/TRACKER (not rewritten, per instructions):**
- README Roadmap #2 lists "Missed-dose follow-up nags" as future work, but it exists.
- README "Why notifications are per slot" says the remainder is "leaving 8 for snoozes". Follow-ups now also use whatever budget is left.
- TRACKER gap 5 lists "missed-dose follow-up" as not built, and the TRACKER Status list doesn't mention it.

### 9. Seeded docs: archived; diffs recorded
The seeded `README.md`, `DESIGN.md`, `project.yml` and `.gitignore` were copied to `.work/seeded/` before import.
**All 4 are byte-identical to the zip copies (empty diffs):**

| File | Seeded SHA-256 = zip SHA-256 |
|---|---|
| README.md | 32400d4a91829571cafd54a3a91fca97e5b7c50c8143ef7c0eeeed42219562b6 |
| DESIGN.md | f59104ee9bdb07cd601332a459a36e0d76e93c068cd0826a7456a99f71fc7dac |
| project.yml | 179d24d242ad4c02e7a73d406bcbd48a5e3b63b7cd34e496570d365dafb52e5f |
| .gitignore | c0291bd966b3d9332b3d9105eeb09be91cbbc7db1fc99229676a9057dbfe4c01 |

So there was no "which copy wins" decision to make (PLAN §5 Q9). The zip has no TRACKER.md.

## Import
`.work/tools/do_import.py`:
- re-checked the zip hash
- archived the seeded docs
- refused to overwrite anything except those 4
- wrote the 22 members straight from the zip, minus `tmm/`
- re-hashed each written file against its zip member: **22/22 match**

The project root now holds `MedReminder/`, `MedReminderTests/`, `.github/`, `README.md`, `project.yml`,
`.gitignore` and `DESIGN.md`, alongside `BRIEF.md`, `TRACKER.md`, `PLAN.md` and `IMPORT.md`. No referenced Swift file was missing.

## Findings to act on (reported, not fixed)
- **F1. `.gitignore` lacks PLAN hygiene patterns.** This is the verify FAIL below. Missing: `.env*`, `*.mobileprovision`,
  `*.p12`, `*.cer`, `*.p8`, `*.xcresult`, `.claude/verify-ok`, `.claude/ci-green`, `.work/`, `*.heic`, `LabelPhotos/`.
  The fix is the PLAN Stage A-local `.gitignore` merge, which needs Minh's go-ahead. It must land before any `git init`/`git add`.
- **F2. Notification budget can be exceeded after a snooze.** `NotificationScheduler.snooze()` (lines 107–117) adds up to
  `count` (≤ 3) follow-ups per snoozed slot. It doesn't subtract them from the budget and doesn't apply the "before next slot" limit.
  - Worst case: 56 weekday-specific slots + 8 snoozes + 24 follow-ups = 88 requests, which is more than iOS's 64.
  - It lasts until the next `Rescheduler.run` (next foreground), which re-plans within budget.
  - This belongs to the Prompt C audit.
- **F3. Safety rule only partly enforced.** README says "unreadable frequencies force a manual choice". The parser does return `nil`
  (`LabelInterpreter.swift:7`), but `MedicationDraft(parsed:)` (`Models.swift:216`) sets `frequency = parsed.frequency ?? .timesDaily(1)`.
  The form then shows "Once daily" with nothing marking it as a guess.
  - The patient still has to review and press Save. That part of the invariant holds (see the table below).
  - The patient is not forced to choose a frequency.
  - Minh decides whether this is a bug for Stage C/Prompt B. I didn't change code.
- **F4. `ios.yml` vs PLAN §4.2 shape** (verify WARN):
  - `macos-latest` rather than pinned `macos-15`
  - no Xcode pin
  - hard-coded `name=iPhone 16` simulator
  - no test-count summary or `.xcresult` upload, and nothing fails on 0 executed tests

  These are Stage C edits and need CI to validate.
  - Resolved 2026-10-21 (item #6, branch `fix/ios-yml-pinning`): pinned to the `macos-26` image + Xcode 26.6 (not
    `macos-15`), simulator chosen dynamically with its runtime capped at the pinned SDK, test count in the step summary,
    `.xcresult` uploaded (14 days), and the job fails on a missing or zero test count. (The hard-coded simulator name
    was already gone.)
- **F5. DESIGN.md soft deviations** (not failing; PLAN only gates hex colours and fixed font sizes):
  - Views use some numeric literals (`opacity(0.12)`, `spacing: 0`, `0.85` swipe threshold, `spring(duration: 0.25)`).
  - Some views use text styles not routed through `Theme.Font` (`.title2`, `.title3`, `.largeTitle` in AddMedicationView/SwipeToConfirm).
  - DESIGN.md's `display` typography token has no `Theme.Font` counterpart.
- **F6. For Prompt N later:** user-visible "MedReminder" strings in code: `ScheduleEngine.swift:49` (error text),
  `SettingsView.swift:62` (About), plus project.yml `CFBundleDisplayName`/`NSCameraUsageDescription`. Notification identifiers
  (`slot-`, `snooze-`, `followup-`, category `DOSE`) contain no app name.
- Test fixtures use synthetic "JOHN DOE / WALGREENS" text, not real patient data. No secrets, Team IDs or emails were found.

### Invariants (Prompt A step 3): where each one lives in code (text evidence; behaviour proven only by CI tests)
| Invariant | Location |
|---|---|
| max 6 medications | `Models.swift:7` constant; `ScheduleEngine.swift:112` validate; `AddMedicationView.swift:75` UI block; `MedicationsView.swift:40` + button disabled |
| max 8 slots/day | `Models.swift:8`; `ScheduleEngine.swift:115`; `Frequency.make` clamps (`Models.swift:98`); form stepper range `MedicationFormView.swift:49` |
| per-slot notifications, ≤ 64 | id `slot-<weekday>-<minute>` at `NotificationScheduler.swift:96`; cap 64/reserve 8 at lines 15–16; budget at line 64 (but see F2) |
| review before save | only `Medication(draft:)` call: `AddMedicationView.swift:119` in `save()`, reached only through `MedicationFormView` `onSave` (line 27); Save disabled unless valid (`MedicationFormView.swift:95`); scan only fills a draft (`AddMedicationView.swift:111`) |

## scripts/verify (Stage L): built and run
Files:
- `scripts/verify` (bash entry point; refreshes or deletes `.claude/verify-ok` like the template)
- `scripts/verify.d/stage_l.py` (stdlib only)
- `scripts/verify.d/manifest.txt` (22 hashes taken from the zip)
- `scripts/verify.d/design-tokens.sha256`

`--ci` exits 2 with "NOT AVAILABLE": there's no repo yet (Stage B).

Checks: manifest paths + hashes; project.yml (parse, sources/targets/schemes, orphan Swift, `LABEL_PROXY_URL == ""`,
no `DEVELOPMENT_TEAM`, bundle prefix, Config decision); hygiene (forbidden files, secrets regex, `.gitignore` patterns);
truncation heuristics; 14 invariant greps; design tokens (SHA lock on DESIGN.md front matter + `enum Theme`, value agreement
DESIGN↔Theme, no hex or fixed font sizes in Views); rename guard (SKIP until Stage D); ios.yml sanity.

**The gate catches bad edits** (`.work/tools/selftest_verify.py`, run on scratch copies in `.work/mut/`). Each of these
fails its check as intended: medication cap 6→7, a non-empty `LABEL_PROXY_URL`, one token colour edit, a colour literal in a view,
a per-drug notification id, a truncated file, an `sk-…` key in code.

### `./scripts/verify` — actual output (2026-10-17), exit code 1
```
[PASS] manifest: required paths — 22 files present
[PASS] manifest: hashes match import — all files byte-identical to tmm.zip
[PASS] project.yml parses — PyYAML
[PASS] project.yml: sources/targets/schemes agree with tree — sources ['MedReminder', 'MedReminderTests']; every .swift file covered
[PASS] project.yml: LABEL_PROXY_URL is "" — value ''
[PASS] project.yml: DEVELOPMENT_TEAM absent/empty
[PASS] project.yml: bundle IDs use allowed prefix — ['com.example.medreminder'] + bundleIdPrefix com.example (placeholder; Minh replaces)
[PASS] project.yml: Config/ files generated by XcodeGen (decision a) — info + entitlements have properties blocks; both paths gitignored
[PASS] hygiene: no signing material / generated project / .env / label photos — 30 files scanned
[PASS] hygiene: secrets regex scan — no matches
[FAIL] hygiene: .gitignore has required patterns (PLAN §3 Stage A-local) — missing: .env* *.mobileprovision *.p12 *.cer *.p8 *.xcresult .claude/verify-ok .claude/ci-green .work/ *.heic LabelPhotos/
[PASS] truncation/placeholder heuristics — 17 .swift files: brackets balanced, strings closed, no placeholders
[PASS] invariant: (13 grep guards + single-creation-site check) — all PASS, file:line in table above
[PASS] design tokens: SHA lock (DESIGN.md front matter + enum Theme) — both match baseline
[PASS] design tokens: DESIGN.md values == Theme.swift — colors (light+dark), spacing, radius, touch target agree
[PASS] design tokens: no hex colours / fixed font sizes in Views
[SKIP] rename guard (no "MedReminder" outside allowlist) — enabled after Stage D / Prompt N
[PASS] ios.yml sanity (hard requirements) — xcodegen generate; xcodebuild test; scheme MedReminder; CODE_SIGNING_ALLOWED=NO; macOS runner
[WARN] ios.yml: PLAN §4.2 shape not yet met — macos-latest; Xcode not pinned; simulator name hard-coded; no test-count summary / fail-on-0-tests
Stage L summary: 29 PASS, 1 FAIL, 1 WARN, 1 SKIP
```
(The invariant rows are condensed here. The full per-row output is printed by the script.)

**Gate status: FAILING on F1 only.** `.claude/verify-ok` is not present.
Even a passing Stage L would mean "source checks passed". It would never mean "builds" or "tests pass".
**Nothing has been built, compiled or tested.** The 38 tests have never run.

## Not done / still open
- No git, commits, pushes, repo or rename. No `.project.json`, `CLAUDE.md` or PR template (the `_template` scaffold is a separate Stage A-local step).
- Leftovers for Minh to remove when he likes (I don't delete without OK):
  - `~/incoming/remindrx-src/extracted/` (staging copy)
  - `.work/mut/` (mutation scratch copies; one contains a fake `sk-…` test string)
  - `.work/tools/` (intake scripts)
- `~/scripts-tmp/` was not usable (write denied), so the tools live in `.work/tools/`.
