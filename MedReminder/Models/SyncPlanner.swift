import Foundation

/// The patient's refill sync choice, stored in UserDefaults (the RefillSync screen binds these keys with
/// @AppStorage). Off by default; while off, refill alerts are planned per medication exactly as without sync.
struct RefillSyncSettings: Equatable {
    var enabled = false
    var dayOfMonth = 0          // 0 = the earliest upcoming runout (the suggestion); 1...28 = that day each month

    enum Key {
        static let enabled = "refillSync.enabled"
        static let dayOfMonth = "refillSync.dayOfMonth"
    }

    static let standard = RefillSyncSettings()
    static let dayChoices = Array(1...28)       // every month has these days

    static var current: RefillSyncSettings {
        let d = UserDefaults.standard
        return RefillSyncSettings(enabled: d.object(forKey: Key.enabled) as? Bool ?? standard.enabled,
                                  dayOfMonth: d.object(forKey: Key.dayOfMonth) as? Int ?? standard.dayOfMonth)
    }

    var target: SyncTarget { dayOfMonth >= 1 ? .dayOfMonth(dayOfMonth) : .earliestRunout }
    /// What the notification scheduler uses: nil while sync is off.
    var activeTarget: SyncTarget? { enabled ? target : nil }
}

/// How the sync date is chosen.
enum SyncTarget: Equatable {
    case earliestRunout         // the soonest runout among the medications that can sync
    case dayOfMonth(Int)        // the next time this day of the month comes round (today counts)
}

/// What to ask the pharmacy for, for one medication, to line it up with the sync date.
/// SAFETY LAW: alignment only ever comes from a pharmacy short fill or an early refill. There is no case
/// for stretching, skipping or spacing out doses, and none may be added.
enum SyncAction: Equatable {
    case shortFill(days: Int, doses: Int)   // runs out `days` days before the sync date: bridge them with a short fill
    case refillOnSyncDate                   // runs out on the sync date: refill as usual that day
    case refillEarly(days: Int)             // still has `days` days left on the sync date: refill early that day
}

/// Why a medication is left out of the sync plan.
enum SyncExclusion: Equatable {
    case asNeeded                                       // PRN: no predictable runout
    case needsDetails(quantity: Bool, fillDate: Bool)   // true = that piece is missing
    case noScheduledDays
    case ranOut(runout: Date)                           // needs a refill now, before it can sync
}

struct SyncRow: Equatable, Identifiable {
    var medicationID: UUID
    var name: String
    var runout: Date
    var daysSupply: Int         // of the current fill; sets the renewal ladder offset
    var gapDays: Int            // sync date - runout, in days; > 0 = runs out before the sync date
    var action: SyncAction
    var renewalNeeded: Bool     // no refills left: renew first, then sync
    var id: UUID { medicationID }

    var shortFillDays: Int {
        if case .shortFill(let days, _) = action { return days }
        return 0
    }
}

struct SyncExcludedMed: Equatable, Identifiable {
    var medicationID: UUID
    var name: String
    var reason: SyncExclusion
    var id: UUID { medicationID }
}

struct SyncPlan: Equatable {
    var syncDate: Date?         // nil when no medication can sync
    var rows: [SyncRow]
    var excluded: [SyncExcludedMed]
}

/// Pure RefillSync rules: one pickup date for every scheduled medication. No UI, SwiftData or notifications.
enum SyncPlanner {
    /// Proposes the sync date and works out, per medication, its gap to that date and what to ask the pharmacy for.
    static func plan(_ supplies: [RefillSupply], target: SyncTarget, now: Date,
                     calendar: Calendar = .current) -> SyncPlan {
        var syncable: [(supply: RefillSupply, runout: Date, daysSupply: Int)] = []
        var excluded: [SyncExcludedMed] = []
        for supply in supplies {
            let reason: SyncExclusion
            switch RefillPlanner.status(supply, now: now, calendar: calendar) {
            case .remaining(_, let runout):
                if let quantity = supply.quantity,
                   let days = RefillPlanner.daysSupply(quantity: quantity, frequency: supply.frequency,
                                                       weekdays: supply.weekdays) {
                    syncable.append((supply, runout, days))
                    continue
                }
                reason = .noScheduledDays
            case .asNeeded: reason = .asNeeded
            case .needsDetails(let quantity, let fillDate): reason = .needsDetails(quantity: quantity, fillDate: fillDate)
            case .noScheduledDays: reason = .noScheduledDays
            case .ranOut(let runout): reason = .ranOut(runout: runout)
            }
            excluded.append(SyncExcludedMed(medicationID: supply.medicationID, name: supply.name, reason: reason))
        }

        guard let syncDate = Self.syncDate(target: target, runouts: syncable.map { $0.runout }, now: now,
                                           calendar: calendar)
        else { return SyncPlan(syncDate: nil, rows: [], excluded: excluded) }

        let rows = syncable.map { item -> SyncRow in
            let gap = calendar.dateComponents([.day], from: item.runout, to: syncDate).day ?? 0
            return SyncRow(medicationID: item.supply.medicationID, name: item.supply.name, runout: item.runout,
                           daysSupply: item.daysSupply, gapDays: gap,
                           action: action(gapDays: gap, supply: item.supply),
                           renewalNeeded: item.supply.refillsRemaining == 0)
        }
        return SyncPlan(syncDate: syncDate, rows: rows, excluded: excluded)
    }

    /// Earliest runout, or the next occurrence of the chosen day. Nil when nothing can sync.
    static func syncDate(target: SyncTarget, runouts: [Date], now: Date, calendar: Calendar = .current) -> Date? {
        guard let earliest = runouts.min() else { return nil }
        switch target {
        case .earliestRunout: return earliest
        case .dayOfMonth(let day): return nextOccurrence(ofDay: day, onOrAfter: now, calendar: calendar)
        }
    }

    /// Start of the next day numbered `day` on or after `now`'s day. Days past the end of a month land on its
    /// last day (31 in February is the 28th or 29th).
    static func nextOccurrence(ofDay day: Int, onOrAfter now: Date, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: now)
        for monthOffset in 0...1 {
            guard let month = calendar.date(byAdding: .month, value: monthOffset, to: today),
                  let first = calendar.date(from: calendar.dateComponents([.year, .month], from: month)),
                  let length = calendar.range(of: .day, in: .month, for: first)?.count,
                  let candidate = calendar.date(byAdding: .day, value: min(max(day, 1), length) - 1, to: first)
            else { return nil }
            if candidate >= today { return candidate }
        }
        return nil
    }

    /// The runout day itself is the first day without medication, so a med running out `gap` days before the
    /// sync date needs exactly `gap` days of short fill, picked up by its runout. Doses round up.
    static func action(gapDays gap: Int, supply: RefillSupply) -> SyncAction {
        if gap > 0 {
            let doses = RefillPlanner.doses(forDays: gap, frequency: supply.frequency, weekdays: supply.weekdays) ?? gap
            return .shortFill(days: gap, doses: doses)
        }
        return gap == 0 ? .refillOnSyncDate : .refillEarly(days: -gap)
    }

    /// The date refill and renewal alerts count back from while sync is on: the sync date, unless the medication
    /// runs out before it. Then it stays the medication's own runout, because the short fill must be picked up by
    /// then; counting back from the later sync date would let the medication run out unannounced.
    static func alertAnchor(_ row: SyncRow, syncDate: Date) -> Date {
        min(row.runout, syncDate)
    }

    /// Refill (-7/-5) and renewal alerts for a synced medication, counted back from `alertAnchor`. Same stable
    /// ids as per-medication alerts, so turning sync on or off replaces them rather than adding more.
    static func reminders(_ row: SyncRow, syncDate: Date, now: Date, calendar: Calendar = .current) -> [Reminder] {
        let anchor = alertAnchor(row, syncDate: syncDate)
        let refills = RefillPlanner.alertDaysBefore.compactMap {
            RefillPlanner.futureAlert(daysBefore: $0, runout: anchor, now: now, calendar: calendar)
        }.map { alert in
            Reminder.refill(medicationID: row.medicationID, name: row.name, alert: alert,
                            body: refillBody(row, daysBefore: alert.daysBefore))
        }
        guard row.renewalNeeded,
              let alert = RefillPlanner.futureAlert(daysBefore: RefillPlanner.renewalDaysBefore(daysSupply: row.daysSupply),
                                                    runout: anchor, now: now, calendar: calendar)
        else { return refills }
        let until = row.gapDays < 0 ? "days until your refill sync date" : "days left"
        return refills + [Reminder.renewal(medicationID: row.medicationID, name: row.name, alert: alert,
                                           body: "\(row.name) has no refills left. Please contact your prescriber's office to renew it — about \(alert.daysBefore) \(until).")]
    }

    private static func refillBody(_ row: SyncRow, daysBefore: Int) -> String {
        switch row.action {
        case .shortFill(let days, _):
            "\(row.name) — about \(daysBefore) days left. Ask your pharmacy for a short fill of about \(count(days, "day")) to reach your refill sync date."
        case .refillOnSyncDate:
            "\(row.name) — about \(daysBefore) days left, on your refill sync date."
        case .refillEarly:
            "\(row.name) — your refill sync date is in about \(daysBefore) days. Refill it early that day."
        }
    }

    // MARK: Wording

    /// One medication's line on the RefillSync screen.
    static func actionText(_ row: SyncRow) -> String {
        switch row.action {
        case .shortFill(let days, let doses):
            "Runs out \(count(days, "day")) before your sync date. Ask your pharmacy for a short fill of about \(count(days, "day")) (\(count(doses, "dose"))) to reach your sync date."
        case .refillOnSyncDate:
            "Runs out on your sync date. Refill it as usual that day."
        case .refillEarly(let days):
            "Refill it on your sync date, \(count(days, "day")) early."
        }
    }

    static let renewalText = "Renewal needed first — no refills left. Contact your prescriber's office to renew it; then it joins your sync date."

    static func exclusionText(_ reason: SyncExclusion) -> String {
        switch reason {
        case .asNeeded:
            "As-needed medications aren't synced, because how much you use varies."
        case .needsDetails(true, true):
            "Add the quantity dispensed and the fill date to include it."
        case .needsDetails(true, false):
            "Add the quantity dispensed to include it."
        case .needsDetails(false, _):
            "Add the fill date to include it."
        case .noScheduledDays:
            "Choose at least one day to include it."
        case .ranOut(let runout):
            "Ran out around \(day(runout)). Refill it now and update the fill date; then it joins your sync date."
        }
    }

    /// Plain-language request the patient can show or send to their pharmacist.
    static func pharmacistSummary(_ plan: SyncPlan) -> String {
        guard let syncDate = plan.syncDate else {
            return "No medications can be synced yet. Add the quantity dispensed and fill date for your scheduled medications."
        }
        var lines = ["Refill sync request",
                     "I would like all my refills ready on one pickup date: \(syncDate.formatted(date: .complete, time: .omitted)).",
                     ""]
        for row in plan.rows {
            var line = "• \(row.name) — runs out around \(day(row.runout)). "
            switch row.action {
            case .shortFill(let days, let doses):
                line += "Please give a short fill of about \(count(days, "day")) (\(count(doses, "dose"))) so it lines up, then refill on the sync date."
            case .refillOnSyncDate:
                line += "Refill on the sync date."
            case .refillEarly(let days):
                line += "Refill on the sync date (\(count(days, "day")) early)."
            }
            if row.renewalNeeded { line += " No refills left: it needs a renewal from my prescriber first." }
            lines.append(line)
        }
        if !plan.excluded.isEmpty {
            lines.append("")
            lines.append("Not included: " + plan.excluded.map(\.name).joined(separator: ", ") + ".")
        }
        lines.append("")
        lines.append("I will keep taking every dose as prescribed.")
        return lines.joined(separator: "\n")
    }

    /// "1 day", "15 days".
    private static func count(_ n: Int, _ word: String) -> String {
        "\(n) \(word)\(n == 1 ? "" : "s")"
    }

    private static func day(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }
}
