# RemindRx — Progress Tracker & Next Prompts for Claude

Last updated: 2026-10-17 (Pengu, from Minh's uploaded DESIGN.md / README / project.yml / .gitignore + original prompt)

## What this is
Scan a prescription label → on-device OCR → parse frequency (QD/BID/TID/QID, every N hours, PRN, bedtime) + meal timing (before/after/with meals) → weekly reminder schedule → swipe to confirm each dose, with snooze + skip.

**v1 limits:** 6 medications, 8 reminder time slots per day.
**Refill alerts (shipped 2026-10-18, Prompt D):** run-out = fillDate + floor(quantityDispensed / dosesPerDay) days, alerts at run-out −7 and −5 days.
**Renewal ladder (built 2026-10-18, Prompt G, `feature/renewal-ladder`):** with 0 refills left, an extra "start renewal" alert at run-out −10 days (days of supply ≤ 45, ~30-day script) or −14 days (> 45, ~90-day); −7/−5 stay.
**RefillSync (built 2026-10-18, Prompt F, `feature/refillsync`, stacked on Prompt G):** one pickup date for all scheduled meds; meds running out first get a pharmacy short fill, never stretched doses.
**Dosing logic (built 2026-10-18, Prompt H, `feature/dosing-logic`):** first-dose anchoring (BID/q12h ~12 h, TID spread over waking hours), sleep-window protection, evening ≠ bedtime, label clock times win, levothyroxine + PPIs 1 h before breakfast, weekly patterns (3×/week, weekly, every other day) with one anchor picker, PRN guard + one "may take again" reminder per med.
**Special-timing expansion (built 2026-10-18, Prompt I, `feature/special-timing-expansion`):** three tiers — bisphosphonates + iron salts join levothyroxine/PPIs at breakfast − 60; sucralfate, ampicillin, tetracycline 1 h before each meal (bedtime stays); sildenafil, ciprofloxacin, levofloxacin note only. Doxycycline/minocycline deliberately not matched.

## Status — what Claude has defined so far
- [x] Project scaffold: XcodeGen `project.yml`, iOS 17.0, Swift 5.9, bundle `com.minhtos.remindrx` (prefix `com.minhtos`; was placeholder `com.example.medreminder` until Prompt N)
- [x] Prompt N rename (branch `rename/remindrx`, 2026-10-17): user-visible name → **RemindRx** (display name, camera prompt, Settings About text, limit error text, README/DESIGN titles, XcodeGen project name → `RemindRx.xcodeproj`); bundle ID `com.minhtos.remindrx`. Internal names deliberately kept: `MedReminder/` + `MedReminderTests/` dirs, target + scheme `MedReminder`, `MedReminderApp`, `@testable import MedReminder`, `Config/MedReminder.entitlements`. Scheme kept so CI (`-scheme MedReminder`) is unchanged; if CI disagrees with the project rename, revert that part. Source-checked only (Stage L) — CI build/test still owed.
- App Store subtitle (store metadata only, not in source): **"Scan labels, never miss a dose"** — 30 chars, exactly at the 30-char limit
- [x] Design system: `DESIGN.md` + `Theme.swift` tokens — Apple-calm, one blue accent, SF / Dynamic Type, 44pt targets, state never by color alone
- [x] Scheduling core (pure): `Models/ScheduleEngine.swift` — frequency + meal relation + routine → slots; merges meds sharing a time
- [x] Persistence: `Models/Models.swift` — SwiftData `Medication`, `DoseEvent`; already stores `quantityDispensed` + `fillDate` for refills
- [x] Label reading: `TextRecognizer.swift` + `LabelInterpreter.swift` — VisionKit/Vision on-device, `RuleBasedInterpreter`, optional `RemoteInterpreter` via proxy (no API key in app)
- [x] Reminders: `NotificationScheduler.swift` — **per slot, not per drug**, rolling 3-day horizon (≤ 24 dose requests) replenished on launch/foreground/edits/dose actions
- [x] Notification budget (branch `fix/notification-budget`, 2026-10-18): one gate (`NotificationScheduler.commit` + `Models/NotificationBudget.swift`) caps pending requests at **60** (iOS limit 64). Priority: dose reminders + snoozes never evicted (worst case 32) > refill tier (reserved, not built) > missed-dose nudges (max 2 per dose, deferred first). Snooze swaps the slot's pending requests instead of stacking. Worst-case tests in `NotificationBudgetTests`. Source-checked only (Stage L) — CI build/test still owed.
- [x] Refill alerts (branch `feature/refill-alerts`, 2026-10-18, Prompt D / Roadmap #1): pure `Models/RefillPlanner.swift` — doses/day averaged over scheduled weekdays (times daily n, every N hours = 24/N, bedtime = 1), days of supply **always rounded down** (partial day never counts), runout = fill date + days. Alerts at runout −7 / −5 days (10:00) go through the existing `commit` gate in the refill tier (≤ 12, doses still never evicted); ids `refill-<med id>-7/-5`, rebuilt on every `Rescheduler.run`, so edits/refills replace rather than duplicate. No alerts for PRN, missing quantity/fill date, or already run out; only future alerts when already inside the window. Medications list + edit screen show days left / ran out / what's missing (icon + text). Form gained quantity + fill-date fields. Tests: `RefillPlannerTests`, `RefillSchedulingTests`. Source-checked only (Stage L) — CI build/test still owed.
- [x] Refills remaining + renewal ladder + rescan-new-bottle (branch `feature/renewal-ladder`, 2026-10-18, Prompt G): `Medication.refillsRemaining` (optional, manual entry in the form — `LabelInterpreter` does not extract a refill count, OCR scope not expanded). "Mark refilled" on the medication screen: patient checks fill date + quantity, refills left −1 (floor 0, nil stays nil), replan replaces alerts. With 0 refills left, `RefillPlanner.renewalAlert` adds one alert at runout −10 (days of supply ≤ 45) or −14 (> 45), additive to −7/−5, id `refill-<med id>-renewal`, refill tier of the same `commit` gate (worst case 32 doses + 12 refills + 6 renewals = 50 ≤ 60); nil or > 0 refills = exactly as before; PRN excluded like refill alerts. Marking refilled with 0 left (a renewal), or being at runout with 0 left, prompts "New bottle? Scan it to update this medication.": rescan goes through the existing scan → review → label-confirmation gate but updates the **existing** record (`AddMedicationView.update` → `Medication.applyRescan`; `Medication(draft:)` stays the only creation site), and the review screen lists changed fields old vs new and marks changed sections (icon + text). **Prescriber is not a modeled field**, so it is not compared; all modeled fields are. Explicit "Same as before" skip records `patientConfirmedUnchangedAt` (date) and requires a toggle; until a rescan or that statement, `newBottleReviewPending` flags the med on Today, the list and its screen (dose reminders keep running on saved directions). Medications list + form show "2 refills left" / "No refills left — renewal needed". Tests: `RenewalLadderTests`, `RenewalSchedulingTests`, `RenewalRecordTests` (27 new; 78 → 105). Source-checked only (Stage L) — CI build/test still owed.
- [x] RefillSync — one pickup date (branch `feature/refillsync`, 2026-10-18, Prompt F; **stacked on `feature/renewal-ladder` / PR #5, must merge after it**): pure `Models/SyncPlanner.swift` proposes the sync date (earliest upcoming runout among syncable meds, or next occurrence of a chosen day of month 1–28) and, per med, runout, gap and action: runs out before → pharmacy **short fill** of exactly the gap in days (doses rounded up); gap 0 → refill on the sync date; after → refill early on the sync date. Safety law: never stretched/skipped doses, never a countdown past runout (swept by a test). PRN excluded (standard note); missing quantity/fill date excluded with what's needed; already ran out excluded until refilled; 0 refills included, flagged "Renewal needed first". `Views/RefillSyncView.swift` (Medications → Refill sync): pickup date picker, per-med rows, pharmacist summary + ShareLink; choice persisted via `@AppStorage` (`refillSync.enabled`, `refillSync.dayOfMonth`). With sync on, −7/−5 and renewal alerts of synced meds count back from `min(runout, sync date)` (a med running out before the sync date keeps its own runout as anchor so alerts never land after its runout; their copy asks for the short fill), same ids/tier/`commit` gate, worst case still 50 ≤ 60; dose reminders untouched; off = per-med alerts exactly. Tests: `SyncPlannerTests`, `RefillSyncSchedulingTests` in `RefillSyncTests.swift`.
- [x] Demo polish (branch `feature/demo-polish`, 2026-10-18, Prompt E), no medical/scheduling logic changed. **Icon**: `scripts/make_appicon.py` (stdlib-only PNG writer) renders `Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`, a 45° capsule pill in `primary` #0066cc with a white split band and thin darker rim on a full-bleed white square; single-size icon set, no project.yml change (target sources already cover `MedReminder/`). **Onboarding**: 3 pages (what it does, camera + notification priming, "You always review the label before saving"), full-screen cover from `RootView`, Skip, shown once via `@AppStorage("onboarding.completed")`. Explains only, requests nothing: camera prompt = iOS on first **Scan label** (`AddMedicationView` → `DocumentCamera`); notification prompt = `RootView` (unchanged call, but on first run deferred until onboarding closes). **Empty states**: Today + Medications with no medications (icon, title, one sentence, one **Scan a label** button → existing Add medication sheet); Today "Nothing scheduled today" card when medications exist but none fall today. Tests: `OnboardingTests` (4 new; 105 → 109). Source-checked only (Stage L) — CI build/test and real screenshots (Mac pass) still owed.
- [x] Dosing-logic refinement (branch `feature/dosing-logic`, 2026-10-18, Prompt H). Pure `ScheduleEngine.suggestion` returns times + reasons shown on the review screen (patient confirms like every read). Precedence: custom / label clock times > meal-tied (pinned 8:30/18:30, 7:30/12:00/17:30 unchanged) > strict every-N-hours (q8h 7/15/23 unchanged) > first-dose anchor. **BID + q12h** loose ~12 h from a patient-declared first dose (`firstDoseMinute`, review + edit screen; default breakfast / wake), down to 10 h before the anchor moves. **TID** spread over waking hours (≤ 8 h, ≥ 6 h apart; 8:00/15:00/22:00 by default), not q8h. **Sleep window** = bedtime → wake (existing Settings, 7:00 / 22:00): no suggestion lands in it (anchor moved earlier or to the nearer edge, reason shown), except every-N-hours and special timing; property-tested over ~200k combinations. **QD**: morning = breakfast, "at night / evening" = dinner–bedtime midpoint (20:00), "bedtime / HS" = bedtime. **Special timing** (`Models/SpecialTiming.swift`): levothyroxine + 5 brands and all 6 PPIs + brands → breakfast − 60, exact token match (esomeprazole own entry, liothyronine no match, alendronate absent). **Weekly patterns** `Frequency.weekly(WeeklyPattern)` (raw `pattern:tiw|weekly|qod`): parser reads them, anchor picked at confirmation (start Sun/Mon/Tue sets, weekday, today/tomorrow → `patternStartDate`), save blocked until picked; date-based slots for every-other-day (Today, weekly view as next 7 dates, dose reminders as one-offs, nudges); `RefillPlanner` exact doses per 14 days (6/2/7). **PRN**: parser extracts min interval (q4-6h → 4) and daily max (doses, clean conversion only); no interval → none invented. Today: last taken, next OK, doses vs max, Log a dose with explicit "Log anyway" on too-early/at-max. One availability reminder per med (`prn-<id>`, dose tier, via `commit`, replaced on each logged dose, per-med toggle, no snooze); budget worst case 32 + 6 + 12 + 6 = 56 ≤ 60. Tests: `DosingLogicTests.swift` (40 new; 124 → 164). Deviations: see Prompt H below.
- [x] Special-timing table expansion (branch `feature/special-timing-expansion`, 2026-10-18, Prompt I). `SpecialTiming.Rule`: **Tier 1 `.beforeBreakfast`** (breakfast − 60, once a day / weekly pattern, morning; time only, days stay the anchor): levothyroxine + PPIs (Prompt H), alendronate (Fosamax), risedronate (Actonel; DR excluded), ibandronate (Boniva) with the class instructions in the reason, ferrous sulfate / gluconate / fumarate (suggestion). **Tier 2 `.beforeMeals`**: sucralfate (Carafate), ampicillin, tetracycline: before-meal offset −60 instead of −30 through `ScheduleEngine.mealOffset`, bedtime dose not shifted, sleep window still protects; `MedicationDraft.steerMealRelation` sets an unset relation to before (scan + name edit), with/after kept. **Tier 3 `.noteOnly`**: sildenafil (Viagra), ciprofloxacin (Cipro), levofloxacin: "Good to know" section on the review / medication form, no time effect. Matching: exact token / token-sequence, generic + listed brands; doxycycline and minocycline deliberately absent; substrings and combination products never match. No notification, budget or gate change. Tests: `SpecialTimingTests.swift` (15 new; 164 → 179). Deviations: see Prompt I below.
- [x] Special-timing re-review (branch `feature/timing-rereview`, 2026-10-18, Prompt J). Fixes Prompt I deviation 4 (saved meds silently moving to a new rule's time). Pure `Models/TimingReview.swift`: each med records the rule its times follow (`timingRuleID` = `SpecialTiming.ruleID`: generic + tier + offset + version, new `version` field per table entry); `Medication.spec` uses the recorded rule, not the live table. `Rescheduler.run` reconciles: live rule ≠ recorded and times differ → `timingReviewPending` + stored `proposedTimingRuleID` / `proposedTimingMinutes`; reminders stay on the confirmed times; no notification. "Review timing change" card on Today + section on the medication screen (+ list line): name, times now, suggested times, reason. Use the suggested times → rule applied, replan via `commit`; Keep my current times → `declinedTimingRuleID`, same rule never re-prompts, a different id/version can. Custom times never touched; new meds record the rule at save (no flag); edits keep the recorded rule; Settings changes move times without a prompt; Tier 3 recorded silently; records with no `timingRuleID` (pre-update) adopt the live rule with no time change. SwiftData: 5 additive optional/defaulted fields (device migration unverified, like PR #5). Tests: `TimingReviewTests.swift` (14 new; 179 → 193).
- [x] UI described: Today (swipe-to-confirm), Medications, Weekly Schedule, Settings
- [x] Safety rule in README: patient always reviews parsed result before saving; unreadable frequency forces manual choice
- [x] CI described: `.github/workflows/ios.yml` builds + tests on macOS runner

## Not yet verified / gaps Pengu flagged
1. **No build proof yet** — no build log, test pass, or GitHub Actions run shared. Bundle ID is `com.minhtos.remindrx`; signing team unset.
2. **`.gitignore` risk** — it ignores `Config/Info.plist` and `Config/MedReminder.entitlements`, both referenced in `project.yml`. If those are hand-maintained, a fresh clone/CI will fail. Needs clarification or example templates committed.
3. **Real-device flow untested** — camera scan (simulator has no camera), notification permission, time-sensitive entitlement, snooze rescheduling.
4. ~~Refill alerts not built~~ — built on `feature/refill-alerts` (see Status); CI run still owed.
5. ~~No app icon, onboarding~~ — built on `feature/demo-polish` (Prompt E). Still none: missed-dose follow-up, caregiver alerts, HealthKit — Roadmap #2–3, not v1 blockers.
6. **LLM interpreter** — keep OFF for v1. `LABEL_PROXY_URL` is empty for a reason: label text includes patient names; off-device needs privacy review.

## Next steps — in this order

### 1. Verify & stabilize the v1 build (do this first)
### 2. Lock the safety core with tests (ScheduleEngine + sig parsing)
### 3. Real-device end-to-end check (scan → schedule → notify → swipe/snooze)
### 4. ~~Build refill alerts~~ — done (2026-10-18, `feature/refill-alerts`)
### 4b. ~~Renewal ladder + rescan new bottle~~ — built (2026-10-18, `feature/renewal-ladder`, Prompt G); CI run still owed
### 4c. ~~RefillSync (one pickup date)~~ — shipped (2026-10-18, `feature/refillsync`, Prompt F); merged as PR #6
### 5. ~~Demo polish: icon, onboarding, empty states~~ — shipped (2026-10-18, `feature/demo-polish`, Prompt E); CI run + Mac screenshots still owed

---

## Copy-paste prompts for Claude

### Prompt A — Verify & stabilize (send now)
```
Continue MedReminder. Before adding features, verify and stabilize v1:

1. Run xcodegen generate, build for iOS 17, and run all tests. Report the exact result — build errors, warnings, and test counts. Fix errors only, no new features.
2. Check the .gitignore problem: Config/Info.plist and Config/MedReminder.entitlements are gitignored but referenced in project.yml. If a fresh clone can't build, fix it — commit safe templates or generate them in project.yml, and explain which you chose.
3. Confirm these invariants still hold and show me where in code each lives: max 6 medications, max 8 slots/day, notifications scheduled per slot (not per drug) staying under the 64 pending limit, and the patient-review screen is mandatory before a parsed label can be saved.
4. Give me a short checklist I can run on a real iPhone: install, grant camera + notifications, scan/photo-pick a label, review, save, get a test reminder in 2 minutes, swipe-to-confirm, snooze, skip.

Do not change the design tokens in DESIGN.md / Theme.swift, and do not enable the RemoteInterpreter / LABEL_PROXY_URL.
```

### Prompt A2 — Prep for GitHub (send with / right after Prompt A)
```
Prep MedReminder for GitHub — code only, no feature changes:
1. Audit .gitignore and the repo contents: Swift sources, project.yml, DESIGN.md, README, tests, and .github/workflows belong in. XcodeGen-generated .xcodeproj, DerivedData, xcuserdata, signing certificates, provisioning profiles, API keys, and any real prescription label images/photos must stay OUT. Show me the final .gitignore and flag anything sensitive you find in the files.
2. Resolve the Config/Info.plist + Config/MedReminder.entitlements question from Prompt A so a fresh private clone + GitHub Actions can build.
3. Give me the exact terminal steps: git init, first commit, create a PRIVATE GitHub repo named medreminder-ios (GitHub CLI if available, otherwise web steps), add remote, push to main.
4. After the push, confirm the GitHub Actions iOS workflow triggered and report its result.
Do not make the repo public, and do not include my Apple ID, team ID, or any personal data in committed files — use placeholders and tell me where I'll fill them in locally.
```

## Naming (brainstorm 2026-10-17, undecided)
Category is crowded with generic Dose/Pill names already in use — DoseSignal, DoseAlert, DoseMed, Dosecast, EveryDose, Pillo, ChronoPill, ScanMyPills, Cadence — so avoid Dose*/Pill*/ScanMy* (checked via web search 2026-10-17; not a trademark clearance).
Top direction: **ClearSig** — "sig" is the pharmacy term for the directions on the label; tagline "Your label, made clear." Runners-up: SnapSig (scan + sig), LabelLoop, SigSimple. Working title stays MedReminder until Minh picks; App Store + trademark check required before committing.
- 2026-10-17 addendum — Minh asked for "med" / "sync" options: exact **MedSync is a bad pick** despite being obvious — already a live medication app (AnonexApps LLC, incl. label scanning + refill tracking, medsynctracking.cloud), plus MediSync AI and others, AND "med sync" is the generic pharmacy term for aligning refills to one pickup day, so it's confusing and hard to own. New candidates: **SigSync** (sig + sync; no direct app hit in search — new top sync pick), **MedsInSync** (patient-friendly phrase, distinct from MedSync), ClearMed / MedClear (med + the ClearSig idea), MedLoop. SyncMeds/MedsSync are too close to MedSync.
- 2026-10-17 addendum 2 — Minh asked for "alarm" / "reminder" names: that space is even more generic/taken — Med Reminder Pro, MedRemind, MedMinders, MedAlert, Pill Alarm (apps since 2018), DoseAlert all exist. Ownable hybrids: **RxAlarm** (clearest patient-facing alarm name), **SigAlarm**, **RemindRx / RxRemind**. Recommended strategy: don't put alarm/reminder in the brand — use the App Store subtitle for keywords, e.g. "SigSync: Medication Alarm & Reminder" or "RxAlarm: Scan, Schedule, Taken." Note the tone tension: "alarm" promises persistence but cuts against DESIGN.md's calm brand.
- **DECIDED 2026-10-17 ~20:50 CDT: Minh picked RemindRx** as the working/chosen name (display: **RemindRx**, subtitle suggestion: "Scan your label. Never miss a dose."). Collision check same day: no live App Store app under that exact name found in web search, BUT prior uses exist — a defunct PersonalMD RemindRx reminder service (pager/PDA era, in a published book), a Devpost hackathon project named RemindRx with a very similar scan-label concept, a GitHub student RemindRX project, and RemindrX (different spelling, Telegram bot). So: usable as working title, NOT trademark-cleared. Formal App Store Connect name check + USPTO search still required before launch/public branding. Rename prompt for Claude = Prompt N below.

### Prompt B — Safety-core tests
```
Add/complete unit tests for MedReminder's safety core only — ScheduleEngine and RuleBasedInterpreter.

Cover: QD, BID, TID, QID, every 6/8/12 hours, bedtime, PRN (no scheduled slots), before/after/with meals mapped against a sample routine, two meds merging into one slot, the 8-slot/day cap, and an unreadable/ambiguous sig that must return "needs manual choice" rather than guessing.
Each test: input sig text → expected slots. Report pass/fail counts. No UI changes.
```

### Prompt C — Notification audit
```
Audit NotificationScheduler in MedReminder end-to-end:
- Re-schedule correctly when a med is added, edited, paused, or deleted (no orphan notifications).
- Snooze schedules a one-off within the 8-notification buffer and doesn't exceed 64 pending total.
- Taken/skip cancels or updates that slot's state for today without cancelling the repeating weekly slot.
List every pending-notification scenario with its count, and fix any over-limit or orphan case you find. Report what you changed.
```

### Prompt D — Refill alerts (Roadmap #1, after A–C pass) — DONE 2026-10-18 on `feature/refill-alerts`
```
Implement refill alerts for MedReminder using the fields already stored (quantityDispensed, fillDate):
runoutDate = fillDate + quantityDispensed / dosesPerDay (from the med's scheduled doses/day; PRN meds: skip with an explanatory note in UI, don't guess).
Schedule local notifications at runout −7 days and −5 days, show days-remaining on the Medication detail screen, and recompute on edit/refill (new fillDate/quantity resets the alerts).
Respect the notification budget, use Theme tokens only, add unit tests for the runout calculation (including quantity not divisible evenly, and a refill that moves the date). This is a reminder, not medical advice — keep that wording in the alert copy.
```

### Prompt G — Refills remaining + renewal ladder + rescan new bottle — DONE 2026-10-18 on `feature/renewal-ladder`
```
(Summary of the prompt as sent.) Add optional refillsRemaining to Medication (manual entry; populate from the label only if
LabelInterpreter already extracts it — do not expand OCR scope). "Mark refilled": decrement (floor 0), update fill date/quantity
via the existing refill flow, replace alerts. When refillsRemaining == 0: daysSupply <= 45 -> renewal alert at runout -10,
> 45 -> runout -14; additive to -7/-5; refill tier of the budget gate; stable id refill-<id>-renewal; nil or > 0 = as today;
PRN excluded. Rescan new bottle: prompt "New bottle? Scan it to update this medication." after a 0-refill refill and at runout
with 0 refills; update the EXISTING record through the confirm-every-read review, highlighting changed fields; explicit
"Same as before" skip that records the patient's assertion with a date. UI: "2 refills left" / "No refills left — renewal needed".
Tests for all of the above, budget worst case <= 60; keep all 78 existing tests.
```

### Prompt F — RefillSync: align all refills to ONE pickup date — SHIPPED IN PR (draft) 2026-10-18 on `feature/refillsync`
Stacking note: branched from `origin/feature/renewal-ladder` @ 795a44f (PR #5). The PR's base is `feature/renewal-ladder`; **do not merge it before PR #5**. Not rebased onto main.
```
(Summary of the prompt as sent.) Pure SyncPlanner over non-PRN meds with computable runouts: one sync date (default =
earliest upcoming runout; or next occurrence of a chosen day of month); per med: runout, days to the sync date, status.
SAFETY LAW: align with pharmacy SHORT FILLS only — never extend a countdown past runout, never suggest stretching or
skipping doses. Runs out before -> "ask your pharmacy for a short fill of about N days to reach your sync date"
(days/doses from dosesPerDay and the gap); after -> refills early on the sync date. RefillSync screen from Medications:
sync date, per-med rows, pharmacist summary (share sheet if trivial); choice persists. With a sync date set, -7/-5 and
renewal-ladder alerts of synced meds use the SYNC date, through the same commit gate with stable ids; dose reminders
untouched; meds added later join; off restores per-med alerts exactly. PRN excluded (standard note); missing
quantity/fill date excluded with what's needed; 0 refills included, flagged "renewal needed first". Tests incl. safety
invariant and budget worst case <= 60 with sync on; all 105 existing tests pass. No safety-spec / budget changes.
```
Deviation (safety law wins over the "alerts against the sync date" wording): a med that runs out *before* the sync date keeps its own runout as the alert anchor (`SyncPlanner.alertAnchor` = min(runout, sync date)), because sync-date −7/−5 alerts could fire after it ran out. Already-ran-out meds are excluded (they need a refill now). Day-of-month choices are 1–28.

### Prompt E — Demo polish (last) — SHIPPED 2026-10-18 on `feature/demo-polish`
```
Polish MedReminder for a demo, no new medical logic:
1. Simple app icon using the DESIGN.md palette (primary blue on canvas, pill/dose motif, no text).
2. First-run onboarding (3 screens max): what it does, camera + notification permission priming, and "you always review the label before saving."
3. Empty states for Today and Medications that use Theme tokens, Dynamic Type, and one primary action per screen.
Report screenshots/descriptions of each. Don't add colors or fixed font sizes.
```

### Prompt H — Dosing-logic refinement — BUILT 2026-10-18 on `feature/dosing-logic` (draft PR)
```
(Summary of the spec as approved by Minh 2026-10-18.) 1 BID/q12h loose ~12 h (10-12 ok) from a patient-declared first
dose, collected at confirmation, editable. 2 TID spread over waking hours; never silently in the sleep window (wake/bed
settings, add if missing, 7:00 / 22:30); spacing into sleep -> anchor earlier, say why. 3 PRN: parse interval (q4-6h -> 4)
and daily max; no interval -> none invented; in-app guard (last, next OK, too-early with override, count vs max); one
availability reminder per med, fixed id, dose tier, through commit, replaced per dose, toggle, no snooze, in the 60 budget.
4 Weekly patterns (TIW start Sun/Mon/Tue, weekly weekday, QOD today/tomorrow start date) under one anchor UI; parser
recognizes them; QD time rules; RefillPlanner daysSupply = floor(q / (perWeek/7)). 5 QD morning = breakfast, evening =
dinner-bedtime midpoint (20:00), bedtime/HS = bedtime. 6 Label clock times win. 7 Levothyroxine + all PPIs (generic +
brand) 1 h before breakfast, exact token match. Keep meal-tied + strict q8h pins; gate, budget, no-guess invariants.
```
Deviations (code forced them; reported in the PR):
- `LabelInterpreterTests.testWeeklyIsNilNotOnceDaily` pinned "once weekly" / "every other day" → nil, which spec 4 reverses. Rewritten in place (same name): those now read as weekly patterns, never as once daily, and monthly / twice weekly stay nil. Count unchanged (124 existing).
- Wake/bedtime settings already existed (7:00 / **22:00**). Kept 22:00 instead of the spec's 22:30 default: `testFourTimesDailyEndsAtBedtime` and `testBedtime` pin 22:00 against `MealTimes.standard`, and changing it would silently move existing installs' bedtime reminders.
- Every-12-hours joins the loose BID anchor (spec 1's "BID / every-12-hours"); every other every-N-hours keeps strict interval math from wake-up (nuance section). Default q12h anchor stays wake-up (7:00 / 19:00, as before).
- Implementation choices the spec left open: TID gap 8 h max / 6 h min (the minimum is what makes "spacing lands in the sleep window" testable); a time inside the sleep window moves to the nearer edge (a pre-wake time moves *later*, to wake-up); special timing applies to once-a-day (and weekly) doses not tied to "with/after" meals and not labelled evening; a patient-declared first dose beats the table.

### Prompt I — Special-timing table expansion — BUILT 2026-10-18 on `feature/special-timing-expansion` (draft PR)
```
(Summary of the spec.) Tier 1 breakfast - 60 with reason: bisphosphonates alendronate (Fosamax), risedronate (Actonel),
ibandronate (Boniva) + class instructions (full glass of plain water, upright 30-60 min, nothing else by mouth before
breakfast), composing with weekly patterns (time of day, not days); iron salts ferrous sulfate / gluconate / fumarate
(suggestion). Tier 2 per-meal: meal - 60 via the existing before-meal offset, relation steered to before: sucralfate
(Carafate; bedtime not shifted), ampicillin, tetracycline; doxycycline / minocycline must NOT match. Tier 3 note only on
confirmation + detail: sildenafil (Viagra), ciprofloxacin (Cipro), levofloxacin. Exact token match, generic + listed
brands; substring and unlisted combination names do not match. Gate, no-guess, notification budget, DESIGN.md unchanged.
```
Deviations / resolutions (reported in the PR):
- Prompt H's `testLiothyronineAndAlendronateDoNotMatch` listed Alendronate and Fosamax as non-matches, which this spec reverses. Renamed `testLiothyronineDoesNotMatch` with those two removed (liothyronine assertions unchanged); `testEveryLevothyroxineAndPPINameMatchesOneHourBeforeBreakfast` now checks the Prompt H names are a subset of the before-breakfast tier instead of the whole table. The sleep-window property test also sweeps Sucralfate and exempts only the before-breakfast override. Count unchanged (164 existing).
- Combination products: token matching alone would match "omeprazole and sodium bicarbonate" or Pylera's "…, tetracycline". Any name with a combination marker is now no match (also for Prompt H entries), the safe direction.
- Added on judgment: delayed-release risedronate ("DR" / "delayed") is excluded, because it is taken right after breakfast.
- Tier 2 applies to meal-tied doses (before-meal relation, 1 to 4 times a day). Every-N-hours, bedtime and 5+-a-day schedules are unchanged, and the sleep window still protects (no override). The patient's "Any time" choice is respected.
- The confirmation and detail screens are both `MedicationFormView`, so one "Good to know" section covers both.

### Prompt J — Special-timing re-review — BUILT 2026-10-18 on `feature/timing-rereview` (draft PR)
```
(Summary of the spec.) No silent shifts: a saved med without custom times whose special-timing result changes is
not moved automatically. Persist the applied rule per med (stable id: drug entry + tier), additive optional SwiftData
fields (PR #5 pattern + device-migration caveat). timingReviewPending (newBottleReviewPending pattern); "Review
timing change" on Today + detail: name, current times, proposed times, reason; reminders keep the confirmed times;
no notifications for the review. Confirm -> apply + reschedule via the budget gate, flag clears, record updates;
Keep -> times stay, decision recorded, same rule never re-prompts, a later rule may. Proposal stored. Scope: custom
times never touched; new meds unaffected; Settings changes reschedule without a prompt; Tier 2 in scope; Tier 3 no
prompt.
```
Deviations / resolutions (reported in the PR):
- Rule id also carries the offset and a per-entry `version` (beyond "entry + tier"), so a changed offset or wording revision is a new rule; the table entries are all version 1.
- Migration: a med saved before this update has no recorded rule. Its reminders already follow the live table, so the first replan records that rule with no time change and no prompt (prompting for times already in effect would be noise). Only later rule changes prompt.
- A different rule that gives the same times (Tier 3, or a tier this schedule does not use) is recorded without a prompt. A rule removed from the table is a review too (proposal = no rule).
- The edit form keeps the med's recorded rule (renaming to another drug reads the table again), so editing never applies or reverts a pending or declined rule. A confirmed rescan applies the table's rule and clears a pending review (the rescan review showed those times).
- Both choices use the secondary button style (no nudged default; DESIGN.md "one filled primary" stays intact on Today).

### Prompt N — Rename MedReminder → RemindRx (send after Prompt A/A2, or fold into A)
```
Rename the app from MedReminder to RemindRx everywhere, no behavior changes:
1. Display name: RemindRx. Update project.yml (name, CFBundleDisplayName, targets/schemes), DESIGN.md title, README title, Theme/comments, and folder/target names if safe to do mechanically — if a folder/target rename risks breaking XcodeGen or tests, do the user-visible renames only and list what you left internal and why.
2. Bundle ID: change com.example.medreminder to com.example.remindrx as a placeholder and clearly flag the one line I need to replace with my real reverse-domain prefix before signing.
3. GitHub repo name in the README/A2 steps: remindrx-ios.
4. App Store subtitle draft (30 chars max for the name field rules — keep name as just "RemindRx"): subtitle = "Scan your label, never miss a dose" — count it and trim if it exceeds the subtitle limit.
5. Search the codebase for "MedReminder" afterward and report every remaining occurrence and whether it's intentional (internal) or missed.
Run the build + tests after the rename and report the result.
```

## Decisions for Minh (not Claude)
- ~~Real bundle ID~~ — decided: `com.minhtos.remindrx`. Signing team still to set locally (never committed)
- Test on his iPhone (camera + real notifications) vs CI-only for now
- Whether refill alerts are the portfolio-demo endpoint, or if icon/onboarding matters first

## Log
- 2026-10-17: Project started with Claude from Minh's original prompt. Scaffold/README/DESIGN shared with Pengu; tracking started. Status: defined, not yet verified building.
- 2026-10-17: Prompt N rename on branch `rename/remindrx` (see Status). Display name RemindRx, bundle `com.minhtos.remindrx`, subtitle "Scan labels, never miss a dose" recorded (store metadata only). Stage L passes; CI not yet run.
- 2026-10-18: Prompt D refill alerts on branch `feature/refill-alerts` (see Status). Stage L only; CI build/test still owed.
- 2026-10-18: Prompt G refills remaining + renewal ladder + rescan new bottle on branch `feature/renewal-ladder` (see Status). Prescriber is not a modeled field (not compared on rescan). Stage L only; CI build/test still owed.
- 2026-10-18: PR #5 (`feature/renewal-ladder`, 795a44f) CI green, 105 tests.
- 2026-10-18: Prompt F RefillSync on branch `feature/refillsync`, stacked on `feature/renewal-ladder` (see Status / Prompt F). Draft PR base = `feature/renewal-ladder`; merge after PR #5.
- 2026-10-18: Prompt E demo polish on branch `feature/demo-polish` (see Status): generated app icon, 3-page first-run onboarding, empty states. Screens described in words only; no Mac/simulator on the VM, so real screenshots await a Mac pass. Stage L only; CI build/test still owed.
- 2026-10-18: Prompt H dosing-logic refinement on branch `feature/dosing-logic` from main @ 4424620 (see Status / Prompt H). 40 new tests (124 → 164). Stage L pass; CI result and PR in the PR body / final report.
- 2026-10-18: Prompt I special-timing table expansion on branch `feature/special-timing-expansion` from main @ 5b8f5dd (see Status / Prompt I). 15 new tests (164 → 179). Stage L pass; CI result and PR in the PR body / final report.
- 2026-10-18: Prompt J special-timing re-review on branch `feature/timing-rereview` from main @ ceb28aa (see Status / Prompt J). 14 new tests (179 → 193). Stage L pass; CI result and PR in the PR body / final report.
- 2026-10-20: Project-setup gaps on branch `chore/project-setup-gaps`: CLAUDE.md + .project.json added; `./scripts/verify --ci [--wait]` is now a real Stage C (ios.yml run for exact HEAD, last "Executed N tests" > 0; exits 0 green / 1 failed / 2 cannot evaluate / 3 pending / 4 no run) and never touches verify-ok; scripts/verify pinned in manifest.txt. No Swift changes.
- 2026-10-20: Review M2 on branch `fix/m2-commit-ci-harness` (stacked on `chore/project-setup-gaps` @ 247b280): the `--ci` test harness (30 cases, fake gh, see its README.md) is copied from gitignored `.work/ci-harness/` (the originals stay there) into `scripts/verify.d/ci-harness/`; 30/30 from the new location. /review follow-ups R1-R3, R5-R8: README states what it does not cover and its side effects/prerequisites; 3 cases added (--wait with no run never sleeps, failure + pending -> 1, log fetch failure -> 2) and the ci-green check is an exact match; 33/33. Not pinned in manifest.txt; scripts/verify unchanged. No Swift changes.
- 2026-10-21: Review M1 + R4 on branch `fix/m1-push-run-evidence` from main @ 036f332: `./scripts/verify --ci` takes the test count and URL from the green push run (HEAD's tree), falling back to the first green run (stated in the output); classification unchanged. Counts now come from the run's job logs via the per-job API (`gh run view --json jobs` + `gh api .../actions/jobs/<id>/logs`), because `gh run view --log` silently returned no lines for runs 39539397564 and 39540638948 and made `--ci` on main exit 1 while CI was green. Job list/log API failure -> 2. Harness 44/44 (fake gh serves per-job logs; push-vs-PR evidence cases added). scripts/verify re-pinned in manifest.txt. No Swift changes.
- 2026-10-21: Review F2 + F3 on branch `fix/review-f2-f3` from main @ d11e74f. F2: the `--ci` fallback message says "no push run exists for <sha>" instead of "no push run for <sha> succeeded" (it only prints after every run for HEAD succeeded); wording only, scripts/verify re-pinned in manifest.txt. F3: two harness cases pin "last job with an `Executed` line wins" — reversed counts (193 then 7 -> 7, which a max would get wrong) and a last job with no `Executed` line (earlier job's count kept); harness 46/46. No Swift changes.
- 2026-10-21: F2+F3 review follow-up #1 on branch `fix/lock-fallback-wording-check` from main @ 2e23a84: the ci-harness PR-only fallback case now checks for "no push run exists" instead of "no push run" (which the old "no push run for <sha> succeeded" wording also matched); a scratch scripts/verify with the old wording fails that case (45/46). Harness 46/46. Harness only; scripts/verify unchanged. No Swift changes.
- 2026-10-21: PR #15 review follow-up on branch `fix/fallback-absent-check` from main @ b01c804: the ci-harness "push + PR green" count check now also requires that "no push run" is absent, so the fallback note can't print when the push run is used; a scratch scripts/verify that always prints it fails that case (45/46), and the old harness passed it (46/46). Harness 46/46. Harness only; scripts/verify unchanged. No Swift changes.
- 2026-10-21: L1 option (c), second commit on `fix/fallback-absent-check`: the scripts/verify header no longer claims every non-green Stage C outcome leaves `.claude/ci-green` absent; it names the exception (a usage error exits 2 before the marker is touched, so a stale, SHA-bound marker survives an argument typo). Comment only, no behaviour change; scripts/verify re-pinned in manifest.txt. Harness 46/46 (bogus-arg cases unchanged). No Swift changes.
- 2026-10-21: PR #16 review follow-ups #1 + #2, first commit on `fix/pr16-followups` from main @ 7cb17f6: the scripts/verify header now says a stale `.claude/ci-green` "records only its own SHA" (dropping "cannot certify another commit", which described a marker reader that does not exist yet), and the exit legend reads "2 cannot evaluate / usage error" (usage errors exit 2 before the marker is touched). Comment only, no behaviour change; scripts/verify re-pinned in manifest.txt. No Swift changes.
- 2026-10-21: PR #16 review follow-up #4, second commit on `fix/pr16-followups`: the ci-harness `run.sh` checks the verify-script path argument up front; a missing file prints one error naming the path to stderr and exits 2 before any case runs, instead of 47 misleading per-case failures with exit 127s. No case or assertion changed; harness 46/46. Harness only; scripts/verify unchanged. No Swift changes.
- 2026-10-21: PR #16 /review findings #1 + #2, third commit on `fix/pr16-followups`: docs sync for this branch's own changes. ci-harness README "Run it" now documents the missing-path guard (prints `harness: verify script not found: <path>`, exits 2 before any case runs); CLAUDE.md's `--ci` exit list now reads "2 cannot evaluate / usage error", matching the scripts/verify header. Docs only; no manifest change (neither file is pinned). Finding #3 (unreadable-file edge in the guard) parked for Minh. Harness 46/46. No Swift changes.
- 2026-10-21: PR #17 review finding #3 on branch `fix/harness-guard-readable` from main @ 8db1834: the ci-harness `run.sh` path guard now also requires the verify script to be readable (`-f && -r`); a missing or unreadable path prints `harness: verify script not found or not readable: <path>` to stderr and exits 2 before any case runs, instead of an unreadable file producing "1 passed, 47 failed". README "Run it" sentence updated to match. No case or assertion changed; harness 46/46. Harness only; scripts/verify unchanged; no manifest change (neither file is pinned). No Swift changes.
- 2026-10-21: The `require-ci-green` hook is installed on this VM as a global, opt-in PreToolUse hook (`~/.claude/hooks/require-ci-green.sh`, hook tests 15/15): it blocks `gh pr create` / `gh pr ready` / `gh pr merge` unless `.claude/ci-green` matches HEAD, in projects whose `.project.json` sets `conventions.ci` (this repo does). Doc sync on branch `chore/docs-require-ci-green` from main @ f23bf2b: CLAUDE.md no longer calls the rule "not yet enforced", and the PLAN.md §4.3 gate-table row no longer describes a project-scoped hook. Docs only; no manifest change (none of the three files is pinned). No Swift changes.
- 2026-10-21: Item #6 (CI toolchain pin, approved D3/D6/D8) on branch `fix/ios-yml-pinning` from main @ 4111852: `ios.yml` runs on `macos-26` with `DEVELOPER_DIR` = Xcode 26.6 and fails fast unless `xcodebuild -version` reports exactly "Xcode 26.6"; the simulator resolver only picks runtimes at or below the pinned iOS SDK (from `xcodebuild -showsdks`); the test step tees its log and writes `$RUNNER_TEMP/MedReminder.xcresult`; an always-run step writes the last "Executed N tests" count, Xcode and image versions to the step summary and the `.xcresult` is uploaded (14 days); a final guard fails the job on a missing or zero count. Count/guard blocks checked locally against 193 / 0 / no-Executed fixtures (pass / fail / fail). ios.yml re-pinned in manifest.txt; PLAN §4.2 and §5 item 5, CLAUDE.md and IMPORT.md F4 synced. Stage C (`scripts/verify`) and stage_l.py unchanged. No Swift changes.
- 2026-10-21: /review blocker, second commit on `fix/ios-yml-pinning`: the simulator resolver set `SDKS` only for `xcrun` (first command of the pipeline), so its Python died with `KeyError: 'SDKS'` in run 39712066897; it now passes `SDKS` to `python3`. The Xcode check also captures `xcodebuild -version` errors so its own message prints when Xcode 26.6 is missing. That run showed the macos-26-arm64 image's Xcode 26.6 (17F113) ships the iOS 26.5 simulator SDK, so the runtime cap is 26.5. The local resolver check now runs the whole step through bash with fake `xcodebuild`/`xcrun` (red 1/3 before the fix, 3/3 after). ios.yml re-pinned in manifest.txt. No Swift changes.
- 2026-10-21: Item #7 (review L2, approved incl. D7) on branch `fix/verify-exit-contract` from main @ 5d79a40: `scripts/verify --ci` keeps its exit contract when git, `sleep` or the filesystem fail. Five explicit guards (stale ci-green removal, `git status`, `git rev-parse HEAD`, the `--wait` sleep, the ci-green write) plus a Stage C `set -E` ERR trap exit 2 with one `CANNOT EVALUATE` line instead of a foreign code (1, 128). Fail-open fixed: a failed `git status` (corrupt index; on git 2.43 `rev-parse HEAD` still succeeds) used to read as a clean tree, so Stage C could exit 0 and write ci-green — it now exits 2. Harness 46 -> 60 cases; all 14 new ones failed against main's script. Stage L and success-path output unchanged. scripts/verify re-pinned; CLAUDE.md exit list synced. No Swift changes.
- 2026-10-21: Cosmetic nits A-D (PR #16-#18 review records) on branch `chore/cosmetic-nits` from main @ 4c202f9. (A) ci-harness `run.sh` checks both copies of the script under test: a failed `cp`/`chmod` prints `harness: cannot copy verify script to <dir>/scripts/verify: <error>` to stderr and exits 2, instead of running the cases against a missing or non-executable file; a new nested fake-`cp` case covers the first copy (the unborn-HEAD copy shares the same guard) (harness 60 -> 61; red against an unguarded mutant). (B) the path-guard message is now `not a readable regular file` (was `not found or not readable`, wrong for a directory). (C) L5: `.project.json` `conventions.test` kept (the VM-wide `_template` schema, `/new-project`, `/verify` and the verifier agent outside this repo define and read it); CLAUDE.md now says it runs Stage L, which runs no tests. (D) L6: the manifest header and the stage_l.py manifest PASS/FAIL details no longer claim the hashes come from tmm.zip; check names and PASS/FAIL classifications unchanged; stage_l.py still not pinned (Q3/I1). scripts/verify unchanged. No Swift changes.
- 2026-10-21: End-of-horizon notice (approved by Minh, all 8 decision defaults) on branch `feat/horizon-notice` from main @ 4c202f9: every replenish schedules one fixed-id notice (`horizon-notice`, dose tier, `noSlot`, no dose event) at wake-up on the day before the first one-off dose the 3-day horizon has not scheduled (lookahead 7 days past the horizon; A1: start dates are at most tomorrow, so 14 was not needed). Fires once; no `DOSE` category (no Snooze), `.active`; copy names no medication. The scheduler's removal predicate gains the `horizon-` prefix, nudges' budget subtracts it, and `ReminderCenter.removeDelivered(ids:)` clears a delivered notice on every run. `maxHorizonNoticeRequests = 1`, never-evicted worst case 57 ≤ 60; Stage L invariant added. New HorizonNoticeTests (10). CI green on 322d292 (203 tests, run 39718807861). Real-device checklist (not CI-coverable): add a Monday-only medication, advance the device date past the horizon, observe the notice at wake-up the day before Monday (no Snooze button, no medication name), open the app, confirm the notice moved (Notification Center entry cleared, next one pending).
- 2026-10-22: Push-run-only CI (approved by Minh 2026-10-22) on branch `chore/push-only-ci` from origin/main: GitHub Actions quota exhausted (run 39761163721 on main was not started: "recent account payments have failed or your spending limit needs to be increased"), and every branch ran twice (push + pull_request). `ios.yml` now triggers on `push` (`paths-ignore: '**.md'`) and `workflow_dispatch`; the toolchain pin, simulator resolver and test-count guard are unchanged. New rule: the green push run on the exact head SHA is the merge gate; the exception path is to merge `origin/main` into the branch and let its push run test the combined tree; a manual `workflow_dispatch` run on a branch is available when a run is needed on demand (e.g. a ci-green marker for a docs-only change, whose push is paths-ignored). ios.yml re-pinned in manifest.txt; PLAN §4.2 synced. `scripts/verify` unchanged (Stage C already prefers the green push run and does not require a PR run). No Swift changes.
