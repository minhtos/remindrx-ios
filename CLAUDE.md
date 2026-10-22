# RemindRx (remindrx-ios)

iOS medication reminder: scan a prescription label, confirm the parsed directions, get a weekly reminder schedule, swipe to confirm each dose.

## Stack
- Language / runtime: Swift 5.9, SwiftUI, SwiftData; iOS 17
- Project: XcodeGen (`project.yml`); the `.xcodeproj` is generated and gitignored
- Bundle ID: `com.minhtos.remindrx`
- Package manager: none (no SwiftPM dependencies); Stage L tooling is Python 3 stdlib only
- Verify: `./scripts/verify` (Stage L) and `./scripts/verify --ci` (Stage C)
- `.project.json`: `conventions.test` is `./scripts/verify` because the VM-wide `_template` schema names its verify
  command `test`. Here that is Stage L, which runs no tests; tests run only in CI (`ios.yml`), and `conventions.ci` checks that result.

## Conventions
- Internal names stay `MedReminder` on purpose: source dirs `MedReminder/` + `MedReminderTests/`, targets, scheme
  (CI builds `-scheme MedReminder`), `MedReminderApp`, `@testable import MedReminder`, `Config/MedReminder.entitlements`.
  Only user-visible strings say RemindRx. Do not "fix" this.
- UI rule per `DESIGN.md`: `Theme` tokens only (no hex or numeric literals in views), touch targets at least 44pt,
  state never conveyed by color alone. Known deviations are recorded in `IMPORT.md` F5 (numeric literals and
  non-`Theme` text styles in some views); Stage L gates only hex colours and fixed font sizes.
- Status entries say "Source-checked only (Stage L)" until CI is green on the exact commit.

## Project-specific rules
- This VM cannot build or test iOS. GitHub Actions on a macOS runner is the only build/test evidence. Never claim
  "builds" or "tests pass" without a green run for that exact SHA, with the run URL quoted.
- CI (`ios.yml`) is pinned to the `macos-26` runner image + Xcode 26.6 (`DEVELOPER_DIR`; the job fails fast on any other Xcode).
- CI runs on push only: no `pull_request` runs since PR #25 (2026-10-22). A push that touches only `.md` files
  starts no run (`paths-ignore`). To certify a docs-only head, dispatch the workflow manually
  (`gh workflow run ios.yml --ref <branch>`, `workflow_dispatch`); Stage C accepts that run through its fallback.
  The merge gate is a green run for the exact head SHA.
- Two-stage gate:
  - Stage L — `./scripts/verify`: source-level checks; writes `.claude/verify-ok` on pass (required before commit).
  - Stage C — `./scripts/verify --ci [--wait]`: checks the `ios.yml` run for HEAD; needs a clean tree; writes
    `.claude/ci-green` (`<sha> <url>`) only when green with a non-zero test count (count from the green push run's
    job logs, else the first green run's — the output says which). The marker means green for that SHA only; it is
    not cleared when HEAD moves. Required before any build claim or PR; the PR part is enforced on this VM by
    the global hook `~/.claude/hooks/require-ci-green.sh` (opt-in per project via `.project.json` `conventions.ci`).
    `--ci` never touches `verify-ok`.
  - `--ci` exit codes: 0 green, 1 failed, 2 cannot evaluate / usage error, 3 pending, 4 no run for HEAD.
    Exit 2 also covers git, gh or filesystem failures (an ERR trap backstops any unchecked one; a signal
    still exits 128+N).
- Manifest ritual: a deliberate change to any file listed in `scripts/verify.d/manifest.txt` updates its hash and adds
  a dated changelog comment in the same change.
- Safety spec:
  - The patient confirms EVERY parsed label before saving, including rescans.
  - An unreadable frequency stays unset; the user defines it manually. Never guess.
  - Prescriber is not a modeled field (not stored, not compared).
  - v1 limits: 6 medications, 8 time slots per day; notification budget at most 60 pending (iOS limit 64).
- The name RemindRx is not trademark-cleared; any rename is pending with Minh. Do not relitigate naming.
- Camera, real notifications, and entitlements need a real device. A green CI run does not cover them.

## Traps
- Format: trap -> cost -> correct move. Add an entry whenever an incident
  teaches something a future session would otherwise relearn the hard way.
  Never delete entries; correct them.
- A VAR=value prefix on a shell pipeline applies only to the FIRST command
  in the pipeline -> cost: the ios.yml simulator resolver's Python never
  saw SDKS and died with KeyError; run 39712066897 failed in 21 seconds
  before any test ran (commit 4044d35) -> correct move: pass the env var
  to the command that reads it (the resolver's python3), not to xcrun at
  the head of the pipe.
- A hard-coded simulator destination rots when the runner image moves ->
  cost: the scaffold workflow's iPhone 16 destination no longer existed
  on macos-latest and the first CI run failed with xcodebuild exit 70
  (run 39091128023) -> correct move: resolve an available iPhone
  simulator at or below the pinned iOS SDK at runtime, as ios.yml now
  does; never hard-code a device name.
