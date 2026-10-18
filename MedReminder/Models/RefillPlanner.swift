import Foundation

/// What the refill calculation needs from one medication. A plain value (no SwiftData), so the
/// rules can be tested directly.
struct RefillSupply: Equatable {
    var medicationID: UUID
    var name: String                // shown in the alert
    var frequency: Frequency
    var weekdays: Set<Int>          // 1 = Sunday ... 7 = Saturday (Calendar convention)
    var quantity: Int?              // quantity dispensed
    var fillDate: Date?
    var refillsRemaining: Int? = nil    // nil = unknown; 0 = renewal needed (see the renewal ladder)
}

/// Where a medication's supply stands today.
enum RefillStatus: Equatable {
    case asNeeded                                   // PRN: usage is unpredictable, so no estimate and no alerts
    case needsDetails(quantity: Bool, fillDate: Bool)   // true = that piece is missing; no alerts until both are set
    case noScheduledDays                            // nothing scheduled, so nothing is used up
    case remaining(days: Int, runout: Date)         // runout is today or later; days = whole days until runout
    case ranOut(runout: Date)                       // runout was before today; no alerts
}

/// One refill alert: `daysBefore` runout, firing at `fireDate`.
struct RefillAlert: Equatable {
    var daysBefore: Int
    var fireDate: Date
}

/// Pure refill run-out rules. No UI, SwiftData or notification dependencies.
///
/// ROUNDING RULE (pharmacy convention, conservative): days of supply always round DOWN.
/// A partial day does not count toward supply, so the patient is never told their supply
/// lasts longer than it could. 30 tablets at 4 a day is 7 days (not 7.5, not 8).
enum RefillPlanner {
    /// Alerts go out this many days before runout.
    static let alertDaysBefore = [7, 5]
    /// Refill alerts fire at 10:00, a calm daytime hour away from typical dose times.
    static let alertMinute = 10 * 60

    /// Renewal ladder: with no refills left, one extra "start renewal" alert comes before the -7/-5 ones,
    /// earlier for longer scripts. Days of supply up to this count as a ~30-day script, above it ~90-day.
    static let thirtyDayScriptMaxDays = 45
    static let renewalDaysBeforeThirtyDay = 10
    static let renewalDaysBeforeNinetyDay = 14

    /// Average doses per day over the week, as whole-number numerator and denominator.
    /// timesDaily(n) = n x active/7, everyHours(h) = 24/h x active/7, bedtime = 1 x active/7.
    /// Weekly patterns use their exact doses per week, whatever days they fall on: 3 times a week = 3/7,
    /// once a week = 1/7, every other day = 3.5/7 (kept whole as doses per 14 days: 6, 2, 7).
    /// Nil for as-needed (PRN) medications and when no day is scheduled.
    private static func dailyRate(_ frequency: Frequency, weekdays: Set<Int>) -> (doses: Double, days: Double)? {
        let active = Double(weekdays.filter { (1...7).contains($0) }.count)
        guard active > 0 else { return nil }
        switch frequency {
        case .asNeeded: return nil
        case .timesDaily(let n): return n > 0 ? (Double(n) * active, 7) : nil
        case .everyHours(let h): return h > 0 ? (24 * active, Double(h) * 7) : nil
        case .bedtime: return (active, 7)
        case .weekly(let pattern): return (Double(pattern.dosesPerFortnight), 14)
        }
    }

    static func dosesPerDay(_ frequency: Frequency, weekdays: Set<Int>) -> Double? {
        dailyRate(frequency, weekdays: weekdays).map { $0.doses / $0.days }
    }

    /// floor(quantity / dosesPerDay), per the rounding rule above. Computed in Double with a single
    /// division of whole numbers, so 12 tablets once a day on 3 days a week is exactly 28 days, never
    /// 27.999... floored to 27. Nil when there is no daily rate (PRN, no days scheduled).
    static func daysSupply(quantity: Int, frequency: Frequency, weekdays: Set<Int>) -> Int? {
        guard let rate = dailyRate(frequency, weekdays: weekdays) else { return nil }
        return Int((Double(max(quantity, 0)) * rate.days / rate.doses).rounded(.down))
    }

    /// Doses needed to cover `days` days, rounded UP (the opposite of `daysSupply`, and for the same reason:
    /// a pharmacy short fill must never leave the patient a dose short). Nil when there is no daily rate.
    static func doses(forDays days: Int, frequency: Frequency, weekdays: Set<Int>) -> Int? {
        guard let rate = dailyRate(frequency, weekdays: weekdays) else { return nil }
        return Int((Double(max(days, 0)) * rate.doses / rate.days).rounded(.up))
    }

    /// fillDate + daysSupply days, at day granularity (start of the runout day).
    static func runoutDate(fillDate: Date, daysSupply: Int, calendar: Calendar = .current) -> Date? {
        calendar.date(byAdding: .day, value: daysSupply, to: calendar.startOfDay(for: fillDate))
    }

    static func status(_ supply: RefillSupply, now: Date, calendar: Calendar = .current) -> RefillStatus {
        if supply.frequency == .asNeeded { return .asNeeded }
        let positive = supply.quantity.flatMap { $0 > 0 ? $0 : nil }
        guard let quantity = positive, let fillDate = supply.fillDate else {
            return .needsDetails(quantity: positive == nil, fillDate: supply.fillDate == nil)
        }
        guard let days = daysSupply(quantity: quantity, frequency: supply.frequency, weekdays: supply.weekdays),
              let runout = runoutDate(fillDate: fillDate, daysSupply: days, calendar: calendar),
              let left = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: runout).day
        else { return .noScheduledDays }
        return left < 0 ? .ranOut(runout: runout) : .remaining(days: left, runout: runout)
    }

    /// The runout - 7 and runout - 5 day alerts that are still ahead of `now`. Past-dated alerts are
    /// dropped (never sent late), and a medication that has already run out, is PRN, or is missing its
    /// quantity or fill date gets none.
    static func alerts(_ supply: RefillSupply, now: Date, calendar: Calendar = .current) -> [RefillAlert] {
        guard case .remaining(_, let runout) = status(supply, now: now, calendar: calendar) else { return [] }
        return alertDaysBefore.compactMap { futureAlert(daysBefore: $0, runout: runout, now: now, calendar: calendar) }
    }

    // MARK: Renewal ladder

    /// Days before runout for the "start renewal" alert: 10 for a ~30-day script, 14 for a ~90-day one.
    static func renewalDaysBefore(daysSupply: Int) -> Int {
        daysSupply <= thirtyDayScriptMaxDays ? renewalDaysBeforeThirtyDay : renewalDaysBeforeNinetyDay
    }

    /// The "start renewal" alert, only when no refills are left (refillsRemaining == 0; unknown counts as
    /// "not needed") and under the same rules as refill alerts: none for PRN, missing data or already run
    /// out, and never past-dated. It is in addition to the -7/-5 alerts, which stay as order reminders.
    static func renewalAlert(_ supply: RefillSupply, now: Date, calendar: Calendar = .current) -> RefillAlert? {
        guard supply.refillsRemaining == 0,
              case .remaining(_, let runout) = status(supply, now: now, calendar: calendar),
              let quantity = supply.quantity,
              let days = daysSupply(quantity: quantity, frequency: supply.frequency, weekdays: supply.weekdays)
        else { return nil }
        return futureAlert(daysBefore: renewalDaysBefore(daysSupply: days), runout: runout, now: now, calendar: calendar)
    }

    /// Refills left after one is used: one fewer, never below 0; unknown stays unknown.
    static func refillsAfterRefill(_ refills: Int?) -> Int? {
        refills.map { max($0 - 1, 0) }
    }

    /// Whether the medication should prompt "New bottle? Scan it": after a refill that used up a prescription
    /// with no refills left (`reviewPending`), or once it is at runout (runs out today, or ran out) with none left.
    static func offersNewBottleScan(_ supply: RefillSupply, reviewPending: Bool, now: Date,
                                    calendar: Calendar = .current) -> Bool {
        if reviewPending { return true }
        guard supply.refillsRemaining == 0 else { return false }
        switch status(supply, now: now, calendar: calendar) {
        case .remaining(0, _), .ranOut: return true
        default: return false
        }
    }

    /// `daysBefore` runout at `alertMinute`, or nil if that time is not after `now` (alerts are never sent late).
    /// RefillSync passes its alert anchor as `runout` (see `SyncPlanner.alertAnchor`).
    static func futureAlert(daysBefore: Int, runout: Date, now: Date, calendar: Calendar) -> RefillAlert? {
        guard let day = calendar.date(byAdding: .day, value: -daysBefore, to: runout),
              let fire = calendar.date(byAdding: .minute, value: alertMinute, to: day),
              fire > now else { return nil }
        return RefillAlert(daysBefore: daysBefore, fireDate: fire)
    }
}
