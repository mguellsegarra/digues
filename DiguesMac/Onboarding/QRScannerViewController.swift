@preconcurrency import AVFoundation
import AppKit

/// Camera sheet that reads one QR code and hands its text back.
@MainActor
final class QRScannerViewController: NSViewController {
    private let onCode: @MainActor (String) -> Void
    private let camera = CameraSession()
    private let status = NSTextField(wrappingLabelWithString: "")
    private var permissionTask: Task<Void, Never>?
    private var delivered = false

    init(onCode: @escaping @MainActor (String) -> Void) {
        self.onCode = onCode
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 400))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        let preview = AVCaptureVideoPreviewLayer(session: camera.session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.bounds
        preview.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.addSublayer(preview)

        status.font = MacTypography.body
        status.textColor = .white
        status.alignment = .center
        status.stringValue = String(localized: "Point the camera at the QR code on your other device.")
        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(close))
        cancel.keyEquivalent = "\u{1b}"
        for subview in [status, cancel] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            status.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            status.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            status.bottomAnchor.constraint(equalTo: cancel.topAnchor, constant: -12),
            cancel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            cancel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
        ])
        self.view = view
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        camera.onCode = { [weak self] code in self?.deliver(code) }
        permissionTask = Task { [weak self] in
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard let self, !Task.isCancelled else { return }
            if allowed && camera.start() { return }
            status.stringValue =
                allowed
                ? String(localized: "No camera available.")
                : String(
                    localized: "Digues has no access to the camera. Allow it in System Settings → Privacy & Security → Camera.")
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        permissionTask?.cancel()
        camera.stop()
    }

    private func deliver(_ code: String) {
        guard !delivered else { return }
        delivered = true
        onCode(code)
        close()
    }

    @objc private func close() { presentingViewController?.dismiss(self) }
}

/// The capture session, configured, started and stopped on its own serial queue.
private final class CameraSession: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "dev.ondori.Digues.camera")
    @MainActor var onCode: ((String) -> Void)?

    /// False when there is no camera to read from.
    @MainActor func start() -> Bool {
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device)
        else { return false }
        queue.async { [self] in
            session.beginConfiguration()
            let output = AVCaptureMetadataOutput()
            if session.canAddInput(input), session.canAddOutput(output) {
                session.addInput(input)
                session.addOutput(output)
                output.setMetadataObjectsDelegate(self, queue: .main)
                if output.availableMetadataObjectTypes.contains(.qr) { output.metadataObjectTypes = [.qr] }
            }
            session.commitConfiguration()
            session.startRunning()
        }
        return true
    }

    @MainActor func stop() {
        queue.async { [self] in session.stopRunning() }
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection
    ) {
        let code = metadataObjects.lazy.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }.first
        guard let code else { return }
        MainActor.assumeIsolated { onCode?(code) }
    }
}
