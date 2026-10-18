import SwiftUI

/// Review/edit form. Used after scanning (the patient must confirm what the AI read) and for editing.
struct MedicationFormView: View {
    @Binding var draft: MedicationDraft
    let others: [MedicationSpec]
    let rawText: String?
    let title: String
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

            if draft.frequencyUnreadable && draft.frequency == nil {
                Section {
                    Label("We could not read how often to take this. For your safety, we will not guess. Choose how often from your label or your pharmacist's instructions.",
                          systemImage: "exclamationmark.triangle")
                        .font(Theme.Font.body)
                        .foregroundStyle(Theme.Palette.warning)
                }
            }

            Section("Medication") {
                TextField("Name", text: $draft.name)
                TextField("Strength (e.g. 500 mg)", text: $draft.strength)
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
                Text("How often")
            } footer: {
                if draft.frequency == nil { Text("Required. Reminders are set only after you choose.") }
            }

            if let frequency = draft.frequency, frequency != .asNeeded {
                Section("Days") { weekdayChips }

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
                    RefillStatusView(status: RefillPlanner.status(supply, now: .now))
                } header: {
                    Text("Supply")
                } footer: {
                    if supply.frequency != .asNeeded {
                        Text("Estimated from the quantity and your schedule, counting whole days only. Refill alerts come 7 and 5 days before you run out. This is a reminder, not medical advice.")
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
