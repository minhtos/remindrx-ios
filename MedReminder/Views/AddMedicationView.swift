import SwiftUI
import SwiftData
import PhotosUI
import VisionKit

struct AddMedicationView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<Medication> { $0.isActive }) private var meds: [Medication]

    @State private var draft: MedicationDraft?
    @State private var rawText = ""
    @State private var showCamera = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var isProcessing = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            if let binding = Binding($draft) {
                MedicationFormView(
                    draft: binding,
                    others: meds.map(\.spec),
                    rawText: rawText.isEmpty ? nil : rawText,
                    title: "Review medication",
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
            Text("Scan your prescription label")
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
            Text("Hold the bottle label flat and well lit. You'll review everything before it's saved.")
                .font(Theme.Font.body)
                .foregroundStyle(Theme.Palette.inkMuted)
                .multilineTextAlignment(.center)
            Spacer()

            if meds.count >= ScheduleLimits.maxMedications {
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
                Button("Enter manually") { draft = MedicationDraft() }
                    .frame(minHeight: Theme.Size.touchMin)
            }
        }
        .padding(Theme.Space.l)
        .navigationTitle("Add medication")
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
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() {
        guard let draft, Self.insert(draft, into: context) != nil else { return }
        Task { await Rescheduler.run(context) }
        dismiss()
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
