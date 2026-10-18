# RemindRx — Project Brief (seeded 2026-10-17 by Pengu)

## Product (Minh's original prompt, 2026-10-17)
An iOS app / alarm / timer to help patients remember to take their medications.
It works by initially scanning the labels of all the medications. AI will read
and determine if it's once daily, twice daily, etc. It will also determine if
it's before or after a meal. It will then calculate a weekly schedule and place
a reminder on that day and time to take the medication. Once the patient opens
the app, they have to swipe or perform a function to confirm they have taken
the medication. There is an option to snooze.

**v1 limits:** 6 drugs, 8 time slots per day.

**Future update:** calculate days remaining by looking at the date on the label
and the quantity dispensed, alerting the patient 7 days before and 5 days
before the prescription runs out.

## Name
**RemindRx** — decided by Minh 2026-10-17 from a brainstorm (runners-up:
SigSync, RxAlarm, ClearSig). Working/chosen name, NOT trademark-cleared:
prior uses exist (a Devpost hackathon project named RemindRx with a similar
scan-label concept, a defunct PersonalMD-era RemindRx service, a GitHub student
RemindRX project). Formal App Store Connect + USPTO check is owed before
launch/public branding. For building and portfolio purposes, proceed under
RemindRx.

**Identity (decided by Minh, Prompt N, branch `rename/remindrx`):** display name
RemindRx; bundle ID `com.minhtos.remindrx` (`bundleIdPrefix: com.minhtos`);
App Store subtitle "Scan labels, never miss a dose" (30 chars, store metadata
only — not in source). Internal names deliberately left as `MedReminder`:
source dirs `MedReminder/` + `MedReminderTests/`, targets + scheme (CI builds
`-scheme MedReminder`), `MedReminderApp`, `@testable import MedReminder`,
`Config/MedReminder.entitlements`.

## IMPORTANT: the full Swift source is NOT here
The only project materials available right now are these seeded docs:
`README.md` (architecture, originally README-2.md from Claude chat),
`DESIGN.md` (design system), `project.yml` (XcodeGen spec),
`.gitignore`, and `TRACKER.md` (progress tracker + copy-paste prompts).
The full Swift source was generated in Minh's Claude chat conversation and
lives with Minh / in that chat — it has NOT been provided to this VM.
DO NOT invent, hallucinate, or fabricate the missing source files.
Ask for them explicitly (see "what is needed from Minh").

## Platform constraint
This VM is Ubuntu (no Xcode, no iOS SDK). Real iOS builds and tests CANNOT
run here. `scripts/verify` must therefore reflect that reality: its gate is
source-level checks (lint/static checks, pure-logic tests where runnable)
PLUS a confirmed GREEN GitHub Actions macOS runner result (build + test)
once the repo exists — never a claimed local build.

## What is needed from Minh
1. The full RemindRx Swift source (upload the project folder as a zip to
   Pengu, or push it to the private `remindrx-ios` GitHub repo once Prompt A2
   is done).
2. `gh auth login` on this VM (his click) — needed for repo creation/push via
   the `/new-project` workflow.
3. ~~His chosen bundle-ID prefix~~ — done: `com.minhtos.remindrx`.
