# MedReminder (iOS)

Scan a prescription label → on-device OCR → parse frequency + meal timing → weekly reminder schedule → swipe to confirm each dose, with snooze.

**v1 limits:** 6 medications, 8 reminder time slots per day.

## Build (requires a Mac, Xcode 15+)
```bash
brew install xcodegen
xcodegen generate        # creates MedReminder.xcodeproj from project.yml
open MedReminder.xcodeproj
```
Set your signing team, bundle id (`project.yml`), then run on a **real device** (the simulator has no camera; use "Choose a photo" there). `.github/workflows/ios.yml` builds and runs tests on a macOS runner, so you can check changes without a local Mac.

## Architecture
| Layer | Files | Notes |
|---|---|---|
| Scheduling core (pure) | `Models/ScheduleEngine.swift` | frequency + meal relation + routine → reminder minutes; merges drugs sharing a time into one *slot*; enforces limits |
| Persistence | `Models/Models.swift` | SwiftData `Medication`, `DoseEvent`. Already stores `quantityDispensed` + `fillDate` for the refill feature |
| Label reading | `Services/TextRecognizer.swift`, `LabelInterpreter.swift` | VisionKit scanner + Vision OCR (on-device) → `RuleBasedInterpreter`; optional `RemoteInterpreter` (LLM via your proxy) |
| Reminders | `Services/NotificationScheduler.swift` | one repeating notification per slot, snooze action |
| UI | `Views/`, `Design/Theme.swift`, `DESIGN.md` | Today (swipe to confirm), Medications, Weekly schedule, Settings |

### Why notifications are per slot
iOS keeps only 64 pending local notifications. 6 drugs × 8 times × 7 days would be 336, so reminders are per *time slot* (≤ 8/day → ≤ 56/week, daily triggers when every weekday matches) leaving 8 for snoozes. That is also why the cap is 8 slots/day.

### AI interpretation
Default is a rule-based parser that handles common sig phrasing (BID/TID/QID, "every N hours", bedtime, PRN, before/after/with meals). To use an LLM, host a small endpoint and set `LABEL_PROXY_URL` in `project.yml` (contract in `RemoteInterpreter`). Never embed an API key in the app. Labels contain patient names, so sending text off-device needs a privacy review (and a BAA if you are a covered entity).

### Safety
The patient **always reviews the parsed result** before saving; unreadable frequencies force a manual choice. This is a reminder tool, not medical advice.

## Roadmap
1. Refill alerts: `runout = fillDate + quantityDispensed / dosesPerDay`; local notifications at runout − 7 and − 5 days.
2. Missed-dose follow-up nags, caregiver notifications.
3. App icon, onboarding, localization, HealthKit/Medications integration.
