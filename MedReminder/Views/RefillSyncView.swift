import SwiftUI
import SwiftData

/// RefillSync: one pickup date for every scheduled medication. Medications that run out first are bridged with
/// a pharmacy short fill; the rest refill early on that date. Never by stretching or skipping doses.
struct RefillSyncView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Medication> { $0.isActive }, sort: \Medication.createdAt) private var meds: [Medication]
    @AppStorage(RefillSyncSettings.Key.enabled) private var enabled = RefillSyncSettings.standard.enabled
    @AppStorage(RefillSyncSettings.Key.dayOfMonth) private var dayOfMonth = RefillSyncSettings.standard.dayOfMonth

    private var plan: SyncPlan {
        SyncPlanner.plan(meds.map(\.refillSupply),
                         target: RefillSyncSettings(enabled: enabled, dayOfMonth: dayOfMonth).target, now: .now)
    }

    var body: some View {
        let plan = self.plan
        Form {
            Section {
                Picker("Sync date", selection: $dayOfMonth) {
                    Text("Earliest run-out (suggested)").tag(0)
                    ForEach(RefillSyncSettings.dayChoices, id: \.self) { day in
                        Text("Day \(day) of each month").tag(day)
                    }
                }
                if let syncDate = plan.syncDate {
                    LabeledContent("Pickup date", value: syncDate.formatted(date: .complete, time: .omitted))
                }
                Toggle("Use this date for refill alerts", isOn: $enabled)
            } footer: {
                Text("While this is on, refill and renewal alerts count down to your pickup date. Medications that run out sooner still get alerts in time for a short fill. Dose reminders don't change.")
            }

            if !plan.rows.isEmpty {
                Section("Your medications") {
                    ForEach(plan.rows) { row in
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(row.name).font(Theme.Font.title).foregroundStyle(Theme.Palette.ink)
                            Text("Runs out around \(row.runout.formatted(.dateTime.month(.abbreviated).day()))")
                                .font(Theme.Font.caption).foregroundStyle(Theme.Palette.inkMuted)
                            Label(SyncPlanner.actionText(row),
                                  systemImage: row.shortFillDays > 0 ? "pills" : "calendar")
                                .font(Theme.Font.caption).foregroundStyle(Theme.Palette.ink)
                            if row.renewalNeeded {
                                Label(SyncPlanner.renewalText, systemImage: "exclamationmark.circle")
                                    .font(Theme.Font.caption).foregroundStyle(Theme.Palette.warning)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: Theme.Size.touchMin, alignment: .leading)
                    }
                }
            }

            if !plan.excluded.isEmpty {
                Section("Not included") {
                    ForEach(plan.excluded) { med in
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(med.name).font(Theme.Font.title).foregroundStyle(Theme.Palette.ink)
                            Label(SyncPlanner.exclusionText(med.reason), systemImage: "info.circle")
                                .font(Theme.Font.caption).foregroundStyle(Theme.Palette.inkMuted)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Section {
                let summary = SyncPlanner.pharmacistSummary(plan)
                Text(summary)
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.Palette.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if plan.syncDate != nil {
                    ShareLink(item: summary) { Label("Share with my pharmacy", systemImage: "square.and.arrow.up") }
                        .frame(minHeight: Theme.Size.touchMin)
                }
            } header: {
                Text("For your pharmacist")
            } footer: {
                Text("Keep taking every dose as prescribed — never stretch or skip doses to reach a sync date. Your pharmacist decides what can be filled short or early. This is a planning aid, not medical advice.")
            }
        }
        .navigationTitle("Refill sync")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: [enabled ? 1 : 0, dayOfMonth]) { _, _ in
            Task { await Rescheduler.run(context) }
        }
    }
}
