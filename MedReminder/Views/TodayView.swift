import SwiftUI
import SwiftData

struct TodayView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Medication> { $0.isActive }, sort: \Medication.createdAt) private var meds: [Medication]
    @Query private var events: [DoseEvent]
    @AppStorage(MealTimes.Key.snooze) private var snoozeMinutes = 10
    @State private var snoozedUntil: [Int: Date] = [:]
    @State private var showAdd = false

    /// A dose can be confirmed starting this long before its scheduled time.
    private let confirmWindow = 60
    /// After this long past the scheduled time a dose is shown as overdue.
    private let graceMinutes = 15

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { timeline in
                content(now: timeline.date)
            }
            .navigationTitle("Today")
            .background(Theme.Palette.canvas)
            .sheet(isPresented: $showAdd) { AddMedicationView() }
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(now: Date) -> some View {
        let cal = Calendar.current
        let weekday = cal.component(.weekday, from: now)
        let slots = ScheduleEngine.slots(for: meds.map(\.spec), on: weekday, meals: .current)
        let todays = events.filter { cal.isDate($0.day, inSameDayAs: now) }
        let byID = Dictionary(uniqueKeysWithValues: meds.map { ($0.id, $0) })
        let asNeeded = meds.filter { $0.frequency == .asNeeded }

        if meds.isEmpty {
            EmptyStateView(
                symbol: "pills",
                title: "No medications yet",
                message: "Scan a prescription label and RemindRx will set up your dose reminders. You review everything before it's saved.",
                actionTitle: "Scan a label",
                actionHint: "Opens Add medication, where you can scan a label, choose a photo, or enter the details.") {
                showAdd = true
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    summary(slots: slots, events: todays)
                    // After a renewal, reminders keep the saved directions until the new bottle is reviewed: say so here.
                    ForEach(meds.filter(\.newBottleReviewPending)) { med in
                        Card {
                            Label("New bottle for \(med.displayName): in Medications, scan it or confirm its directions are the same.",
                                  systemImage: "doc.text.viewfinder")
                                .font(Theme.Font.body)
                                .foregroundStyle(Theme.Palette.warning)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    ForEach(slots) { slot in
                        let resolved = todays.filter { $0.slotMinute == slot.minute && slot.medicationIDs.contains($0.medicationID) }
                        SlotCard(
                            slot: slot,
                            meds: slot.medicationIDs.compactMap { byID[$0] },
                            state: state(of: slot, resolved: resolved, now: now),
                            snoozedUntil: snoozedUntil[slot.minute].flatMap { $0 > now ? $0 : nil },
                            snoozeMinutes: snoozeMinutes,
                            onConfirm: { resolve(slot, as: .taken, meds: byID, now: now) },
                            onSkip: { resolve(slot, as: .skipped, meds: byID, now: now) },
                            onSnooze: { minutes in snooze(slot, minutes: minutes, meds: byID, now: now) }
                        )
                    }
                    if slots.isEmpty {
                        Card {
                            Label {
                                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                                    Text("Nothing scheduled today").font(Theme.Font.title).foregroundStyle(Theme.Palette.ink)
                                    Text("None of your reminders fall on today. See other days in Medications, under Weekly schedule.")
                                        .font(Theme.Font.body).foregroundStyle(Theme.Palette.inkMuted)
                                }
                                .fixedSize(horizontal: false, vertical: true)
                            } icon: {
                                Image(systemName: "calendar").foregroundStyle(Theme.Palette.primary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if !asNeeded.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            Text("As needed").font(Theme.Font.title)
                            ForEach(asNeeded) { med in
                                Text(med.displayName).font(Theme.Font.body).foregroundStyle(Theme.Palette.inkMuted)
                            }
                        }
                        .padding(.top, Theme.Space.s)
                    }
                }
                .padding(Theme.Space.m)
            }
        }
    }

    private func summary(slots: [DoseSlot], events: [DoseEvent]) -> some View {
        let total = slots.reduce(0) { $0 + $1.medicationIDs.count }
        let done = slots.reduce(0) { acc, slot in
            acc + events.filter { $0.slotMinute == slot.minute && slot.medicationIDs.contains($0.medicationID) }.count
        }
        return Text(total == 0 ? "" : "\(done) of \(total) doses done")
            .font(Theme.Font.caption)
            .foregroundStyle(Theme.Palette.inkMuted)
    }

    // MARK: State

    private func state(of slot: DoseSlot, resolved: [DoseEvent], now: Date) -> SlotCard.Phase {
        if resolved.count >= slot.medicationIDs.count {
            return .done(skipped: resolved.allSatisfy { $0.status == .skipped })
        }
        let nowMinute = now.minutesOfDay
        if nowMinute < slot.minute - confirmWindow { return .upcoming }
        return nowMinute > slot.minute + graceMinutes ? .overdue : .due
    }

    // MARK: Actions

    private func resolve(_ slot: DoseSlot, as status: DoseStatus, meds: [UUID: Medication], now: Date) {
        let day = Calendar.current.startOfDay(for: now)
        let already = Set(events.filter { $0.day == day && $0.slotMinute == slot.minute }.map(\.medicationID))
        for id in slot.medicationIDs where !already.contains(id) {
            context.insert(DoseEvent(medicationID: id, day: day, slotMinute: slot.minute, status: status))
        }
        try? context.save()
        snoozedUntil[slot.minute] = nil
        Task {
            await NotificationScheduler.shared.clear(minute: slot.minute)
            await Rescheduler.run(context)      // drops follow-ups for this dose, refills the budget
        }
    }

    private func snooze(_ slot: DoseSlot, minutes: Int, meds: [UUID: Medication], now: Date) {
        let body = slot.medicationIDs.compactMap { meds[$0]?.displayName }.joined(separator: "\n")
        snoozedUntil[slot.minute] = now.addingTimeInterval(TimeInterval(minutes * 60))
        Task {
            await NotificationScheduler.shared.snooze(title: Reminder.doseTitle, body: body,
                                                      minute: slot.minute, minutes: minutes)
            await Rescheduler.run(context)      // replans this dose's nudges around the next slot, tops up the horizon
        }
    }
}

// MARK: - Slot card

struct SlotCard: View {
    enum Phase { case upcoming, due, overdue, done(skipped: Bool) }

    let slot: DoseSlot
    let meds: [Medication]
    let state: Phase
    let snoozedUntil: Date?
    let snoozeMinutes: Int
    let onConfirm: () -> Void
    let onSkip: () -> Void
    let onSnooze: (Int) -> Void

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                HStack(alignment: .firstTextBaseline) {
                    Text(slot.minute.clockString).font(Theme.Font.time).foregroundStyle(Theme.Palette.ink)
                    Spacer()
                    badge
                }
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    ForEach(meds) { med in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(med.displayName).font(Theme.Font.body).foregroundStyle(Theme.Palette.ink)
                            if med.mealRelation != .none {
                                Text(med.mealRelation.label)
                                    .font(Theme.Font.caption).foregroundStyle(Theme.Palette.inkMuted)
                            }
                        }
                    }
                }
                if isActionable { controls }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var isActionable: Bool {
        switch state {
        case .due, .overdue: true
        case .upcoming, .done: false
        }
    }

    @ViewBuilder private var badge: some View {
        switch state {
        case .upcoming:
            Label("Upcoming", systemImage: "clock")
                .font(Theme.Font.caption).foregroundStyle(Theme.Palette.inkMuted)
        case .due:
            Label("Due now", systemImage: "bell.fill")
                .font(Theme.Font.caption.weight(.semibold)).foregroundStyle(Theme.Palette.primary)
        case .overdue:
            Label("Overdue", systemImage: "exclamationmark.circle.fill")
                .font(Theme.Font.caption.weight(.semibold)).foregroundStyle(Theme.Palette.warning)
        case .done(let skipped):
            Label(skipped ? "Skipped" : "Taken", systemImage: skipped ? "forward.circle" : "checkmark.circle.fill")
                .font(Theme.Font.caption.weight(.semibold))
                .foregroundStyle(skipped ? Theme.Palette.inkMuted : Theme.Palette.success)
        }
    }

    private var controls: some View {
        VStack(spacing: Theme.Space.s) {
            SwipeToConfirm(label: "Swipe to confirm taken", onConfirm: onConfirm)
            if let snoozedUntil {
                Text("Snoozed until \(snoozedUntil.formatted(date: .omitted, time: .shortened))")
                    .font(Theme.Font.caption).foregroundStyle(Theme.Palette.inkMuted)
            }
            HStack {
                Menu {
                    ForEach([snoozeMinutes, 15, 30].uniqued(), id: \.self) { m in
                        Button("Snooze \(m) min") { onSnooze(m) }
                    }
                } label: {
                    Label("Snooze", systemImage: "zzz")
                        .frame(minHeight: Theme.Size.touchMin)
                }
                Spacer()
                Button(role: .destructive, action: onSkip) {
                    Text("Skip").frame(minHeight: Theme.Size.touchMin)
                }
            }
            .font(Theme.Font.body)
        }
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
