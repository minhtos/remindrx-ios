import XCTest
@testable import MedReminder

/// Prompt I: the special-timing table in three tiers. Tier 1 = breakfast − 60 (bisphosphonates, iron salts, plus
/// Prompt H's levothyroxine and PPIs), Tier 2 = 1 hour before each meal (bedtime not shifted), Tier 3 = a note only.
final class SpecialTimingTests: XCTestCase {
    let meals = MealTimes.standard   // wake 7:00, bkfst 8:00, lunch 12:30, dinner 18:00, bed 22:00
    let parser = RuleBasedInterpreter()
    var cal = Calendar(identifier: .gregorian)

    private func spec(_ f: Frequency, _ r: MealRelation = .none, days: Set<Int> = Set(1...7),
                      name: String) -> MedicationSpec {
        MedicationSpec(id: UUID(), frequency: f, relation: r, weekdays: days, customMinutes: [],
                       specialTiming: SpecialTiming.match(name: name))
    }

    private func plain(_ s: MedicationSpec) -> MedicationSpec {
        var p = s
        p.specialTiming = nil
        return p
    }

    private func suggest(_ s: MedicationSpec, _ m: MealTimes? = nil) -> DoseSuggestion {
        ScheduleEngine.suggestion(for: s, meals: m ?? meals)
    }

    private func label(_ sig: String, name: String) -> ParsedLabel { parser.parse("\(name) 10 MG\n\(sig)") }

    static let bisphosphonates = ["alendronate": ["Alendronate", "Fosamax"],
                                  "risedronate": ["Risedronate", "Actonel"],
                                  "ibandronate": ["Ibandronate", "Boniva"]]
    static let ironSalts = ["ferrous sulfate", "ferrous gluconate", "ferrous fumarate"]
    static let beforeMeals = ["sucralfate": ["Sucralfate", "Carafate"], "ampicillin": ["Ampicillin"],
                              "tetracycline": ["Tetracycline"]]
    static let notes = ["sildenafil": ["Sildenafil", "Viagra"], "ciprofloxacin": ["Ciprofloxacin", "Cipro"],
                        "levofloxacin": ["Levofloxacin"]]

    // MARK: The table

    func testTableByTier() {
        let promptH: Set<String> = ["levothyroxine", "synthroid", "levoxyl", "tirosint", "unithroid", "euthyrox",
                                    "omeprazole", "prilosec", "esomeprazole", "nexium", "pantoprazole", "protonix",
                                    "lansoprazole", "prevacid", "dexlansoprazole", "dexilant", "rabeprazole", "aciphex"]
        let tier1 = promptH.union(["alendronate", "fosamax", "risedronate", "actonel", "ibandronate", "boniva"])
            .union(Self.ironSalts)
        XCTAssertEqual(Set(SpecialTiming.names(.beforeBreakfast)), tier1)
        XCTAssertEqual(Set(SpecialTiming.names(.beforeMeals)), ["sucralfate", "carafate", "ampicillin", "tetracycline"])
        XCTAssertEqual(Set(SpecialTiming.names(.noteOnly)), ["sildenafil", "viagra", "ciprofloxacin", "cipro", "levofloxacin"])
        XCTAssertEqual(SpecialTiming.allNames.count, Set(SpecialTiming.allNames).count)     // no name in two tiers
    }

    // MARK: Tier 1: breakfast − 60

    func testBisphosphonatesGenericAndBrandOneHourBeforeBreakfastWithClassInstructions() {
        for (generic, names) in Self.bisphosphonates {
            for name in names {
                for variant in [name, name.uppercased(), "\(name) Sodium 70 mg"] {
                    let match = SpecialTiming.match(name: variant)
                    XCTAssertEqual(match?.generic, generic, variant)
                    XCTAssertEqual(match?.rule, .beforeBreakfast, variant)
                    XCTAssertNil(match?.note, variant)
                    let s = suggest(spec(.timesDaily(1), name: variant))
                    XCTAssertEqual(s.minutes, [7 * 60], variant)
                    XCTAssertEqual(s.notes, [.specialTiming(generic: generic, reason: SpecialTiming.bisphosphonateReason)])
                    let text = s.notes.first?.text ?? ""
                    for phrase in ["1 hour before breakfast", "full glass of plain water", "upright for 30 to 60 minutes",
                                   "nothing else by mouth before breakfast"] {
                        XCTAssertTrue(text.contains(phrase), "\(variant): \(phrase)")
                    }
                }
            }
        }
    }

    func testIronSaltsOneHourBeforeBreakfastAsASuggestion() {
        for generic in Self.ironSalts {
            for variant in [generic, generic.uppercased(), "\(generic.capitalized) 325 mg"] {
                XCTAssertEqual(SpecialTiming.match(name: variant)?.generic, generic, variant)
                let s = suggest(spec(.timesDaily(1), name: variant))
                XCTAssertEqual(s.minutes, [7 * 60], variant)
                XCTAssertEqual(s.notes, [.specialTiming(generic: generic, reason: SpecialTiming.ironReason)])
                XCTAssertTrue(s.notes[0].text.contains("absorbed best on an empty stomach"), variant)
                XCTAssertTrue(s.notes[0].text.contains("suggestion"), variant)
            }
        }
        let scanned = MedicationDraft(parsed: label("Take 1 tablet by mouth daily", name: "FERROUS SULFATE"))
        XCTAssertEqual(scanned.spec().map { ScheduleEngine.times(for: $0, meals: meals) }, [7 * 60])
        // Iron 3 times a day is not a morning dose: the table does not touch it.
        let tid = spec(.timesDaily(3), name: "Ferrous Sulfate")
        XCTAssertEqual(suggest(tid), suggest(plain(tid)))
    }

    func testWeeklyAlendronateKeepsTheAnchorDaysAndMovesOnlyTheTime() {
        var draft = MedicationDraft(parsed: label("Take 1 tablet by mouth once weekly", name: "ALENDRONATE"))
        XCTAssertEqual(draft.frequency, .weekly(.once))
        draft.confirmedAgainstLabel = true
        XCTAssertFalse(draft.isReadyToSave)                     // the weekday anchor is still the patient's choice
        draft.weekdays = [1]
        XCTAssertTrue(draft.isReadyToSave)

        for day in [1, 4] {
            draft.weekdays = [day]
            guard let s = draft.spec() else { return XCTFail("no spec") }
            XCTAssertEqual(s.weekdays, [day])
            XCTAssertTrue(ScheduleEngine.isAnchored(s))         // first-dose picker shown, starting at 7:00
            XCTAssertEqual(ScheduleEngine.defaultFirstDose(s, meals: meals), 7 * 60)
            for weekday in 1...7 {
                XCTAssertEqual(ScheduleEngine.slots(for: [s], on: weekday, meals: meals).map(\.minute),
                               weekday == day ? [7 * 60] : [], "anchor \(day), weekday \(weekday)")
            }
        }

        // A label that says "30 minutes before breakfast" reads as before meals: still 1 hour before.
        var before = MedicationDraft(parsed: label("Take 1 tablet once weekly 30 minutes before breakfast with a full glass of water",
                                                   name: "FOSAMAX"))
        before.weekdays = [2]
        XCTAssertEqual(before.relation, .before)
        XCTAssertEqual(before.spec().map { ScheduleEngine.times(for: $0, meals: meals) }, [7 * 60])
        XCTAssertEqual(before.spec()?.weekdays, [2])
    }

    // MARK: Tier 2: 1 hour before each meal

    func testBeforeMealsTierIsOneHourBeforeEachMealAndBedtimeStays() {
        for (generic, names) in Self.beforeMeals {
            for name in names {
                for variant in [name, name.uppercased(), "\(name) 500 mg"] {
                    XCTAssertEqual(SpecialTiming.match(name: variant)?.generic, generic, variant)
                    XCTAssertEqual(SpecialTiming.match(name: variant)?.rule, .beforeMeals, variant)
                    let qid = suggest(spec(.timesDaily(4), .before, name: variant))
                    XCTAssertEqual(qid.minutes, [7 * 60, 11 * 60 + 30, 17 * 60, 22 * 60], variant)   // bedtime 22:00
                    XCTAssertEqual(qid.notes, [.specialTiming(generic: generic, reason: SpecialTiming.beforeMealsReason)])
                    XCTAssertTrue(qid.notes[0].text.contains("1 hour before each meal"), variant)
                    XCTAssertEqual(suggest(spec(.timesDaily(3), .before, name: variant)).minutes,
                                   [7 * 60, 11 * 60 + 30, 17 * 60], variant)
                    XCTAssertEqual(suggest(spec(.timesDaily(2), .before, name: variant)).minutes, [7 * 60, 17 * 60], variant)
                    XCTAssertEqual(suggest(spec(.timesDaily(1), .before, name: variant)).minutes, [7 * 60], variant)
                }
            }
        }
        // Anything else before meals keeps the standard 30 minutes.
        XCTAssertEqual(suggest(spec(.timesDaily(4), .before, name: "Metformin")).minutes,
                       [7 * 60 + 30, 12 * 60, 17 * 60 + 30, 22 * 60])
    }

    func testBeforeMealsFollowsTheMealSettingsAndTheSleepWindow() {
        var late = meals
        late.breakfast = 9 * 60; late.lunch = 13 * 60; late.dinner = 19 * 60; late.bedtime = 23 * 60
        XCTAssertEqual(suggest(spec(.timesDaily(4), .before, name: "Sucralfate"), late).minutes,
                       [8 * 60, 12 * 60, 18 * 60, 23 * 60])
        // Not an override: 1 hour before a 7:15 breakfast is before the 7:00 wake-up, so it moves to wake-up.
        var early = meals
        early.breakfast = 7 * 60 + 15
        let s = suggest(spec(.timesDaily(4), .before, name: "Sucralfate"), early)
        XCTAssertEqual(s.minutes, [7 * 60, 11 * 60 + 30, 17 * 60, 22 * 60])
        XCTAssertEqual(s.notes, [.specialTiming(generic: "sucralfate", reason: SpecialTiming.beforeMealsReason),
                                 .movedOutOfSleep(from: 6 * 60 + 15, to: 7 * 60)])
    }

    func testBeforeMealsLeavesIntervalBedtimeAndOtherMealRelationsAlone() {
        for s in [spec(.everyHours(6), .before, name: "Tetracycline"), spec(.bedtime, .before, name: "Sucralfate"),
                  spec(.timesDaily(4), .with, name: "Ampicillin"), spec(.timesDaily(4), .after, name: "Carafate"),
                  spec(.timesDaily(2), name: "Sucralfate"), spec(.timesDaily(6), .before, name: "Sucralfate")] {
            XCTAssertEqual(suggest(s), suggest(plain(s)), "\(s.frequency) \(s.relation)")
            XCTAssertFalse(ScheduleEngine.specialTimingApplies(s))
        }
    }

    func testBeforeMealsSteersAnUnsetMealRelationAtConfirmation() {
        var sucralfate = MedicationDraft(parsed: label("Take 1 tablet by mouth 4 times daily", name: "SUCRALFATE"))
        XCTAssertEqual(sucralfate.relation, .before)            // steered; shown in the Meals picker
        XCTAssertEqual(sucralfate.spec().map { ScheduleEngine.times(for: $0, meals: meals) },
                       [7 * 60, 11 * 60 + 30, 17 * 60, 22 * 60])
        XCTAssertFalse(sucralfate.isReadyToSave)                // still needs the patient's confirmation
        sucralfate.confirmedAgainstLabel = true
        XCTAssertTrue(sucralfate.isReadyToSave)

        let carafate = MedicationDraft(parsed: label("Take 1 tablet 4 times daily 1 hour before meals and at bedtime",
                                                     name: "CARAFATE"))
        XCTAssertEqual(carafate.relation, .before)
        XCTAssertEqual(carafate.spec().map { ScheduleEngine.times(for: $0, meals: meals) },
                       [7 * 60, 11 * 60 + 30, 17 * 60, 22 * 60])

        let withFood = MedicationDraft(parsed: label("Take 1 capsule 4 times daily with food", name: "AMPICILLIN"))
        XCTAssertEqual(withFood.relation, .with)                // the label's meal relation is kept

        var manual = MedicationDraft()
        manual.name = "Tetracycline"
        manual.steerMealRelation()
        XCTAssertEqual(manual.relation, .before)
        manual.relation = .after
        manual.steerMealRelation()
        XCTAssertEqual(manual.relation, .after)
        for name in ["Doxycycline", "Minocycline", "Sildenafil", "Alendronate", "Metformin"] {
            var other = MedicationDraft()
            other.name = name
            other.steerMealRelation()
            XCTAssertEqual(other.relation, MealRelation.none, name)
        }

        let unreadable = MedicationDraft(parsed: label("Take as directed", name: "SUCRALFATE"))
        XCTAssertNil(unreadable.frequency)                      // steering never invents a frequency
        XCTAssertTrue(unreadable.frequencyUnreadable)
        XCTAssertNil(unreadable.spec())
    }

    // MARK: Tier 3: note only

    func testNoteOnlyDrugsShowTheirNoteAndChangeNoTime() {
        let expected = ["sildenafil": SpecialTiming.sildenafilNote, "ciprofloxacin": SpecialTiming.fluoroquinoloneNote,
                        "levofloxacin": SpecialTiming.fluoroquinoloneNote]
        XCTAssertEqual(SpecialTiming.sildenafilNote, "Works faster on an empty stomach; high-fat meals can slow it down.")
        XCTAssertEqual(SpecialTiming.fluoroquinoloneNote,
                       "Best taken apart from calcium, iron, and antacids, which can block absorption.")
        let frequencies: [Frequency] = [.timesDaily(1), .timesDaily(2), .timesDaily(3), .timesDaily(4), .everyHours(8),
                                        .everyHours(12), .bedtime, .weekly(.once), .asNeeded]
        for (generic, names) in Self.notes {
            for name in names {
                for variant in [name, name.uppercased(), "\(name) 500 mg"] {
                    let match = SpecialTiming.match(name: variant)
                    XCTAssertEqual(match?.generic, generic, variant)
                    XCTAssertEqual(match?.rule, .noteOnly, variant)
                    XCTAssertEqual(match?.note, expected[generic], variant)
                    for f in frequencies {
                        for r in MealRelation.allCases {
                            let s = spec(f, r, name: variant)
                            XCTAssertEqual(suggest(s), suggest(plain(s)), "\(variant) \(f) \(r)")
                            XCTAssertEqual(ScheduleEngine.isAnchored(s), ScheduleEngine.isAnchored(plain(s)))
                            XCTAssertEqual(ScheduleEngine.defaultFirstDose(s, meals: meals),
                                           ScheduleEngine.defaultFirstDose(plain(s), meals: meals))
                        }
                    }
                }
            }
        }
        // Timing tiers have no separate note: their reason shows with the suggested times.
        XCTAssertNil(SpecialTiming.match(name: "Sucralfate")?.note)
        XCTAssertNil(SpecialTiming.match(name: "Levothyroxine")?.note)
    }

    func testNoteReachesTheConfirmationAndDetailScreens() {
        // Both screens are MedicationFormView, which shows SpecialTiming.match(name: draft.name)?.note.
        let viagra = MedicationDraft(parsed: label("Take 1 tablet by mouth as needed", name: "VIAGRA"))
        XCTAssertEqual(viagra.frequency, .asNeeded)             // PRN: no slot to move
        XCTAssertEqual(SpecialTiming.match(name: viagra.name)?.note, SpecialTiming.sildenafilNote)
        XCTAssertEqual(viagra.spec().map { ScheduleEngine.times(for: $0, meals: meals) }, [])

        var cipro = MedicationDraft(parsed: label("Take 1 tablet by mouth twice daily", name: "CIPROFLOXACIN"))
        XCTAssertEqual(cipro.relation, MealRelation.none)       // not steered
        XCTAssertEqual(cipro.spec().map { ScheduleEngine.times(for: $0, meals: meals) }, [8 * 60, 20 * 60])
        XCTAssertEqual(cipro.spec().map { ScheduleEngine.suggestion(for: $0, meals: meals).notes }, [])
        XCTAssertEqual(SpecialTiming.match(name: cipro.name)?.note, SpecialTiming.fluoroquinoloneNote)
        cipro.confirmedAgainstLabel = true
        XCTAssertTrue(cipro.isReadyToSave)
        var edited = MedicationDraft()                          // the detail screen's draft carries the saved name
        edited.name = cipro.name
        XCTAssertEqual(SpecialTiming.match(name: edited.name)?.note, SpecialTiming.fluoroquinoloneNote)
    }

    // MARK: No new notifications

    func testTableAddsNoNotifications() {
        let now = cal.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 0, minute: 30))!
        for name in SpecialTiming.allNames {
            for s in [spec(.timesDaily(1), name: name), spec(.timesDaily(4), .before, name: name),
                      spec(.weekly(.once), days: [1], name: name), spec(.asNeeded, name: name)] {
                let with = NotificationBudget.doseReminders(specs: [s], names: [:], meals: meals, now: now, calendar: cal)
                let without = NotificationBudget.doseReminders(specs: [plain(s)], names: [:], meals: meals, now: now,
                                                               calendar: cal)
                XCTAssertEqual(with.count, without.count, "\(name) \(s.frequency)")
            }
        }
    }

    // MARK: Matching discipline

    func testDoxycyclineAndMinocyclineAreDeliberatelyNotTetracycline() {
        for name in ["Doxycycline", "DOXYCYCLINE HYCLATE", "Doxycycline Monohydrate 100 mg", "Vibramycin", "Doryx",
                     "Minocycline", "MINOCYCLINE HCL", "Minocin", "Solodyn"] {
            XCTAssertNil(SpecialTiming.match(name: name), name)
            let s = spec(.timesDaily(2), .before, name: name)
            XCTAssertEqual(suggest(s).minutes, [7 * 60 + 30, 17 * 60 + 30], name)   // standard 30 minutes, not 1 hour
            XCTAssertEqual(suggest(s).notes, [], name)
        }
        let scanned = MedicationDraft(parsed: label("Take 1 capsule by mouth twice daily", name: "DOXYCYCLINE"))
        XCTAssertEqual(scanned.relation, MealRelation.none)
        XCTAssertEqual(scanned.spec().map { ScheduleEngine.times(for: $0, meals: meals) }, [8 * 60, 20 * 60])
    }

    func testNamesMerelyContainingATableDrugDoNotMatch() {
        for name in ["Chlortetracycline", "Oxytetracycline", "Bacampicillin", "Pivampicillin", "Ofloxacin",
                     "Moxifloxacin", "Alendronic Acid", "Sucralfates", "Sildenafilo", "Ferrous", "Sulfate",
                     "Ferrous Bisglycinate", "Ciproxin", "Viagrax", "Liothyronine"] {
            XCTAssertNil(SpecialTiming.match(name: name), name)
        }
        // Prompt H precedent: esomeprazole is its own entry, never omeprazole.
        XCTAssertEqual(SpecialTiming.match(name: "Esomeprazole")?.generic, "esomeprazole")
        XCTAssertEqual(SpecialTiming.match(name: "Levofloxacin")?.generic, "levofloxacin")
    }

    func testCombinationProductsDoNotMatch() {
        for name in ["Alendronate Sodium/Cholecalciferol", "Fosamax Plus D", "Actonel with Calcium",
                     "Ampicillin-Sulbactam", "Ampicillin and Sulbactam", "Ferrous Fumarate + Docusate",
                     "Ferrous Sulfate & Vitamin C", "Bismuth Subcitrate Potassium, Metronidazole, Tetracycline",
                     "Ciprofloxacin/Dexamethasone", "Omeprazole and Sodium Bicarbonate", "Sildenafil-Dapoxetine"] {
            XCTAssertNil(SpecialTiming.match(name: name), name)
        }
        // A hyphenated dosage form is not a second drug; salts are part of the name.
        XCTAssertEqual(SpecialTiming.match(name: "Omeprazole Delayed-Release")?.generic, "omeprazole")
        XCTAssertEqual(SpecialTiming.match(name: "Ferrous Sulfate Extended-Release")?.generic, "ferrous sulfate")
        XCTAssertEqual(SpecialTiming.match(name: "Levothyroxine Sodium")?.generic, "levothyroxine")
    }

    func testDelayedReleaseRisedronateIsExcluded() {
        // Delayed-release risedronate is taken right after breakfast, so it is not given the empty-stomach time.
        for name in ["Risedronate Sodium DR", "RISEDRONATE SODIUM DELAYED-RELEASE"] {
            XCTAssertNil(SpecialTiming.match(name: name), name)
        }
        XCTAssertEqual(SpecialTiming.match(name: "Risedronate Sodium 35 mg")?.generic, "risedronate")
        XCTAssertEqual(SpecialTiming.match(name: "Omeprazole DR")?.generic, "omeprazole")   // exclusion is per entry
    }
}
