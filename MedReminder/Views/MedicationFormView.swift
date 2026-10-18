import SwiftUI

/// Refill actions on the medication detail (edit) screen.
struct RefillActions {
    var offersNewBottleScan: Bool
    var onMarkRefilled: () -> Void
    var onScanNewBottle: () -> Void
    var onSameAsBefore: () -> Void
}

/// Review/edit form. Used after scanning (the patient must confirm what the AI read) and for editing.
struct MedicationFormView: View {
    @Binding var draft: MedicationDraft
    let others: [MedicationSpec]
    let rawText: String?
    let title: String
    /// Rescan of a new bottle: how the draft differs from the saved record (nil when not comparing).
    var changes: [DraftChange]? = nil
    /// Medication detail only.
    var refill: RefillActions? = nil
    let onCancel: () -> Void
    let onSave: () -> Void

    @State private var manualTimes = false

    private var meals: MealTimes { .current }
    private var computedTimes: [Int] {
        draft.spec().map { ScheduleEngine.times(for: $0, meals: meals) } ?? []
    }
    private var validationError: ScheduleError? {
        guard let spec = draft.spec() else { return nil }
        do { try ScheduleEngine.validate(others + [spec], meals: meals); return nil }
        catch { return error as? ScheduleError }
    }
    private var canSave: Bool { draft.isReadyToSave && validationError == nil }

    var body: some View {
        Form {
            Section {
                Label("Check every field against your pill bottle. If anything looks wrong, fix it here or ask your pharmacist.",
                      systemImage: "exclamationmark.shield")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Palette.inkMuted)
            }

            if let changes { changesSection(changes) }

            if let refill, refill.offersNewBottleScan {
                Section {
                    Label("New bottle? Scan it to update this medication.", systemImage: "doc.text.viewfinder")
                        .font(Theme.Font.title)
                        .foregroundStyle(Theme.Palette.ink)
                    Text("No refills were left on this prescription, so the new bottle comes from a renewal, and a renewal can change the directions. Scan it, or tell us the directions are the same as before.")
                        .font(Theme.Font.body)
                        .foregroundStyle(Theme.Palette.inkMuted)
                    Button("Scan new bottle", action: refill.onScanNewBottle)
                        .buttonStyle(PrimaryButtonStyle())
                    Button("Same as before", action: refill.onSameAsBefore)
                        .buttonStyle(SecondaryButtonStyle())
                }
            }

            if draft.frequencyUnreadable && draft.frequency == nil {
                Section {
                    Label("We could not read how often to take this. For your safety, we will not guess. Choose how often from your label or your pharmacist's instructions.",
                          systemImage: "exclamationmark.triangle")
                        .font(Theme.Font.body)
                        .foregroundStyle(Theme.Palette.warning)
                }
            }

            Section {
                TextField("Name", text: $draft.name)
                TextField("Strength (e.g. 500 mg)", text: $draft.strength)
            } header: {
                header("Medication", [.name, .strength])
            }

            Section {
                Picker("Schedule", selection: kindBinding) {
                    Text("Choose…").tag(FrequencyKind?.none)
                    ForEach(FrequencyKind.allCases) { Text($0.label).tag(FrequencyKind?.some($0)) }
                }
                switch draft.frequency {
                case .some(.timesDaily(let n)):
                    Stepper("\(n) time\(n == 1 ? "" : "s") per day",
                            value: countBinding, in: 1...ScheduleLimits.maxSlotsPerDay)
                case .some(.everyHours(let h)):
                    Stepper("Every \(h) hours", value: countBinding, in: 3...24)
                default:
                    EmptyView()
                }
                if let frequency = draft.frequency, frequency != .asNeeded {
                    Picker("Meals", selection: $draft.relation) {
                        ForEach(MealRelation.allCases) { Text($0.label).tag($0) }
                    }
                }
            } header: {
                header("How often", [.frequency, .relation, .instructions])
            } footer: {
                if draft.frequency == nil { Text("Required. Reminders are set only after you choose.") }
            }

            if let frequency = draft.frequency, frequency != .asNeeded {
                Section { weekdayChips } header: { header("Days", [.weekdays]) }

                Section {
                    Toggle("Set times manually", isOn: $manualTimes)
                    if manualTimes {
                        ForEach(draft.customMinutes.indices, id: \.self) { i in
                            DatePicker("Dose \(i + 1)", selection: minuteBinding(i), displayedComponents: .hourAndMinute)
                        }
                    } else {
                        ForEach(computedTimes, id: \.self) { Text($0.clockString).monospacedDigit() }
                    }
                } header: {
                    Text("Reminder times")
                } footer: {
                    if let validationError { Text(validationError.localizedDescription).foregroundStyle(Theme.Palette.warning) }
                    else { Text("Based on your meal times in Settings.") }
                }
            }

            if let supply = draft.refillSupply {
                Section {
                    TextField("Quantity dispensed", value: $draft.quantity, format: .number)
                        .keyboardType(.numberPad)
                    if draft.fillDate != nil {
                        DatePicker("Fill date", selection: fillDateBinding, displayedComponents: .date)
                        Button("Remove fill date") { draft.fillDate = nil }
                            .frame(minHeight: Theme.Size.touchMin)
                    } else {
                        Button("Add fill date") { draft.fillDate = Calendar.current.startOfDay(for: .now) }
                            .frame(minHeight: Theme.Size.touchMin)
                    }
                    LabeledContent("Refills left") {
                        TextField("Not set", value: $draft.refillsRemaining, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                    RefillStatusView(status: RefillPlanner.status(supply, now: .now),
                                     refillsRemaining: draft.refillsRemaining)
                    if let refill {
                        Button("Mark refilled", action: refill.onMarkRefilled)
                            .frame(minHeight: Theme.Size.touchMin)
                    }
                } header: {
                    header("Supply", [.quantity, .fillDate, .refillsRemaining])
                } footer: {
                    if supply.frequency != .asNeeded {
                        Text("Estimated from the quantity and your schedule, counting whole days only. Refill alerts come 7 and 5 days before you run out. With no refills left, a renewal reminder also comes 10 days before (about a 30-day supply) or 14 days before (about a 90-day supply). This is a reminder, not medical advice.")
                    }
                }
            }

            if draft.needsLabelConfirmation {
                Section {
                    Toggle("I have checked these details against my label", isOn: $draft.confirmedAgainstLabel)
                } footer: {
                    Text("Required before saving. Nothing is scheduled until you confirm.")
                }
            }

            if let rawText {
                Section {
                    DisclosureGroup("Text read from label") {
                        Text(rawText).font(Theme.Font.caption).foregroundStyle(Theme.Palette.inkMuted)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
            ToolbarItem(placement: .confirmationAction) { Button("Save", action: onSave).disabled(!canSave) }
        }
        .onAppear { manualTimes = !draft.customMinutes.isEmpty }
        .onChange(of: manualTimes) { _, on in
            if !on {
                draft.customMinutes = []
            } else if draft.customMinutes.isEmpty, let frequency = draft.frequency {
                // Keep existing custom times (editing); otherwise seed from the computed ones.
                draft.customMinutes = ScheduleEngine.minutes(frequency: frequency, relation: draft.relation, meals: meals)
            }
        }
        .onChange(of: draft.frequency) { _, _ in resetManual() }
        .onChange(of: draft.relation) { _, _ in resetManual() }
    }

    // MARK: Rescan changes

    private func changesSection(_ changes: [DraftChange]) -> some View {
        Section {
            if changes.isEmpty {
                Label("Nothing here differs from your saved record. Still check every field against the new label.",
                      systemImage: "checkmark.circle")
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.Palette.inkMuted)
            }
            ForEach(changes) { change in
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Label("\(change.field.label) changed", systemImage: "arrow.triangle.2.circlepath")
                        .font(Theme.Font.title)
                        .foregroundStyle(Theme.Palette.warning)
                    Text("Was: \(change.old)").font(Theme.Font.caption).foregroundStyle(Theme.Palette.inkMuted)
                    Text("Now: \(change.new)").font(Theme.Font.body).foregroundStyle(Theme.Palette.ink)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text(changes.isEmpty ? "Compared with your saved record"
                 : "\(changes.count) change\(changes.count == 1 ? "" : "s") from your saved record")
        } footer: {
            Text("A renewal can change the directions. Check each change against the new label before you confirm.")
        }
    }

    /// Section header that also says "Changed" (icon + text) when a rescan changed one of `fields`.
    private func header(_ title: String, _ fields: Set<DraftField>) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            if changes?.contains(where: { fields.contains($0.field) }) == true {
                Spacer()
                Label("Changed", systemImage: "arrow.triangle.2.circlepath")
                    .foregroundStyle(Theme.Palette.warning)
            }
        }
    }

    // MARK: Bindings

    private func resetManual() {
        manualTimes = false
        draft.customMinutes = []
    }

    /// "Choose…" (nil) until the patient picks a kind; picking one shows its count for them to set.
    private var kindBinding: Binding<FrequencyKind?> {
        Binding(get: { draft.frequency?.kind },
                set: { kind in
                    draft.frequency = kind.map { Frequency.make($0, value: $0 == .everyHours ? 8 : (draft.frequency?.value ?? 1)) }
                })
    }

    private var countBinding: Binding<Int> {
        Binding(get: { draft.frequency?.value ?? 1 },
                set: { value in draft.frequency = draft.frequency.map { Frequency.make($0.kind, value: value) } })
    }

    private var fillDateBinding: Binding<Date> {
        Binding(get: { draft.fillDate ?? .now }, set: { draft.fillDate = Calendar.current.startOfDay(for: $0) })
    }

    private func minuteBinding(_ i: Int) -> Binding<Date> {
        Binding(get: { Date.from(minutes: draft.customMinutes.indices.contains(i) ? draft.customMinutes[i] : 0) },
                set: { if draft.customMinutes.indices.contains(i) { draft.customMinutes[i] = $0.minutesOfDay } })
    }

    private var weekdayChips: some View {
        HStack(spacing: Theme.Space.xs) {
            ForEach(1...7, id: \.self) { day in
                let on = draft.weekdays.contains(day)
                Button {
                    if on { draft.weekdays.remove(day) } else { draft.weekdays.insert(day) }
                } label: {
                    Text(Calendar.current.veryShortStandaloneWeekdaySymbols[day - 1])
                        .font(Theme.Font.title)
                        .frame(maxWidth: .infinity, minHeight: Theme.Size.touchMin)
                        .foregroundStyle(on ? Theme.Palette.onPrimary : Theme.Palette.ink)
                        .background(on ? Theme.Palette.primary : Theme.Palette.surface, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
