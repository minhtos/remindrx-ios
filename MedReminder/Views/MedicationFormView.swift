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
        ScheduleEngine.times(for: draft.spec(), meals: meals)
    }
    private var validationError: ScheduleError? {
        do { try ScheduleEngine.validate(others + [draft.spec()], meals: meals); return nil }
        catch { return error as? ScheduleError }
    }
    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespaces).isEmpty
            && (draft.frequency == .asNeeded || !draft.weekdays.isEmpty)
            && validationError == nil
    }

    var body: some View {
        Form {
            Section {
                Label("Check every field against your pill bottle. If anything looks wrong, fix it here or ask your pharmacist.",
                      systemImage: "exclamationmark.shield")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Palette.inkMuted)
            }

            Section("Medication") {
                TextField("Name", text: $draft.name)
                TextField("Strength (e.g. 500 mg)", text: $draft.strength)
            }

            Section("How often") {
                Picker("Schedule", selection: kindBinding) {
                    ForEach(FrequencyKind.allCases) { Text($0.label).tag($0) }
                }
                switch draft.frequency.kind {
                case .timesDaily:
                    Stepper("\(draft.frequency.value) time\(draft.frequency.value == 1 ? "" : "s") per day",
                            value: countBinding, in: 1...ScheduleLimits.maxSlotsPerDay)
                case .everyHours:
                    Stepper("Every \(draft.frequency.value) hours", value: countBinding, in: 3...24)
                case .bedtime, .asNeeded:
                    EmptyView()
                }
                if draft.frequency != .asNeeded {
                    Picker("Meals", selection: $draft.relation) {
                        ForEach(MealRelation.allCases) { Text($0.label).tag($0) }
                    }
                }
            }

            if draft.frequency != .asNeeded {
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
            } else if draft.customMinutes.isEmpty {
                // Keep existing custom times (editing); otherwise seed from the computed ones.
                draft.customMinutes = ScheduleEngine.minutes(frequency: draft.frequency, relation: draft.relation, meals: meals)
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

    private var kindBinding: Binding<FrequencyKind> {
        Binding(get: { draft.frequency.kind },
                set: { draft.frequency = .make($0, value: $0 == .everyHours ? 8 : max(draft.frequency.value, 1)) })
    }

    private var countBinding: Binding<Int> {
        Binding(get: { draft.frequency.value },
                set: { draft.frequency = .make(draft.frequency.kind, value: $0) })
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
