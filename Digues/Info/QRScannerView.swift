@preconcurrency import AVFoundation
import PhotosUI
import SwiftUI

/// Full-screen QR scanner layout:
/// 62.5% of 0.8 black outside a square viewfinder (screen width - 132pt, at least 240pt), 4pt white corner strokes,
/// 32pt bold title and 17pt text 48pt above it, 72pt glass gallery and torch buttons 98pt below it.
struct QRScannerView: View {
    /// false for codes that aren't invites, such as linking a device.
    var scansInvites = true
    /// Called once with the first code read; the scanner dismisses itself.
    let onCode: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var photo: PhotosPickerItem?
    @State private var torchOn = false
    @State private var hasTorch = false
    @State private var cameraDenied = false
    @State private var error: String?
    @State private var done = false

    var body: some View {
        // Outer reader: safe-area insets. Inner one: the full screen, which centres the viewfinder.
        GeometryReader { safe in
            GeometryReader { geo in
                let size = geo.size
                let insetTop = safe.safeAreaInsets.top
                let side = Self.viewfinderSide(size)
                let frame = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)

                ZStack(alignment: .topLeading) {
                    CameraPreview(torchOn: torchOn, hasTorch: $hasTorch, denied: $cameraDenied, onCode: finish)
                    Path { path in
                        path.addRect(CGRect(origin: .zero, size: size))
                        path.addRect(frame)
                    }
                    .fill(.black.opacity(0.8 * 0.625), style: FillStyle(eoFill: true))
                    ViewfinderCorners()
                        .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .frame(width: side, height: side)
                        .offset(x: frame.minX, y: frame.minY)

                    // The title hides when it would run into the top buttons.
                    let text: LocalizedStringKey =
                        switch (cameraDenied, scansInvites) {
                        case (true, true): "Allow camera access in Settings, or choose a picture with an invite."
                        case (true, false): "Allow camera access in Settings, or choose a picture of the QR code."
                        case (false, true): "Point the camera at someone\u{2019}s Digues invite."
                        case (false, false): "Point the camera at a Delta Chat or Digues QR code."
                        }
                    let instructions = Text(text).font(.system(size: 17))
                    ViewThatFits(in: .vertical) {
                        VStack(spacing: 18) {
                            Text(scansInvites ? "Scan Invite" : "Scan QR Code").font(.system(size: 32, weight: .bold))
                            instructions
                        }
                        instructions
                    }
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
                    .frame(width: size.width, height: max(0, frame.minY - 48 - topBarBottom(insetTop)), alignment: .bottom)
                    .offset(y: topBarBottom(insetTop))

                    if let error {
                        Text(error)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .frame(width: size.width)
                            .offset(y: frame.maxY + 48)
                    }

                    HStack(spacing: 0) {
                        PhotosPicker(selection: $photo, matching: .images) {
                            ScannerGlassIcon(systemName: "photo.on.rectangle")
                        }
                        .accessibilityLabel("Choose from Gallery")
                        if hasTorch {
                            Button {
                                torchOn.toggle()
                            } label: {
                                ScannerGlassIcon(systemName: torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                            }
                            .accessibilityLabel("Flashlight")
                        }
                    }
                    .frame(width: size.width)
                    .offset(y: min(frame.maxY + 98, size.height - 72 - 10))

                    HStack {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
                        }
                        .diguesGlassCircle(.clear, interactive: true)
                        .accessibilityLabel("Close")
                        Spacer()
                        // The system paste control reads the clipboard without asking for permission.
                        PasteButton(payloadType: String.self, onPaste: paste)
                            .labelStyle(.titleOnly)
                            .buttonBorderShape(.capsule)
                            .tint(.white.opacity(0.2))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.top, insetTop + 10)
                }
            }
            .ignoresSafeArea()
        }
        .background(.black)
        .preferredColorScheme(.dark)
        .statusBarHidden(false)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let code = await Self.decode(data) {
                    finish(code)
                } else {
                    showError(
                        scansInvites
                            ? String(localized: "No invite found in that picture.")
                            : String(localized: "No QR code found in that picture."))
                }
            }
        }
    }

    @concurrent static func decode(_ data: Data) async -> String? { QRImage.decode(data) }

    /// Bottom of the close / Paste row plus a gap.
    private func topBarBottom(_ insetTop: CGFloat) -> CGFloat { insetTop + 10 + 44 + 12 }

    static func viewfinderSide(_ size: CGSize) -> CGFloat {
        let side = max(240, size.width - 132)
        // Landscape: leave room for the texts above and the buttons below.
        return size.width > size.height ? max(240, min(side, size.height - 240)) : side
    }

    private func paste(_ strings: [String]) {
        let text = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if text.isEmpty { showError(String(localized: "No link copied.")) } else { finish(text) }
    }

    private func showError(_ message: String) {
        DiguesHaptics.error()
        error = message
    }

    private func finish(_ code: String) {
        guard !done else { return }
        done = true
        DiguesHaptics.success()
        dismiss()
        onCode(code)
    }
}

/// 72pt glass button.
private struct ScannerGlassIcon: View {
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 24))
            .foregroundStyle(.white)
            .frame(width: 72, height: 72)
            .diguesGlassCircle(.clear, interactive: true)
    }
}

/// Four rounded corners, 24pt arms (6pt corner radius).
private struct ViewfinderCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 6, arm: CGFloat = 24
        var path = Path()
        for (corner, dx, dy) in [
            (CGPoint(x: rect.minX, y: rect.minY), 1.0, 1.0), (CGPoint(x: rect.maxX, y: rect.minY), -1.0, 1.0),
            (CGPoint(x: rect.maxX, y: rect.maxY), -1.0, -1.0), (CGPoint(x: rect.minX, y: rect.maxY), 1.0, -1.0),
        ] {
            path.move(to: CGPoint(x: corner.x, y: corner.y + dy * (r + arm)))
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * r))
            path.addQuadCurve(to: CGPoint(x: corner.x + dx * r, y: corner.y), control: corner)
            path.addLine(to: CGPoint(x: corner.x + dx * (r + arm), y: corner.y))
        }
        return path
    }
}

/// Back camera preview that reports QR codes. Black when there's no camera (simulator) or access is denied.
private struct CameraPreview: UIViewRepresentable {
    let torchOn: Bool
    @Binding var hasTorch: Bool
    @Binding var denied: Bool
    let onCode: (String) -> Void

    final class Coordinator {
        var permission: Task<Void, Never>?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.onCode = onCode
        context.coordinator.permission = Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else { denied = true; return }
            guard !Task.isCancelled else { return }  // dismissed while the prompt was up
            hasTorch = view.start()
        }
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.onCode = onCode
        view.setTorch(torchOn)
    }

    static func dismantleUIView(_ view: PreviewView, coordinator: Coordinator) {
        coordinator.permission?.cancel()
        view.stop()
    }

    final class PreviewView: UIView, AVCaptureMetadataOutputObjectsDelegate {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        private let session = AVCaptureSession()
        private var device: AVCaptureDevice?
        /// Serial, so a stop requested while the camera is still starting runs after it.
        private let sessionQueue = DispatchQueue(label: "dev.ondori.Digues.camera", qos: .userInitiated)
        var onCode: ((String) -> Void)?

        /// Returns whether the camera has a torch.
        func start() -> Bool {
            guard let device = AVCaptureDevice.default(for: .video) else { return false }
            self.device = device
            let preview = layer as! AVCaptureVideoPreviewLayer  // layerClass above
            preview.session = session
            preview.videoGravity = .resizeAspectFill
            let session = session
            sessionQueue.async { [self] in
                guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
                session.beginConfiguration()
                session.addInput(input)
                let output = AVCaptureMetadataOutput()
                if session.canAddOutput(output) {
                    session.addOutput(output)
                    output.setMetadataObjectsDelegate(self, queue: .main)
                    output.metadataObjectTypes = [.qr]
                }
                session.commitConfiguration()
                session.startRunning()
            }
            return device.hasTorch
        }

        func stop() {
            let session = session
            sessionQueue.async { session.stopRunning() }
        }

        func setTorch(_ on: Bool) {
            guard let device, device.hasTorch, (device.torchMode == .on) != on,
                (try? device.lockForConfiguration()) != nil
            else { return }
            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()
        }

        nonisolated func metadataOutput(
            _ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard let code = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
            MainActor.assumeIsolated { onCode?(code) }
        }
    }
}
