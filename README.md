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
| Persistence | `Models/Models.swift` | SwiftData `Medication`, `DoseEvent`. Already stores `quantityDispensed` + `fillDate` for the refill feature |
| Label reading | `Services/TextRecognizer.swift`, `LabelInterpreter.swift` | VisionKit scanner + Vision OCR (on-device) → `RuleBasedInterpreter`; optional `RemoteInterpreter` (LLM via your proxy) |
| Reminders | `Services/NotificationScheduler.swift`, `Models/NotificationBudget.swift` | one notification per slot over a rolling 3-day horizon, snooze action, missed-dose nudges; one budget gate (≤ 60 pending) |
| UI | `Views/`, `Design/Theme.swift`, `DESIGN.md` | Today (swipe to confirm), Medications, Weekly schedule, Settings |

### Why notifications are per slot
iOS keeps only 64 pending local notifications and silently drops the furthest-out ones beyond that. 6 drugs × 8 times × 7 days would be 336, so reminders are per *time slot* (≤ 8/day). That is also why the cap is 8 slots/day.

### Notification budget
RemindRx holds itself to **60 pending requests** (`NotificationBudget.cap`), below iOS's 64, so iOS never has to drop anything. Every add goes through one gate, `NotificationScheduler.commit`, which ranks requests by tier and cuts at 60:

1. **Dose reminders** (slot reminders and snoozes) — never evicted. A slot identical on every weekday is one daily repeating request; any other slot is scheduled as one-offs for the next **3 days** only. Worst case 8 × 3 + 8 snoozes = 32.
2. **Refill alerts** — tier reserved for Roadmap #1; nothing schedules it yet.
3. **Missed-dose nudges** — at most 2 per dose, nearest first; the first to be deferred when the budget is tight. Deferred nudges are planned again on the next replenish.

The horizon is replenished by `Rescheduler.run`: app launch, every return to the foreground, medication and settings edits, and after each confirm/skip/snooze. Snoozing replaces rather than stacks: the slot's previous snooze and that dose's nudges are swapped out (same identifiers), and so is today's one-off slot reminder if it would fire during the snooze. Known limit: a weekday-specific schedule runs out after 3 days if the app is never opened; daily schedules repeat and never run out.

### AI interpretation
Default is a rule-based parser that handles common sig phrasing (BID/TID/QID, "every N hours", bedtime, PRN, before/after/with meals). To use an LLM, host a small endpoint and set `LABEL_PROXY_URL` in `project.yml` (contract in `RemoteInterpreter`). Never embed an API key in the app. Labels contain patient names, so sending text off-device needs a privacy review (and a BAA if you are a covered entity).

### Safety
The patient **always reviews the parsed result** before saving; unreadable frequencies force a manual choice. This is a reminder tool, not medical advice.

## Roadmap
1. Refill alerts: `runout = fillDate + quantityDispensed / dosesPerDay`; local notifications at runout − 7 and − 5 days.
2. Missed-dose follow-up nags, caregiver notifications.
3. App icon, onboarding, localization, HealthKit/Medications integration.
