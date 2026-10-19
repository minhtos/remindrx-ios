import SwiftUI
import SwiftData

struct MedicationsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Medication.createdAt) private var meds: [Medication]
    @State private var showAdd = false
    @State private var editing: Medication?

    private var active: [Medication] { meds.filter(\.isActive) }

    var body: some View {
        NavigationStack {
            Group {
                if active.isEmpty {
                    EmptyStateView(
                        symbol: "doc.text.viewfinder",
                        title: "No medications",
                        message: "Add one by scanning its prescription label. RemindRx keeps up to \(ScheduleLimits.maxMedications) medications.",
                        actionTitle: "Scan a label",
                        actionHint: "Opens Add medication, where you can scan a label, choose a photo, or enter the details.") {
                        showAdd = true
                    }
                } else {
                    list
                }
            }
            .navigationTitle("Medications")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showAdd = true } label: { Label("Add medication", systemImage: "plus") }
                        .disabled(active.count >= ScheduleLimits.maxMedications)
                }
            }
            .sheet(isPresented: $showAdd) { AddMedicationView() }
            .sheet(item: $editing) { med in EditMedicationView(medication: med) }
        }
    }

    private var list: some View {
        List {
            Section {
                ForEach(active) { med in
                    Button { editing = med } label: {
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(med.displayName).font(Theme.Font.title).foregroundStyle(Theme.Palette.ink)
                            Text(detail(med)).font(Theme.Font.caption).foregroundStyle(Theme.Palette.inkMuted)
                            RefillStatusView(status: RefillPlanner.status(med.refillSupply, now: .now),
                                             refillsRemaining: med.refillsRemaining, font: Theme.Font.caption)
                            if med.newBottleReviewPending {
                                Label("New bottle: scan it or confirm the directions", systemImage: "doc.text.viewfinder")
                                    .font(Theme.Font.caption)
                                    .foregroundStyle(Theme.Palette.warning)
                            }
                            if med.timingReviewPending {
                                Label("Timing change to review", systemImage: "clock.arrow.2.circlepath")
                                    .font(Theme.Font.caption)
                                    .foregroundStyle(Theme.Palette.warning)
                            }
                        }
                        .frame(minHeight: Theme.Size.touchMin, alignment: .leading)
                    }
                }
                .onDelete(perform: delete)
            } header: {
                Text("\(active.count) of \(ScheduleLimits.maxMedications) medications")
            }

            Section {
                NavigationLink("Weekly schedule") { WeeklyScheduleView() }
                NavigationLink("Refill sync") { RefillSyncView() }
            }
        }
    }

    private func detail(_ med: Medication) -> String {
        var parts = [med.frequency.summary]
        if med.frequency == .weekly(.threeTimes) || med.frequency == .weekly(.once) {
            let symbols = Calendar.current.shortWeekdaySymbols
            parts.append(med.weekdays.sorted().map { symbols[$0 - 1] }.joined(separator: ", "))
        }
        if med.mealRelation != .none { parts.append(med.mealRelation.label.lowercased()) }
        return parts.joined(separator: " · ")
    }

    private func delete(at offsets: IndexSet) {
        for i in offsets { context.delete(active[i]) }
        try? context.save()
        Task { await Rescheduler.run(context) }
    }
}

struct EditMedicationView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var meds: [Medication]
    let medication: Medication
    @State private var draft: MedicationDraft
    @State private var refillTask: RefillTask?

    private enum RefillTask: String, Identifiable {
        case markRefilled, rescan, sameAsBefore
        var id: String { rawValue }
    }

    init(medication: Medication) {
        self.medication = medication
        _draft = State(initialValue: MedicationDraft(medication: medication))
    }

    var body: some View {
        NavigationStack {
            MedicationFormView(
                draft: $draft,
                others: meds.filter { $0.isActive && $0.id != medication.id }.map(\.spec),
                rawText: nil,
                title: "Edit medication",
                refill: RefillActions(
                    offersNewBottleScan: RefillPlanner.offersNewBottleScan(
                        medication.refillSupply, reviewPending: medication.newBottleReviewPending, now: .now),
                    onMarkRefilled: { refillTask = .markRefilled },
                    onScanNewBottle: { refillTask = .rescan },
                    onSameAsBefore: { refillTask = .sameAsBefore }),
                timingReview: medication.timingProposal(meals: .current).map { proposal in
                    TimingReviewActions(proposal: proposal,
                                        onConfirm: { decideTiming(confirm: true) },
                                        onKeep: { decideTiming(confirm: false) })
                },
                onCancel: { dismiss() },
                onSave: {
                    guard medication.apply(draft) else { return }
                    try? context.save()
                    Task { await Rescheduler.run(context) }
                    dismiss()
                })
        }
        .sheet(item: $refillTask) { task in
            switch task {
            case .markRefilled: MarkRefilledSheet(medication: medication, onSaved: refillSaved)
            case .sameAsBefore: SameAsBeforeSheet(medication: medication, onSaved: refillSaved)
            case .rescan: AddMedicationView(updating: medication) { draft = MedicationDraft(medication: medication) }
            }
        }
    }

    /// The patient's answer to the timing review: record it, carry the rule into this open form (so its Save
    /// keeps the decision), then replan through the budget gate.
    private func decideTiming(confirm: Bool) {
        if confirm { medication.confirmTimingChange() } else { medication.keepCurrentTiming() }
        draft.timingRuleID = medication.timingRuleID
        try? context.save()
        Task { await Rescheduler.run(context) }
    }

    /// A refill sheet saved new fill details on the record: carry them into this open form (so its Save
    /// keeps them), then replan, which replaces the old refill and renewal alerts.
    private func refillSaved() {
        draft.quantity = medication.quantityDispensed
        draft.fillDate = medication.fillDate
        draft.refillsRemaining = medication.refillsRemaining
        try? context.save()
        Task { await Rescheduler.run(context) }
    }
}

struct WeeklyScheduleView: View {
    @Query(filter: #Predicate<Medication> { $0.isActive }, sort: \Medication.createdAt) private var meds: [Medication]

    var body: some View {
        let byID = Dictionary(uniqueKeysWithValues: meds.map { ($0.id, $0) })
        let specs = meds.map(\.spec)
        let today = Calendar.current.startOfDay(for: .now)
        // The next 7 dates rather than abstract weekdays, so every-other-day medications show on their real days.
        let days = (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
        List {
            ForEach(days, id: \.self) { day in
                let slots = ScheduleEngine.slots(for: specs, onDay: day, meals: .current)
                Section(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())) {
                    if slots.isEmpty {
                        Text("Nothing scheduled").foregroundStyle(Theme.Palette.inkMuted)
                    }
                    ForEach(slots) { slot in
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(slot.minute.clockString).font(Theme.Font.title)
                            Text(slot.medicationIDs.compactMap { byID[$0]?.displayName }.joined(separator: ", "))
                                .font(Theme.Font.caption).foregroundStyle(Theme.Palette.inkMuted)
                        }
                    }
                }
            }
        }
        .navigationTitle("Weekly schedule")
        .navigationBarTitleDisplayMode(.inline)
    }
}
