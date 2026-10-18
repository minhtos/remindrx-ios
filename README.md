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
| Persistence | `Models/Models.swift` | SwiftData `Medication`, `DoseEvent`; `quantityDispensed` + `fillDate` drive refill alerts |
| Refill run-out (pure) | `Models/RefillPlanner.swift` | doses/day → days of supply (rounded down) → runout date → alert dates at runout − 7 and − 5 days |
| Label reading | `Services/TextRecognizer.swift`, `LabelInterpreter.swift` | VisionKit scanner + Vision OCR (on-device) → `RuleBasedInterpreter`; optional `RemoteInterpreter` (LLM via your proxy) |
| Reminders | `Services/NotificationScheduler.swift`, `Models/NotificationBudget.swift` | one notification per slot over a rolling 3-day horizon, snooze action, missed-dose nudges, refill alerts; one budget gate (≤ 60 pending) |
| UI | `Views/`, `Design/Theme.swift`, `DESIGN.md` | Today (swipe to confirm), Medications (with days of supply left), Weekly schedule, Settings |

### Why notifications are per slot
iOS keeps only 64 pending local notifications and silently drops the furthest-out ones beyond that. 6 drugs × 8 times × 7 days would be 336, so reminders are per *time slot* (≤ 8/day). That is also why the cap is 8 slots/day.

### Notification budget
RemindRx holds itself to **60 pending requests** (`NotificationBudget.cap`), below iOS's 64, so iOS never has to drop anything. Every add goes through one gate, `NotificationScheduler.commit`, which ranks requests by tier and cuts at 60:

1. **Dose reminders** (slot reminders and snoozes) — never evicted. A slot identical on every weekday is one daily repeating request; any other slot is scheduled as one-offs for the next **3 days** only. Worst case 8 × 3 + 8 snoozes = 32.
2. **Refill alerts** — at most 2 per medication (worst case 6 × 2 = 12); doses + refills (44) always fit under 60. See [Refill alerts](#refill-alerts).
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

### AI interpretation
Default is a rule-based parser that handles common sig phrasing (BID/TID/QID, "every N hours", bedtime, PRN, before/after/with meals). To use an LLM, host a small endpoint and set `LABEL_PROXY_URL` in `project.yml` (contract in `RemoteInterpreter`). Never embed an API key in the app. Labels contain patient names, so sending text off-device needs a privacy review (and a BAA if you are a covered entity).

### Safety
The patient **always reviews the parsed result** before saving; unreadable frequencies force a manual choice. This is a reminder tool, not medical advice.

## Roadmap
1. ~~Refill alerts~~ — shipped (see [Refill alerts](#refill-alerts)).
2. Missed-dose follow-up nags, caregiver notifications.
3. App icon, onboarding, localization, HealthKit/Medications integration.
