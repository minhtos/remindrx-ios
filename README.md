# RemindRx (iOS)

Scan a prescription label → on-device OCR → parse frequency + meal timing → weekly reminder schedule → swipe to confirm each dose, with snooze.

**v1 limits:** 6 medications, 8 reminder time slots per day.

## Build (requires a Mac, Xcode 15+)
```bash
brew install xcodegen
xcodegen generate        # creates RemindRx.xcodeproj from project.yml
open RemindRx.xcodeproj
```
Set your signing team, bundle id (`project.yml`), then run on a **real device** (the simulator has no camera; use "Choose a photo" there). `.github/workflows/ios.yml` builds and runs tests on a macOS runner, so you can check changes without a local Mac.

## Architecture
| Layer | Files | Notes |
|---|---|---|
| Scheduling core (pure) | `Models/ScheduleEngine.swift` | frequency + meal relation + routine → reminder minutes; merges drugs sharing a time into one *slot*; enforces limits |
| Persistence | `Models/Models.swift` | SwiftData `Medication`, `DoseEvent`; `quantityDispensed` + `fillDate` drive refill alerts, `refillsRemaining` drives the renewal ladder |
| Refill run-out (pure) | `Models/RefillPlanner.swift` | doses/day → days of supply (rounded down) → runout date → alert dates at runout − 7 and − 5 days; renewal alert at runout − 10 / − 14 days when no refills are left |
| Refill sync (pure) | `Models/SyncPlanner.swift` | one pickup date for every scheduled medication: per-medication gap, pharmacy short-fill size, pharmacist summary, alert anchor |
| Label reading | `Services/TextRecognizer.swift`, `LabelInterpreter.swift` | VisionKit scanner + Vision OCR (on-device) → `RuleBasedInterpreter`; optional `RemoteInterpreter` (LLM via your proxy) |
| Reminders | `Services/NotificationScheduler.swift`, `Models/NotificationBudget.swift` | one notification per slot over a rolling 3-day horizon, snooze action, missed-dose nudges, refill alerts; one budget gate (≤ 60 pending) |
| UI | `Views/`, `Design/Theme.swift`, `DESIGN.md` | Today (swipe to confirm), Medications (with days of supply and refills left; Mark refilled, new-bottle rescan), Weekly schedule, Refill sync, Settings; first-run onboarding and empty states (see [Demo polish](#demo-polish-icon-onboarding-empty-states)) |
| App icon | `scripts/make_appicon.py` → `Assets.xcassets/AppIcon.appiconset/` | generated, not hand-drawn; rerun the script to rebuild it |

### Why notifications are per slot
iOS keeps only 64 pending local notifications and silently drops the furthest-out ones beyond that. 6 drugs × 8 times × 7 days would be 336, so reminders are per *time slot* (≤ 8/day). That is also why the cap is 8 slots/day.

### Notification budget
RemindRx holds itself to **60 pending requests** (`NotificationBudget.cap`), below iOS's 64, so iOS never has to drop anything. Every add goes through one gate, `NotificationScheduler.commit`, which ranks requests by tier and cuts at 60:

1. **Dose reminders** (slot reminders and snoozes) — never evicted. A slot identical on every weekday is one daily repeating request; any other slot is scheduled as one-offs for the next **3 days** only. Worst case 8 × 3 + 8 snoozes = 32.
2. **Refill alerts** — at most 2 per medication (worst case 6 × 2 = 12), plus at most 1 renewal alert per medication (6); doses + refill tier (32 + 18 = 50) always fit under 60, with or without [Refill sync](#refill-sync). See [Refill alerts](#refill-alerts) and [Renewal ladder](#renewal-ladder-and-new-bottle-rescan).
3. **Missed-dose nudges** — at most 2 per dose, nearest first; the first to be deferred when the budget is tight. Deferred nudges are planned again on the next replenish.

The horizon is replenished by `Rescheduler.run`: app launch, every return to the foreground, medication and settings edits, and after each confirm/skip/snooze. Snoozing replaces rather than stacks: the slot's previous snooze and that dose's nudges are swapped out (same identifiers), and so is today's one-off slot reminder if it would fire during the snooze. Known limit: a weekday-specific schedule runs out after 3 days if the app is never opened; daily schedules repeat and never run out.

### Refill alerts
`RefillPlanner` (pure, no UI or notification code) estimates when a medication runs out from its quantity dispensed, fill date, frequency and scheduled days:

- **Doses per day**, averaged over the week: times daily *n* → *n* × active days / 7; every *N* hours → 24 / *N* × active days / 7; bedtime → 1 × active days / 7. A medication taken every day has 7 active days.
- **Days of supply = floor(quantity / doses per day).** Rounding rule (pharmacy convention, conservative): **always round down**. A partial day does not count toward supply, so the app never says supply lasts longer than it could (30 tablets at 4 a day is 7 days, not 7.5 or 8).
- **Runout date** = fill date + days of supply (calendar days).
- **Alerts** at 10:00 on runout − 7 days and runout − 5 days, in the refill tier of the budget gate. Identifiers are stable per medication (`refill-<medication id>-7` / `-5`), and every replenish rebuilds them, so editing the fill date, quantity or frequency replaces the old alerts instead of adding more.
- **No alerts** for as-needed (PRN) medications (use is unpredictable), when the quantity or fill date is missing, or once the medication has run out. If the runout is already close, only the alerts still in the future are scheduled; nothing is sent late.

The Medications list and the medication's edit screen show the estimate ("About 12 days left — runs out around Nov 2"), or what is needed to make one, a note for PRN medications, or a "ran out" state (icon + text, not color alone).

### Renewal ladder and new-bottle rescan
`refillsRemaining` (optional) is entered by the patient in the medication form. Label reading does not extract a refill count, and its scope was not expanded for this. Unknown (empty) or more than 0 behaves exactly like plain refill alerts.

- **Mark refilled** (medication screen): the patient checks the new fill date and quantity; refills left counts down by one (never below 0; unknown stays unknown). Replanning rebuilds the refill-tier alerts under the same stable identifiers, so they are replaced, never duplicated.
- **Renewal ladder**, when refills left is 0: script length is classified from days of supply. **≤ 45 days is a ~30-day script → "start renewal" alert at runout − 10 days; > 45 days is ~90-day → runout − 14 days** (10:00). It is *additive*: the − 7 / − 5 alerts stay as order reminders. Copy: "Time to start a renewal — *medication* has no refills left. Please contact your prescriber's office to renew it — about *N* days left." Refill tier of the budget gate, identifier `refill-<medication id>-renewal`, rebuilt with the other refill alerts. Same exclusions as refill alerts: none for as-needed (PRN) medications (same explanatory note), missing quantity or fill date, already run out, or a past-dated alert.
- **"New bottle? Scan it to update this medication."** Shown on the medication screen after a refill is marked with no refills left (a renewal), and whenever the medication is at runout with 0 refills. The scan uses the normal scan → review → "I have checked these details against my label" flow, but updates the **existing** record (same id, never a second medication). The review screen lists every changed field, old vs new (name, strength, directions, how often, meals, days, quantity, fill date, refills left), and marks the changed sections with an icon + "Changed". The prescriber is not a stored field, so it is not compared. On confirm, the schedule, refill countdown and renewal ladder are recomputed from the new data.
- **Same as before**: the explicit alternative to rescanning. The patient sees the saved directions and must switch on "The directions on my new label are the same as these"; the statement is recorded with its date (`patientConfirmedUnchangedAt`) along with the new fill details. Until a rescan or that statement, the medication stays flagged (`newBottleReviewPending`) on Today, in the Medications list and on its screen, so old directions are never reused silently after a renewal. Dose reminders keep running on the saved directions meanwhile (stopping them would be the riskier failure).

Refills left is shown under the supply estimate ("2 refills left" / "No refills left — renewal needed", icon + text).

### Refill sync
Medications → **Refill sync** lines every scheduled medication up to **one pickup date**. `SyncPlanner` (pure) does the math; the screen shows it.

- **Sync date.** Suggested: the earliest upcoming runout among the medications that can sync. Or the patient picks a day of the month (1–28); the sync date is its next occurrence (today counts). The choice is stored in UserDefaults (`refillSync.enabled`, `refillSync.dayOfMonth`, via `@AppStorage`).
- **Per medication:** current runout, gap to the sync date, and what to do:
  - runs out **before** the sync date by *N* days → "Ask your pharmacy for a short fill of about *N* days (*M* doses) to reach your sync date." The runout day is the first day without medication, so the short fill is exactly the gap; doses = gap × doses/day, **rounded up** so the patient is never a dose short.
  - runs out **on** the sync date (gap 0) → refill as usual that day, no short fill.
  - runs out **after** → refill early on the sync date.
- **Safety law.** Alignment only ever comes from a pharmacy short fill or an early refill. The app never extends a countdown past a runout and never suggests stretching, skipping or spacing out doses; a test sweeps many plans to check that runout + short fill always reaches the sync date and that no wording suggests otherwise.
- **Eligibility.** As-needed (PRN) medications are left out (same note as refill alerts). Medications missing the quantity or fill date are left out with a note naming what is missing; one that already ran out is left out until it is refilled. Medications with 0 refills left are included but flagged "Renewal needed first".
- **For your pharmacist:** a plain-language summary of the plan on screen, shareable through the system share sheet.
- **Alerts** (only while "Use this date for refill alerts" is on): the − 7 / − 5 refill alerts and the renewal ladder alert of each synced medication count back from the sync date instead of its own runout, **except** for a medication that runs out before the sync date: its alerts keep counting back from its own runout (the short fill has to be picked up by then), and their text asks for the short fill. So alerts can only move earlier, never past a runout. Same identifiers (`refill-<id>-7` / `-5` / `-renewal`), same refill tier, same `commit` gate, same per-medication counts (worst case still 32 + 12 + 6 = 50 ≤ 60). Dose reminders don't change. Every replenish recomputes the plan, so medications added later join it, and turning sync off restores per-medication alerts exactly.
- **Known limit:** "Mark refilled" records the new bottle only and doesn't count tablets left in the old one, so a short fill picked up before the runout can make the estimated runout come a little early (the safe direction).

### AI interpretation
Default is a rule-based parser that handles common sig phrasing (BID/TID/QID, "every N hours", bedtime, PRN, before/after/with meals). To use an LLM, host a small endpoint and set `LABEL_PROXY_URL` in `project.yml` (contract in `RemoteInterpreter`). Never embed an API key in the app. Labels contain patient names, so sending text off-device needs a privacy review (and a BAA if you are a covered entity).

### Safety
The patient **always reviews the parsed result** before saving; unreadable frequencies force a manual choice. This is a reminder tool, not medical advice.

### Demo polish: icon, onboarding, empty states
No medical or scheduling logic changed here.

- **App icon.** `python3 -I scripts/make_appicon.py` renders `MedReminder/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` (stdlib only: zlib + struct PNG writer, no Pillow). The art is a capsule pill tilted 45°, centered on a full-bleed white square (iOS applies the rounded mask): `primary` #0066cc fill, a white split band across the middle, and a thin darker-blue rim (#00509f, a shade of `primary`). Light values only, since an icon ships one appearance. No text, no gradient. The single 1024 image is the modern Xcode (14+) single-size icon set. XcodeGen picks up `Assets.xcassets` because the target's sources are the whole `MedReminder/` folder.
- **First-run onboarding** (`Views/OnboardingView.swift`, `Models/Onboarding.swift`). Up to three pages, shown once as a full-screen cover: what RemindRx does (scan → read on the iPhone → dose schedule with reminders), why it asks for the camera and notifications, and the safety promise: "You always review the label before saving". **Skip** on the first two pages, **Continue** / **Get started** at the bottom. Finishing or skipping sets `onboarding.completed` (`@AppStorage`), so it never shows again. Onboarding explains permissions but never requests them: the camera prompt comes from iOS the first time the patient taps **Scan label** (`AddMedicationView` → `DocumentCamera`), and the notification prompt comes from `RootView` as before, but on first run only after onboarding closes (it was at launch, which put the system alert on top of the explanation). Existing installs see onboarding once after updating.
- **Empty states** (`Views/EmptyStateView.swift`). Today and Medications with no medications show an icon, a title, one sentence and a single **Scan a label** button that opens the existing Add medication flow. Today with medications but no reminders today (weekday-only or as-needed medications) shows a calendar card: "Nothing scheduled today", pointing to Weekly schedule. Theme tokens and text styles only, icon + text throughout, VoiceOver hints on the buttons.

## Roadmap
1. ~~Refill alerts~~ — shipped (see [Refill alerts](#refill-alerts)). ~~Renewal ladder + new-bottle rescan~~ — built on `feature/renewal-ladder` (see [Renewal ladder](#renewal-ladder-and-new-bottle-rescan)). ~~Refill sync~~ — built on `feature/refillsync`, stacked on `feature/renewal-ladder` (see [Refill sync](#refill-sync)).
2. Missed-dose follow-up nags, caregiver notifications.
3. ~~App icon, onboarding~~ — built on `feature/demo-polish` (see [Demo polish](#demo-polish-icon-onboarding-empty-states)). Localization, HealthKit/Medications integration.
