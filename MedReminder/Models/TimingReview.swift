import Foundation

/// What a saved medication records about special timing (stored as plain fields on `Medication`).
struct TimingRecord: Equatable {
    /// The rule (`SpecialTiming.ruleID`, or `noRuleID`) the reminder times follow; nil = not recorded yet.
    var appliedRuleID: String?
    /// The last rule the patient chose not to follow ("Keep my current times"); it never asks again.
    var declinedRuleID: String?
    var pending = false
    var proposedRuleID: String?
    var proposedMinutes: [Int]?

    mutating func clearProposal() {
        pending = false
        proposedRuleID = nil
        proposedMinutes = nil
    }
}

/// "Review timing change" as the screens show it.
struct TimingProposal: Equatable {
    var name: String
    var current: [Int]
    var proposed: [Int]
    var reason: String
}

/// Special-timing re-review. A saved medication's reminder times follow the rule recorded for it, never the
/// table directly, so an app update that adds or changes a rule cannot silently move them. When the table's
/// current rule would give different times, the change waits for the patient as a proposal (no notification);
/// meanwhile reminders keep the confirmed times. Patient-set custom times are never touched, a new medication
/// takes the table's rule in its own review, and Settings changes (breakfast time, ...) move the times without
/// asking, because the rule stays the same.
enum TimingReview {
    static func id(_ timing: SpecialTiming?) -> String { timing?.ruleID ?? SpecialTiming.noRuleID }

    /// The rule the reminder times follow: the recorded one, or the live table match while none is recorded.
    static func effective(_ record: TimingRecord, live: SpecialTiming?) -> SpecialTiming? {
        guard let applied = record.appliedRuleID else { return live }
        return SpecialTiming(ruleID: applied)
    }

    /// Compares the recorded rule with the table's current one (`live`) for a saved medication.
    /// - Not recorded yet (saved before rules were tracked): its reminders already follow the live table, so
    ///   that becomes the record. Nothing moves and nothing is asked.
    /// - Custom times, the same rule, or the rule the patient declined: nothing to ask.
    /// - A different rule that gives the same times (a note-only rule, or one this schedule does not use):
    ///   recorded, nothing to ask.
    /// - A different rule that would move the times: pending, with the proposed rule and times stored.
    static func reconcile(_ record: TimingRecord, spec: MedicationSpec, live: SpecialTiming?,
                          meals: MealTimes) -> TimingRecord {
        var r = record
        let liveID = id(live)
        guard let applied = r.appliedRuleID else {
            r.appliedRuleID = liveID
            r.clearProposal()
            return r
        }
        if !spec.customMinutes.isEmpty || liveID == applied || liveID == r.declinedRuleID {
            r.clearProposal()
            return r
        }
        var current = spec, proposed = spec
        current.specialTiming = SpecialTiming(ruleID: applied)
        proposed.specialTiming = live
        let next = ScheduleEngine.times(for: proposed, meals: meals)
        if ScheduleEngine.times(for: current, meals: meals) == next {
            r.appliedRuleID = liveID
            r.clearProposal()
            return r
        }
        r.pending = true
        r.proposedRuleID = liveID
        r.proposedMinutes = next
        return r
    }

    /// "Use the new times": the proposed rule becomes the one the times follow.
    static func confirm(_ record: TimingRecord) -> TimingRecord {
        guard record.pending, let proposed = record.proposedRuleID else { return record }
        var r = record
        r.appliedRuleID = proposed
        r.declinedRuleID = nil
        r.clearProposal()
        return r
    }

    /// "Keep my current times": the times stay, and this rule is recorded so it never asks again.
    /// A later, different rule (another id or version) can.
    static func keepCurrent(_ record: TimingRecord) -> TimingRecord {
        guard record.pending, let proposed = record.proposedRuleID else { return record }
        var r = record
        r.declinedRuleID = proposed
        r.clearProposal()
        return r
    }

    /// The prompt for a pending review; `spec` is the medication's spec (current, confirmed times).
    static func proposal(_ record: TimingRecord, name: String, spec: MedicationSpec,
                         meals: MealTimes) -> TimingProposal? {
        guard record.pending, let ruleID = record.proposedRuleID, let proposed = record.proposedMinutes else { return nil }
        return TimingProposal(name: name, current: ScheduleEngine.times(for: spec, meals: meals),
                              proposed: proposed, reason: reason(ruleID, name: name))
    }

    static func reason(_ ruleID: String, name: String) -> String {
        guard let timing = SpecialTiming(ruleID: ruleID) else {
            return "RemindRx no longer suggests special timing for \(name). The new times follow your daily routine in Settings."
        }
        if let note = timing.note { return note }
        return DoseNote.specialTiming(generic: timing.generic, reason: timing.reason).text
    }
}
