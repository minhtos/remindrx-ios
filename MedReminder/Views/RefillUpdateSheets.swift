import SwiftUI

/// "Mark refilled": the patient checks the new fill date and quantity (pre-filled), and refills left counts
/// down by one when known. The edit screen replans afterwards, which replaces the old refill alerts.
struct MarkRefilledSheet: View {
    @Environment(\.dismiss) private var dismiss
    let medication: Medication
    let onSaved: () -> Void

    @State private var fillDate = Calendar.current.startOfDay(for: .now)
    @State private var quantity: Int?

    init(medication: Medication, onSaved: @escaping () -> Void) {
        self.medication = medication
        self.onSaved = onSaved
        _quantity = State(initialValue: medication.quantityDispensed)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Fill date", selection: $fillDate, displayedComponents: .date)
                    TextField("Quantity dispensed", value: $quantity, format: .number)
                        .keyboardType(.numberPad)
                } header: {
                    Text(medication.displayName)
                } footer: {
                    Text("Check these against the new bottle.")
                }

                if let refills = medication.refillsRemaining {
                    Section {
                        Label(refills == 0
                              ? "No refills were left, so this is likely a renewed prescription. Next, you'll be asked to scan the new bottle or confirm its directions."
                              : "Refills left: \(refills) now, \(RefillPlanner.refillsAfterRefill(refills) ?? 0) after this refill.",
                              systemImage: refills == 0 ? "doc.text.viewfinder" : "arrow.clockwise")
                            .font(Theme.Font.body)
                            .foregroundStyle(Theme.Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .navigationTitle("Mark refilled")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        medication.markRefilled(fillDate: fillDate, quantity: quantity)
                        onSaved()
                        dismiss()
                    }
                }
            }
        }
    }
}

/// The explicit way to skip the rescan after a renewal. Shows the saved directions; nothing is recorded until
/// the patient states the new label matches them. Then only the new fill details are saved, together with
/// that statement and its date.
struct SameAsBeforeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let medication: Medication
    let onSaved: () -> Void

    @State private var matches = false
    @State private var fillDate: Date
    @State private var quantity: Int?
    @State private var refills: Int?

    init(medication: Medication, onSaved: @escaping () -> Void) {
        self.medication = medication
        self.onSaved = onSaved
        let today = Calendar.current.startOfDay(for: .now)
        // After "Mark refilled" the record already holds the new fill date; otherwise the bottle is new today.
        _fillDate = State(initialValue: medication.newBottleReviewPending ? (medication.fillDate ?? today) : today)
        _quantity = State(initialValue: medication.quantityDispensed)
        _refills = State(initialValue: medication.refillsRemaining)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("How often", value: medication.frequency.summary)
                    if medication.frequency != .asNeeded {
                        LabeledContent("Meals", value: medication.mealRelation.label)
                    }
                    if !medication.instructions.isEmpty {
                        Text(medication.instructions)
                            .font(Theme.Font.body)
                            .foregroundStyle(Theme.Palette.inkMuted)
                    }
                } header: {
                    Text("Saved directions for \(medication.displayName)")
                }

                Section {
                    Toggle("The directions on my new label are the same as these", isOn: $matches)
                } footer: {
                    Text("Required. If anything on the new label is different, cancel and scan the new bottle instead.")
                }

                Section("New bottle") {
                    DatePicker("Fill date", selection: $fillDate, displayedComponents: .date)
                    TextField("Quantity dispensed", value: $quantity, format: .number)
                        .keyboardType(.numberPad)
                    LabeledContent("Refills left") {
                        TextField("Not set", value: $refills, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
            .navigationTitle("Same as before")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        medication.confirmUnchanged(fillDate: fillDate, quantity: quantity,
                                                    refillsRemaining: refills, at: .now)
                        onSaved()
                        dismiss()
                    }
                    .disabled(!matches)
                }
            }
        }
    }
}
