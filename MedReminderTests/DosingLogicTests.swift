import XCTest
@testable import MedReminder

/// Prompt H dosing logic: first-dose anchoring, sleep-window protection, the waking-hours spread for 3 times a day,
/// once-a-day defaults, label-stated times, the special-timing table, weekly patterns and the as-needed guard.
final class DoseAnchorTests: XCTestCase {
    let meals = MealTimes.standard   // wake 7:00, bkfst 8:00, lunch 12:30, dinner 18:00, bed 22:00

    private func spec(_ f: Frequency, _ r: MealRelation = .none, first: Int? = nil,
                      timeOfDay: DoseTimeOfDay = .morning, name: String = "") -> MedicationSpec {
        MedicationSpec(id: UUID(), frequency: f, relation: r, weekdays: Set(1...7), customMinutes: [],
                       firstDoseMinute: first, timeOfDay: timeOfDay, specialTiming: SpecialTiming.match(name: name))
    }

    private func suggest(_ s: MedicationSpec, _ m: MealTimes? = nil) -> DoseSuggestion {
        ScheduleEngine.suggestion(for: s, meals: m ?? meals)
    }

    // MARK: Twice a day / every 12 hours (loose ~12 h, 10-12 h acceptable)

    func testTwiceDailyDefaultsToTwelveHoursFromBreakfast() {
        XCTAssertEqual(suggest(spec(.timesDaily(2))), DoseSuggestion(minutes: [8 * 60, 20 * 60], notes: []))
    }

    func testTwiceDailyFollowsDeclaredFirstDose() {
        XCTAssertEqual(suggest(spec(.timesDaily(2), first: 9 * 60)).minutes, [9 * 60, 21 * 60])
    }

    func testTwiceDailyTightensTowardTenHoursBeforeShifting() {
        let s = suggest(spec(.timesDaily(2), first: 11 * 60))
        XCTAssertEqual(s.minutes, [11 * 60, 22 * 60])          // 11 h apart: acceptable, no shift
        XCTAssertEqual(s.notes, [])
    }

    func testTwiceDailyShiftsAnchorEarlierAndSaysWhy() {
        let s = suggest(spec(.timesDaily(2), first: 13 * 60))
        XCTAssertEqual(s.minutes, [12 * 60, 22 * 60])
        XCTAssertEqual(s.notes, [.shiftedEarlier(from: 13 * 60, to: 12 * 60)])
        XCTAssertTrue(s.notes[0].text.contains("sleep hours"))
    }

    func testEveryTwelveHoursIsAnchoredLikeTwiceDaily() {
        XCTAssertEqual(suggest(spec(.everyHours(12))).minutes, [7 * 60, 19 * 60])
        let late = suggest(spec(.everyHours(12), first: 14 * 60))
        XCTAssertEqual(late.minutes, [12 * 60, 22 * 60])
        XCTAssertEqual(late.notes, [.shiftedEarlier(from: 14 * 60, to: 12 * 60)])
    }

    func testFirstDoseInsideSleepWindowMovesOutAndSaysWhy() {
        let late = suggest(spec(.timesDaily(1), first: 23 * 60 + 30))
        XCTAssertEqual(late.minutes, [22 * 60])
        XCTAssertEqual(late.notes, [.movedOutOfSleep(from: 23 * 60 + 30, to: 22 * 60)])
        XCTAssertEqual(suggest(spec(.timesDaily(1), first: 5 * 60)).minutes, [7 * 60])
    }

    func testAnchorMathWithBedtimeAfterMidnight() {
        var owl = meals
        owl.wake = 9 * 60; owl.bedtime = 60
        XCTAssertEqual(suggest(spec(.timesDaily(2), first: 10 * 60), owl).minutes, [10 * 60, 22 * 60])
        XCTAssertEqual(suggest(spec(.timesDaily(3), first: 9 * 60), owl).minutes, [60, 9 * 60, 17 * 60])
        XCTAssertEqual(suggest(spec(.timesDaily(1), first: 3 * 60), owl).minutes, [60])   // nearer bedtime
    }

    // MARK: 3 times a day: spread over waking hours, not strict q8h

    func testThreeTimesDailySpreadsOverWakingHours() {
        let s = suggest(spec(.timesDaily(3)))
        XCTAssertEqual(s.minutes, [8 * 60, 15 * 60, 22 * 60])
        XCTAssertNotEqual(s.minutes, [0, 8 * 60, 16 * 60])     // not 8:00 / 16:00 / 0:00
        XCTAssertEqual(s.notes, [])
    }

    func testThreeTimesDailyFromWakeUp() {
        XCTAssertEqual(suggest(spec(.timesDaily(3), first: 7 * 60)).minutes, [7 * 60, 14 * 60 + 30, 22 * 60])
    }

    func testThreeTimesDailyShiftsEarlierWhenStartedLate() {
        let s = suggest(spec(.timesDaily(3), first: 12 * 60))
        XCTAssertEqual(s.minutes, [10 * 60, 16 * 60, 22 * 60])
        XCTAssertEqual(s.notes, [.shiftedEarlier(from: 12 * 60, to: 10 * 60)])
    }

    func testMealTiedAndIntervalTimingUnchanged() {
        XCTAssertEqual(suggest(spec(.timesDaily(3), .before, first: 12 * 60)).minutes, [7 * 60 + 30, 12 * 60, 17 * 60 + 30])
        XCTAssertEqual(suggest(spec(.everyHours(8))).minutes, [7 * 60, 15 * 60, 23 * 60])
    }

    // MARK: Once a day

    func testOnceDailyMorningIsBreakfastSetting() {
        var m = meals
        m.breakfast = 7 * 60 + 15
        XCTAssertEqual(suggest(spec(.timesDaily(1)), m).minutes, [7 * 60 + 15])
    }

    func testEveningIsBetweenDinnerAndBedtimeAndDistinctFromBedtime() {
        let evening = suggest(spec(.timesDaily(1), timeOfDay: .evening))
        XCTAssertEqual(evening.minutes, [20 * 60])
        XCTAssertEqual(evening.notes, [.evening])
        XCTAssertEqual(suggest(spec(.bedtime)).minutes, [22 * 60])
        var m = meals
        m.dinner = 18 * 60 + 30; m.bedtime = 22 * 60 + 30
        XCTAssertEqual(suggest(spec(.timesDaily(1), timeOfDay: .evening), m).minutes, [20 * 60 + 30])
        XCTAssertEqual(suggest(spec(.bedtime), m).minutes, [22 * 60 + 30])
    }

    // MARK: Special timing (levothyroxine + PPIs: 1 hour before breakfast)

    static let tableNames = ["levothyroxine", "Synthroid", "Levoxyl", "Tirosint", "Unithroid", "Euthyrox",
                             "omeprazole", "Prilosec", "esomeprazole", "Nexium", "pantoprazole", "Protonix",
                             "lansoprazole", "Prevacid", "dexlansoprazole", "Dexilant", "rabeprazole", "Aciphex"]

    func testEveryLevothyroxineAndPPINameMatchesOneHourBeforeBreakfast() {
        // Prompt I grew the table (see SpecialTimingTests); every Prompt H name is still a before-breakfast entry.
        XCTAssertTrue(Set(Self.tableNames.map { $0.lowercased() }).isSubset(of: SpecialTiming.names(.beforeBreakfast)))
        for name in Self.tableNames {
            for variant in [name, name.uppercased(), "\(name.capitalized) 40 mg DR"] {
                let s = spec(.timesDaily(1), name: variant)
                XCTAssertNotNil(s.specialTiming, variant)
                let suggestion = suggest(s)
                XCTAssertEqual(suggestion.minutes, [7 * 60], variant)
                XCTAssertEqual(suggestion.notes.first?.text.contains("1 hour before breakfast"), true, variant)
            }
        }
    }

    func testEsomeprazoleIsItsOwnEntry() {
        XCTAssertEqual(SpecialTiming.match(name: "Esomeprazole Magnesium")?.generic, "esomeprazole")
        XCTAssertEqual(SpecialTiming.match(name: "Omeprazole")?.generic, "omeprazole")
        XCTAssertEqual(SpecialTiming.match(name: "Dexlansoprazole")?.generic, "dexlansoprazole")
        XCTAssertEqual(SpecialTiming.match(name: "NEXIUM 24HR")?.generic, "esomeprazole")
        XCTAssertEqual(SpecialTiming.match(name: "Synthroid")?.generic, "levothyroxine")
    }

    /// Alendronate and Fosamax left this list in Prompt I, which adds them to the table on purpose.
    func testLiothyronineDoesNotMatch() {
        for name in ["Liothyronine", "LIOTHYRONINE SODIUM 25 MCG", "Cytomel",
                     "Metformin Hcl", "Levothyroxinex", ""] {
            XCTAssertNil(SpecialTiming.match(name: name), name)
        }
        XCTAssertEqual(suggest(spec(.timesDaily(1), name: "Liothyronine")).minutes, [8 * 60])
    }

    func testSpecialTimingOverridesMorningDefaultAndSleepShift() {
        var early = meals
        early.breakfast = 7 * 60 + 30                         // 1 h before = 6:30, before the 7:00 wake-up
        let s = suggest(spec(.timesDaily(1), name: "Levothyroxine"), early)
        XCTAssertEqual(s.minutes, [6 * 60 + 30])
        XCTAssertEqual(s.notes, [.specialTiming(generic: "levothyroxine", reason: SpecialTiming.emptyStomachReason)])
        // "On an empty stomach" reads as before meals: still 1 hour before breakfast, not 30 minutes.
        XCTAssertEqual(suggest(spec(.timesDaily(1), .before, name: "Levothyroxine")).minutes, [7 * 60])
    }

    func testLabelEveningOrMealWinsOverSpecialTiming() {
        XCTAssertEqual(suggest(spec(.timesDaily(1), timeOfDay: .evening, name: "Omeprazole")).minutes, [20 * 60])
        XCTAssertEqual(suggest(spec(.timesDaily(1), .with, name: "Omeprazole")).minutes, [8 * 60])
        XCTAssertEqual(suggest(spec(.timesDaily(1), first: 9 * 60, name: "Omeprazole")).minutes, [9 * 60])  // patient's own
    }

    // MARK: Property: never inside the sleep window (except the special-timing override)

    func testNoSuggestedDoseFallsInsideSleepWindow() {
        let frequencies: [Frequency] = [.timesDaily(1), .timesDaily(2), .timesDaily(3), .timesDaily(4), .timesDaily(5),
                                        .timesDaily(8), .everyHours(12), .bedtime, .weekly(.threeTimes),
                                        .weekly(.once), .weekly(.everyOtherDay)]
        let firstDoses: [Int?] = [nil] + stride(from: 0, to: 1440, by: 30).map { Optional($0) }
        var checked = 0
        for wake in [5 * 60, 6 * 60 + 30, 7 * 60, 8 * 60] {
            for awakeHours in [14, 15, 16, 17] {
                var m = MealTimes()
                m.wake = wake
                m.bedtime = (wake + awakeHours * 60) % 1440
                m.breakfast = wake + 30; m.lunch = wake + 5 * 60; m.dinner = wake + 11 * 60
                let window = WakeWindow(m)
                for f in frequencies {
                    for relation in MealRelation.allCases {
                        for timeOfDay in DoseTimeOfDay.allCases {
                            for first in firstDoses {
                                for name in ["", "Metformin", "Omeprazole", "Sucralfate"] {
                                    let s = spec(f, relation, first: first, timeOfDay: timeOfDay, name: name)
                                    let suggestion = ScheduleEngine.suggestion(for: s, meals: m)
                                    // Only the before-breakfast tier overrides; 1 hour before each meal is protected.
                                    let viaOverride = ScheduleEngine.specialTimingApplies(s) && suggestion.notes.contains {
                                        if case .specialTiming = $0 { return true } else { return false }
                                    }
                                    for minute in suggestion.minutes where !viaOverride {
                                        XCTAssertTrue(window.contains(minute),
                                                      "\(f) \(relation) first \(String(describing: first)) \(name): \(minute) asleep (wake \(wake), \(awakeHours) h)")
                                    }
                                    checked += 1
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(checked, 10_000)
    }
}

final class DosingParserTests: XCTestCase {
    let parser = RuleBasedInterpreter()
    let meals = MealTimes.standard

    private func sig(_ s: String, name: String = "DRUGNAME") -> ParsedLabel { parser.parse("\(name) 10 MG\n\(s)") }

    func testEveningAndBedtimeParseDistinctly() {
        for s in ["Take 1 tablet at night", "Take 1 tablet in the evening", "Take 1 tablet every evening", "Take 1 tablet nightly"] {
            XCTAssertEqual(sig(s).frequency, .timesDaily(1), s)
            XCTAssertEqual(sig(s).timeOfDay, .evening, s)
        }
        XCTAssertEqual(sig("Take 1 tablet at bedtime").frequency, .bedtime)
        XCTAssertEqual(sig("Take 1 tablet by mouth qhs").frequency, .bedtime)
        XCTAssertEqual(sig("Take 1 tablet daily").timeOfDay, .morning)
        XCTAssertNil(sig("Take 1 tablet every morning and evening").frequency)    // no count: don't guess
    }

    func testLabelStatedClockTimesParse() {
        XCTAssertEqual(sig("Take 1 tablet twice daily at 9 AM and 9 PM").statedMinutes, [9 * 60, 21 * 60])
        XCTAssertEqual(sig("Take 1 tablet daily at 9:30 p.m.").statedMinutes, [21 * 60 + 30])
        XCTAssertEqual(sig("Take 1 tablet daily at noon").statedMinutes, [12 * 60])
        XCTAssertEqual(sig("Take 1 tablet daily at 12 am").statedMinutes, [0])
        XCTAssertEqual(sig("Take 1 tablet daily").statedMinutes, [])
    }

    func testLabelStatedTimesWinOverAnchorMathAndSpecialTiming() {
        var omeprazole = MedicationDraft(parsed: sig("Take 1 capsule daily at 8 AM", name: "OMEPRAZOLE"))
        XCTAssertEqual(omeprazole.customMinutes, [8 * 60])
        XCTAssertTrue(omeprazole.timesFromLabel)
        XCTAssertEqual(omeprazole.spec().map { ScheduleEngine.times(for: $0, meals: meals) }, [8 * 60])   // not 7:00
        XCTAssertFalse(omeprazole.isReadyToSave)                // still needs the patient's confirmation
        omeprazole.confirmedAgainstLabel = true
        XCTAssertTrue(omeprazole.isReadyToSave)

        let twice = MedicationDraft(parsed: sig("Take 1 tablet twice daily at 9 AM and 9 PM"))
        XCTAssertEqual(twice.spec().map { ScheduleEngine.times(for: $0, meals: meals) }, [9 * 60, 21 * 60])

        let one = MedicationDraft(parsed: sig("Take 1 tablet twice daily, first dose at 7 AM"))
        XCTAssertEqual(one.firstDoseMinute, 7 * 60)            // one time for two doses: it anchors the math
        XCTAssertEqual(one.spec().map { ScheduleEngine.times(for: $0, meals: meals) }, [7 * 60, 19 * 60])
    }

    // MARK: Weekly patterns

    func testWeeklyPatternsParse() {
        XCTAssertEqual(sig("Take 1 tablet three times a week").frequency, .weekly(.threeTimes))
        XCTAssertEqual(sig("Take 1 tablet 3 times weekly").frequency, .weekly(.threeTimes))
        XCTAssertEqual(sig("Take 1 tablet by mouth once weekly").frequency, .weekly(.once))
        XCTAssertEqual(sig("Take 1 tablet once a week").frequency, .weekly(.once))
        XCTAssertEqual(sig("Take 1 tablet every other day").frequency, .weekly(.everyOtherDay))
        XCTAssertEqual(sig("Take 1 tablet every 2 days").frequency, .weekly(.everyOtherDay))
    }

    func testOutOfScopeAndAmbiguousLongSchedulesStayUnreadable() {
        for s in ["Take 1 tablet twice weekly", "Take 1 tablet twice a week", "Take 1 tablet once monthly",
                  "Take 1 tablet every 3 days", "Take 1 tablet every 2 weeks", "Take 1 tablet 4 times a week",
                  "Take 1 tablet once weekly or every other day"] {
            XCTAssertNil(sig(s).frequency, s)
        }
    }

    func testScannedWeeklyPatternNeedsAnchorBeforeSaving() {
        var draft = MedicationDraft(parsed: sig("Take 1 tablet three times a week"))
        draft.confirmedAgainstLabel = true
        XCTAssertFalse(draft.anchorChosen)
        XCTAssertFalse(draft.isReadyToSave)                     // every day is not a 3-times-a-week anchor
        draft.weekdays = [2, 4, 6]
        XCTAssertTrue(draft.isReadyToSave)

        var weekly = MedicationDraft(parsed: sig("Take 1 tablet once weekly"))
        weekly.confirmedAgainstLabel = true
        XCTAssertFalse(weekly.isReadyToSave)
        weekly.weekdays = [4]
        XCTAssertTrue(weekly.isReadyToSave)

        var qod = MedicationDraft(parsed: sig("Take 1 tablet every other day"))
        qod.confirmedAgainstLabel = true
        XCTAssertFalse(qod.isReadyToSave)                       // start date not chosen yet
        qod.startDate = Date()
        XCTAssertTrue(qod.isReadyToSave)
    }

    // MARK: As needed

    func testPRNIntervalParsing() {
        XCTAssertEqual(sig("Take 1 tablet every 6 hours as needed for pain").prnIntervalHours, 6)
        XCTAssertEqual(sig("Take 1 tablet q4-6h PRN").prnIntervalHours, 4)
        XCTAssertEqual(sig("Take 1 tablet every 4 to 6 hours as needed").prnIntervalHours, 4)
        XCTAssertEqual(sig("Take 1 tablet q6h prn").prnIntervalHours, 6)
        XCTAssertEqual(sig("Take 1 tablet q4-6h PRN").frequency, .asNeeded)
    }

    func testPRNWithoutIntervalNeverInventsOne() {
        for s in ["Take 1 tablet as needed for pain", "Dissolve 1 tablet every 5 minutes as needed", "Use as needed"] {
            let parsed = sig(s)
            XCTAssertEqual(parsed.frequency, .asNeeded, s)
            XCTAssertNil(parsed.prnIntervalHours, s)
            XCTAssertNil(MedicationDraft(parsed: parsed).prnIntervalHours, s)
        }
        let plan = PRNPlan(medicationID: UUID(), name: "A", intervalHours: nil, maxPerDay: nil,
                           reminderEnabled: true, doses: [Date()])
        XCTAssertNil(PRNGuard.nextOK(plan))
        XCTAssertNotNil(PRNGuard.status(plan, now: Date()).lastTaken)
        XCTAssertEqual(PRNGuard.warnings(plan, loggingAt: Date()), [])
        XCTAssertEqual(NotificationBudget.prnReminders([plan], now: Date().addingTimeInterval(-60)), [])
    }

    func testPRNDailyMaxParsing() {
        XCTAssertEqual(sig("Take 2 tablets every 6 hours as needed. Max 8 tablets/day").prnMaxPerDay, 4)
        XCTAssertEqual(sig("Take 1 tablet every 6 hours as needed. Do not exceed 4 doses in 24 hours").prnMaxPerDay, 4)
        XCTAssertEqual(sig("Take 1 tablet as needed, maximum of 6 tablets per day").prnMaxPerDay, 6)
        XCTAssertNil(sig("Take 1-2 tablets every 4 hours as needed. Max 8 tablets per day").prnMaxPerDay)   // not countable
        XCTAssertNil(sig("Take 1 capsule as needed. Max 6 tablets a day").prnMaxPerDay)                    // unit mismatch
        XCTAssertNil(sig("Take 3 tablets as needed. Max 8 tablets a day").prnMaxPerDay)                    // 8 / 3
        XCTAssertNil(sig("Take 1 tablet as needed").prnMaxPerDay)
    }
}

final class PRNGuardTests: XCTestCase {
    var cal = Calendar(identifier: .gregorian)

    private func date(_ day: Int, _ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 10, day: day, hour: h, minute: m))!
    }

    private func plan(interval: Int? = 6, max: Int? = nil, enabled: Bool = true, doses: [Date]) -> PRNPlan {
        PRNPlan(medicationID: UUID(), name: "Ibuprofen 200 mg", intervalHours: interval, maxPerDay: max,
                reminderEnabled: enabled, doses: doses)
    }

    func testNextDoseOKAndTooEarlyWarning() {
        let p = plan(doses: [date(19, 8), date(19, 10)])
        XCTAssertEqual(PRNGuard.status(p, now: date(19, 11), calendar: cal).lastTaken, date(19, 10))
        XCTAssertEqual(PRNGuard.nextOK(p), date(19, 16))
        XCTAssertEqual(PRNGuard.warnings(p, loggingAt: date(19, 15, 59), calendar: cal),
                       [.tooEarly(nextOK: date(19, 16), intervalHours: 6)])
        XCTAssertEqual(PRNGuard.warnings(p, loggingAt: date(19, 16), calendar: cal), [])
        XCTAssertTrue(PRNGuard.text(.tooEarly(nextOK: date(19, 16), intervalHours: 6)).contains("at least 6 hours"))
    }

    func testDosesTodayCountAgainstLabelMax() {
        let p = plan(interval: 4, max: 3, doses: [date(18, 23), date(19, 6), date(19, 11), date(19, 16)])
        let status = PRNGuard.status(p, now: date(19, 21), calendar: cal)
        XCTAssertEqual(status.dosesToday, 3)                    // yesterday's 23:00 dose is not today's
        XCTAssertEqual(status.maxPerDay, 3)
        XCTAssertEqual(PRNGuard.warnings(p, loggingAt: date(19, 21), calendar: cal), [.dailyMaxReached(taken: 3, max: 3)])
        XCTAssertEqual(PRNGuard.warnings(p, loggingAt: date(20, 8), calendar: cal), [])
    }

    func testAvailabilityReminderAtLastDosePlusInterval() {
        let p = plan(doses: [date(19, 10)])
        let reminders = NotificationBudget.prnReminders([p], now: date(19, 10, 1))
        XCTAssertEqual(reminders.count, 1)
        XCTAssertEqual(reminders.first?.id, "\(Reminder.prnPrefix)\(p.medicationID.uuidString)")
        XCTAssertEqual(reminders.first?.kind, .dose)
        XCTAssertEqual(reminders.first?.trigger, .at(date(19, 16)))
        XCTAssertEqual(reminders.first?.body, "You may take Ibuprofen 200 mg again if needed.")
        XCTAssertEqual(NotificationBudget.prnReminders([plan(enabled: false, doses: [date(19, 10)])], now: date(19, 11)), [])
        XCTAssertEqual(NotificationBudget.prnReminders([p], now: date(19, 16, 1)), [])   // already passed
        XCTAssertEqual(NotificationBudget.prnReminders([plan(doses: [])], now: date(19, 11)), [])
    }

    func testAvailabilityReminderIsReplacedNotStacked() async {
        let center = FakeReminderCenter(), clock = Clock(date(19, 10, 5))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        var p = plan(doses: [date(19, 10)])
        func prnPending() -> [Reminder] { center.pending.values.filter(\.isPRNAvailability) }
        func run() async {
            await scheduler.reschedule(specs: [], names: [:], meals: .standard, followUps: .init(), resolved: [], prn: [p])
        }

        await run()
        XCTAssertEqual(prnPending().map(\.trigger), [.at(date(19, 16))])
        clock.now = date(19, 13)
        p.doses.append(date(19, 13))                            // logged again (after the too-early override)
        await run()
        XCTAssertEqual(prnPending().map(\.trigger), [.at(date(19, 19))])
        p.reminderEnabled = false
        await run()
        XCTAssertEqual(prnPending(), [])
    }

    func testBudgetWorstCaseWithPRNFitsUnderCap() async {
        XCTAssertEqual(NotificationBudget.maxPRNRequests, 6)
        let neverEvictedPlusRefill = NotificationBudget.maxDoseRequests + NotificationBudget.maxPRNRequests
            + NotificationBudget.maxRefillRequests + NotificationBudget.maxRenewalRequests
        XCTAssertEqual(neverEvictedPlusRefill, 56)              // 32 + 6 + 12 + 6
        XCTAssertLessThanOrEqual(neverEvictedPlusRefill, NotificationBudget.cap)

        let slotMinutes = [6 * 60, 8 * 60, 10 * 60, 12 * 60, 14 * 60, 16 * 60, 18 * 60, 20 * 60]
        func spec(_ days: Set<Int> = Set(1...7)) -> MedicationSpec {
            MedicationSpec(id: UUID(), frequency: .timesDaily(8), relation: .none, weekdays: days, customMinutes: slotMinutes)
        }
        let specs = [spec([1, 3, 5, 7]), spec([2, 4, 6])] + (0..<4).map { _ in spec() }
        let supplies = specs.map {
            RefillSupply(medicationID: $0.id, name: "Med", frequency: $0.frequency, weekdays: $0.weekdays,
                         quantity: 480, fillDate: date(19, 0), refillsRemaining: 0)
        }
        let plans = (0..<6).map { _ in plan(interval: 4, doses: [date(19, 0)]) }
        let center = FakeReminderCenter(), clock = Clock(date(19, 0, 30))
        let scheduler = NotificationScheduler(center: center, calendar: cal, now: { clock.now })
        let nudges = FollowUpSettings(enabled: true, intervalMinutes: 15, count: 3)
        func run() async {
            await scheduler.reschedule(specs: specs, names: [:], meals: .standard, followUps: nudges, resolved: [],
                                       refills: supplies, prn: plans)
        }
        func check(file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertLessThanOrEqual(center.pending.count, NotificationBudget.cap, file: file, line: line)
            XCTAssertLessThanOrEqual(center.peak, NotificationBudget.cap, file: file, line: line)
            XCTAssertEqual(center.pending.values.filter(\.isPRNAvailability).count, 6, file: file, line: line)
            let doses = NotificationBudget.doseReminders(specs: specs, names: [:], meals: .standard, now: clock.now, calendar: cal)
            XCTAssertTrue(Set(doses.map(\.id)).isSubset(of: center.pending.keys), file: file, line: line)
            XCTAssertEqual(center.pending.values.filter { $0.kind == .refill }.count, 18, file: file, line: line)
        }

        await run()
        check()
        for minute in slotMinutes {
            await scheduler.snooze(title: Reminder.doseTitle, body: "", minute: minute, minutes: 30, followUps: nudges)
            check()
        }
        await run()
        check()
    }
}

final class WeeklyPatternTests: XCTestCase {
    var cal = Calendar(identifier: .gregorian)
    let meals = MealTimes.standard

    private func date(_ day: Int, _ h: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 10, day: day, hour: h))!
    }

    private func spec(_ p: WeeklyPattern, days: Set<Int> = Set(1...7), start: Date? = nil) -> MedicationSpec {
        MedicationSpec(id: UUID(), frequency: .weekly(p), relation: .none, weekdays: days, customMinutes: [],
                       startDate: start)
    }

    /// Weekdays (1 = Sunday) the spec is scheduled on over the two weeks from Sunday Oct 18, 2026.
    private func doseDays(_ s: MedicationSpec) -> [Int] {
        (0..<14).compactMap { offset in
            let day = cal.date(byAdding: .day, value: offset, to: date(18))!
            return s.isScheduled(on: day, calendar: cal) ? offset : nil
        }
    }

    func testThreeTimesWeeklyForEachStartDay() {
        XCTAssertEqual(cal.component(.weekday, from: date(18)), 1)      // Oct 18, 2026 is a Sunday
        let expected: [Int: [Int]] = [1: [0, 2, 4, 7, 9, 11], 2: [1, 3, 5, 8, 10, 12], 3: [2, 4, 6, 9, 11, 13]]
        for (start, days) in WeeklyPattern.threeTimesStarts {
            XCTAssertEqual(doseDays(spec(.threeTimes, days: days)), expected[start], "start \(start)")
            var draft = MedicationDraft()
            draft.name = "Drug"; draft.frequency = .weekly(.threeTimes); draft.weekdays = days
            XCTAssertTrue(draft.isReadyToSave)
        }
        XCTAssertEqual(WeeklyPattern.threeTimesStarts, [1: [1, 3, 5], 2: [2, 4, 6], 3: [3, 5, 7]])
        var odd = MedicationDraft()
        odd.name = "Drug"; odd.frequency = .weekly(.threeTimes); odd.weekdays = [1, 2, 3]
        XCTAssertFalse(odd.isReadyToSave)
    }

    func testOnceWeeklyOnChosenWeekday() {
        XCTAssertEqual(doseDays(spec(.once, days: [4])), [3, 10])           // Wednesdays
        var draft = MedicationDraft()
        draft.name = "Drug"; draft.frequency = .weekly(.once)
        XCTAssertFalse(draft.isReadyToSave)                                 // every day is not one weekday
        draft.weekdays = [4]
        XCTAssertTrue(draft.isReadyToSave)
    }

    func testEveryOtherDayParityFromStartDate() {
        XCTAssertEqual(doseDays(spec(.everyOtherDay, start: date(18))), [0, 2, 4, 6, 8, 10, 12])   // start today
        XCTAssertEqual(doseDays(spec(.everyOtherDay, start: date(19))), [1, 3, 5, 7, 9, 11, 13])  // start tomorrow
        XCTAssertEqual(doseDays(spec(.everyOtherDay, start: date(19, 15))), [1, 3, 5, 7, 9, 11, 13])  // time ignored
        XCTAssertEqual(doseDays(spec(.everyOtherDay)), [])                  // no start date: nothing scheduled
    }

    func testWeeklyPatternTimesFollowOnceDailyRules() {
        XCTAssertEqual(ScheduleEngine.times(for: spec(.threeTimes, days: [2, 4, 6]), meals: meals), [meals.breakfast])
        var evening = spec(.once, days: [4]); evening.timeOfDay = .evening
        XCTAssertEqual(ScheduleEngine.times(for: evening, meals: meals), [20 * 60])
        var before = spec(.everyOtherDay, start: date(18)); before.relation = .before
        XCTAssertEqual(ScheduleEngine.times(for: before, meals: meals), [7 * 60 + 30])
    }

    func testEveryOtherDayRemindersAreOneOffsOnDoseDaysOnly() {
        let s = spec(.everyOtherDay, start: date(18))
        let reminders = NotificationBudget.doseReminders(specs: [s], names: [s.id: "A"], meals: meals,
                                                         now: date(19, 0), calendar: cal)
        XCTAssertEqual(reminders.map(\.id), ["\(Reminder.slotPrefix)20261020-480"])     // 19th off, 20th on, 21st off
        let daily = spec(.threeTimes, days: [2, 4, 6])
        XCTAssertTrue(NotificationBudget.doseReminders(specs: [daily, s], names: [:], meals: meals, now: date(19, 0),
                                                       calendar: cal).allSatisfy {
            if case .at = $0.trigger { return true } else { return false }
        })
    }

    func testFrequencyRoundTripIncludesWeeklyPatterns() {
        for p in WeeklyPattern.allCases {
            XCTAssertEqual(Frequency(rawValue: Frequency.weekly(p).rawValue), .weekly(p))
        }
        XCTAssertNil(Frequency(rawValue: "pattern:biw"))
        XCTAssertNil(Frequency(rawValue: "pattern"))
        XCTAssertNil(Frequency(rawValue: "weekly:1"))
    }

    func testRefillDaysSupplyUsesExactWeeklyRates() {
        let every = Set(1...7)
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 12, frequency: .weekly(.threeTimes), weekdays: [2, 4, 6]), 28)
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 10, frequency: .weekly(.threeTimes), weekdays: [2, 4, 6]), 23)
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 4, frequency: .weekly(.once), weekdays: [4]), 28)
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 5, frequency: .weekly(.once), weekdays: [4]), 35)
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 15, frequency: .weekly(.everyOtherDay), weekdays: every), 30)
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 14, frequency: .weekly(.everyOtherDay), weekdays: every), 28)
        XCTAssertEqual(RefillPlanner.daysSupply(quantity: 13, frequency: .weekly(.everyOtherDay), weekdays: every), 26)
        XCTAssertEqual(RefillPlanner.dosesPerDay(.weekly(.everyOtherDay), weekdays: every)!, 0.5, accuracy: 1e-12)
        XCTAssertEqual(RefillPlanner.dosesPerDay(.weekly(.threeTimes), weekdays: [2, 4, 6])!, 3.0 / 7, accuracy: 1e-12)
    }
}
