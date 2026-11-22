#if DEBUG
import SwiftUI
import AVFoundation
import PhotosUI

/// DEBUG-only bench screen for the two-pass capture spike. Not part of the production scan flow.
struct ScanSpikeBenchView: View {
    @State private var pickerItem: PhotosPickerItem?
    @State private var output: ScanSpikeRecognizer.Output?
    @State private var errorText: String?
    @State private var busy = false
    @State private var showCamera = false
    @State private var showReference = false

    var body: some View {
        List {
            Section("Capture") {
                Button("Camera") { showCamera = true }
                    .frame(minHeight: Theme.Size.touchMin)
                PhotosPicker("Import photo", selection: $pickerItem, matching: .images)
                    .frame(minHeight: Theme.Size.touchMin)
                if busy { ProgressView("Recognizing…") }
                if let errorText { Text(errorText).foregroundStyle(Theme.Palette.warning) }
            }
            if let output {
                ocrSection("Pass 1 — center strip (x 0.30, w 0.40)", text: output.strip)
                ocrSection("Pass 2 — full frame", text: output.full)
            }
            Section {
                Toggle("Show reference bottles", isOn: $showReference)
                    .frame(minHeight: Theme.Size.touchMin)
            }
            if showReference {
                ForEach(ReferenceBottle.all) { bottle in
                    Section("Reference \(bottle.id) — \(bottle.pharmacy)") {
                        ForEach(bottle.fields, id: \.label) { field in
                            VStack(alignment: .leading) {
                                Text(field.label).font(Theme.Font.caption).foregroundStyle(Theme.Palette.inkMuted)
                                Text(field.value).font(Theme.Font.body)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Scan spike")
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self),
                          let image = UIImage(data: data) else {
                        errorText = "Could not load that photo."
                        return
                    }
                    await run(image)
                } catch {
                    errorText = error.localizedDescription
                }
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            SpikeCameraView(onCapture: { image in
                showCamera = false
                Task { await run(image) }
            }, onCancel: { showCamera = false })
        }
    }

    private func ocrSection(_ title: String, text: String) -> some View {
        Section(title) {
            Text(text.isEmpty ? "(no text recognized)" : text)
                .font(Theme.Font.body.monospaced())
                .textSelection(.enabled)
            Button("Copy") { UIPasteboard.general.string = text }
                .frame(minHeight: Theme.Size.touchMin)
        }
    }

    private func run(_ image: UIImage) async {
        busy = true
        errorText = nil
        defer { busy = false }
        do { output = try await ScanSpikeRecognizer.runBothPasses(on: image) }
        catch { errorText = error.localizedDescription }
    }
}

/// Full-screen AVFoundation capture with a strip guide overlay.
struct SpikeCameraView: View {
    let onCapture: (UIImage) -> Void
    let onCancel: () -> Void
    @StateObject private var camera = SpikeCameraModel()

    var body: some View {
        ZStack {
            if camera.available {
                SpikePreview(session: camera.session).ignoresSafeArea()
                GeometryReader { geo in
                    let strip = ScanSpikeGeometry.stripTopLeft
                    Rectangle()
                        .stroke(Theme.Palette.success, lineWidth: 2)
                        .frame(width: strip.width * geo.size.width, height: strip.height * geo.size.height)
                        .position(x: (strip.minX + strip.width / 2) * geo.size.width,
                                  y: (strip.minY + strip.height / 2) * geo.size.height)
                }
                .allowsHitTesting(false)
            } else {
                Text("No camera available (simulator?). Use Import photo.")
                    .foregroundStyle(Theme.Palette.ink).padding(Theme.Space.l)
            }
            VStack {
                Spacer()
                HStack {
                    Button("Cancel", action: onCancel)
                        .frame(minWidth: Theme.Size.touchMin, minHeight: Theme.Size.touchMin)
                    Spacer()
                    if camera.available {
                        Button("Capture") { camera.capture(onCapture) }
                            .buttonStyle(.borderedProminent)
                            .frame(minHeight: Theme.Size.button)
                    }
                }
                .padding(Theme.Space.l)
                .background(Theme.Palette.canvas.opacity(0.8))
            }
        }
        .background(Theme.Palette.canvas)
        .task { await camera.start() }
        .onDisappear { camera.stop() }
    }
}

@MainActor
final class SpikeCameraModel: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    @Published var available = false
    private let output = AVCapturePhotoOutput()
    private var completion: ((UIImage) -> Void)?

    func start() async {
        guard await AVCaptureDevice.requestAccess(for: .video),
              let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        session.beginConfiguration()
        session.sessionPreset = .photo
        if session.canAddInput(input) { session.addInput(input) }
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
        available = true
        let s = session
        DispatchQueue.global(qos: .userInitiated).async { s.startRunning() }
    }

    func stop() {
        let s = session
        DispatchQueue.global(qos: .userInitiated).async { if s.isRunning { s.stopRunning() } }
    }

    func capture(_ done: @escaping (UIImage) -> Void) {
        completion = done
        output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
    }

    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
                                 error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation(), let image = UIImage(data: data) else { return }
        Task { @MainActor in self.completion?(image) }
    }
}

struct SpikePreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspectFill
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}
#endif
