import SwiftUI
import SwiftData
import PhotosUI
import VisionKit

/// Adds a medication from a scan (or manual entry). With `updating`, it is the rescan of that medication's
/// new bottle instead: the same scan -> review -> confirm flow, but Save updates the existing record.
struct AddMedicationView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<Medication> { $0.isActive }) private var meds: [Medication]

    private let updating: Medication?
    private let onUpdated: () -> Void

    @State private var draft: MedicationDraft?
    @State private var rawText = ""
    @State private var showCamera = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var isProcessing = false
    @State private var errorMessage: String?

    init(updating: Medication? = nil, onUpdated: @escaping () -> Void = {}) {
        self.updating = updating
        self.onUpdated = onUpdated
    }

    var body: some View {
        NavigationStack {
            if let binding = Binding($draft) {
                MedicationFormView(
                    draft: binding,
                    others: meds.filter { $0.id != updating?.id }.map(\.spec),
                    rawText: rawText.isEmpty ? nil : rawText,
                    title: updating == nil ? "Review medication" : "Review new bottle",
                    changes: updating.map { binding.wrappedValue.changes(from: MedicationDraft(medication: $0)) },
                    onCancel: { dismiss() },
                    onSave: save)
            } else {
                chooser
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            DocumentCamera(
                onFinish: { images in
                    showCamera = false
                    Task { await process(images) }
                },
                onCancel: { showCamera = false })
            .ignoresSafeArea()
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    await process([image])
                }
                pickerItem = nil
            }
        }
        .alert("Couldn't read the label", isPresented: Binding(get: { errorMessage != nil },
                                                                set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var chooser: some View {
        VStack(spacing: Theme.Space.l) {
            Spacer()
            Image(systemName: "text.viewfinder")
                .font(.system(.largeTitle, design: .rounded).weight(.light))
                .imageScale(.large)
                .foregroundStyle(Theme.Palette.primary)
                .accessibilityHidden(true)
            Text(updating == nil ? "Scan your prescription label" : "Scan the new bottle")
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(updating == nil
                 ? "Hold the bottle label flat and well lit. You'll review everything before it's saved."
                 : "Hold the new label flat and well lit. You'll see what changed and review everything before it's saved.")
                .font(Theme.Font.body)
                .foregroundStyle(Theme.Palette.inkMuted)
                .multilineTextAlignment(.center)
            Spacer()

            if updating == nil && meds.count >= ScheduleLimits.maxMedications {
                Text("You've reached the limit of \(ScheduleLimits.maxMedications) medications. Remove one to add another.")
                    .font(Theme.Font.body).foregroundStyle(Theme.Palette.warning)
                    .multilineTextAlignment(.center)
            } else if isProcessing {
                ProgressView("Reading label…")
            } else {
                if VNDocumentCameraViewController.isSupported {
                    Button("Scan label") { showCamera = true }
                        .buttonStyle(PrimaryButtonStyle())
                }
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Text("Choose a photo")
                }
                .buttonStyle(SecondaryButtonStyle())
                if updating == nil {
                    Button("Enter manually") { draft = MedicationDraft() }
                        .frame(minHeight: Theme.Size.touchMin)
                }
            }
        }
        .padding(Theme.Space.l)
        .navigationTitle(updating == nil ? "Add medication" : "New bottle")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }

    private func process(_ images: [UIImage]) async {
        isProcessing = true
        defer { isProcessing = false }
        do {
            let text = try await TextRecognizer.recognize(images)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                errorMessage = "No text was found. Try again with better lighting, or enter the details manually."
                return
            }
            rawText = text
            let parsed = await Interpreters.default.interpret(text)
            draft = MedicationDraft(parsed: parsed)
            if let updating { draft?.keepPreferences(of: updating) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() {
        if let updating {
            guard let draft, Self.update(updating, with: draft, in: context) else { return }
            onUpdated()
        } else {
            guard let draft, Self.insert(draft, into: context) != nil else { return }
        }
        Task { await Rescheduler.run(context) }     // schedule, refill countdown and renewal ladder from the new data
        dismiss()
    }

    /// The rescan's only save path: updates `medication` in place, never creating a second one. Changes
    /// nothing (and returns false) unless the scanned draft was reviewed and confirmed against the label.
    @discardableResult
    static func update(_ medication: Medication, with draft: MedicationDraft, in context: ModelContext) -> Bool {
        guard medication.applyRescan(draft) else { return false }
        try? context.save()
        return true
    }

    /// The only place a Medication is created. Inserts nothing (and returns nil) unless the draft
    /// is ready to save, so an unconfirmed scan or an unchosen frequency can never be scheduled.
    @discardableResult
    static func insert(_ draft: MedicationDraft, into context: ModelContext) -> Medication? {
        guard let medication = Medication(draft: draft) else { return nil }
        context.insert(medication)
        try? context.save()
        return medication
    }
}
