@preconcurrency import AVFoundation
import AppKit
import Vision

/// Camera sheet that reads one QR code and hands its text back.
@MainActor
final class QRScannerViewController: NSViewController {
    private let onCode: @MainActor (String) -> Void
    private let camera = CameraSession()
    private let status = NSTextField(wrappingLabelWithString: "")
    private var permissionTask: Task<Void, Never>?
    private var delivered = false
    private let preview = AVCaptureVideoPreviewLayer()

    init(onCode: @escaping @MainActor (String) -> Void) {
        self.onCode = onCode
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 400))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        preview.session = camera.session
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
        camera.onRunning = { [weak self] in
            // A mirrored preview shows the code reversed and makes people move the phone the wrong way.
            guard let connection = self?.preview.connection, connection.isVideoMirroringSupported else { return }
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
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
/// Vision reads the frames because Mac cameras may not offer QR metadata output.
private final class CameraSession: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "dev.ondori.Digues.camera")
    private let frames = DispatchQueue(label: "dev.ondori.Digues.camera.frames")
    @MainActor var onCode: ((String) -> Void)?
    /// Called once the session runs, when the preview has its connection.
    @MainActor var onRunning: (() -> Void)?

    /// False when there is no camera to read from.
    @MainActor func start() -> Bool {
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device)
        else { return false }
        queue.async { [self] in
            session.beginConfiguration()
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            if session.canAddInput(input), session.canAddOutput(output) {
                session.addInput(input)
                session.addOutput(output)
                output.setSampleBufferDelegate(self, queue: frames)
            }
            session.commitConfiguration()
            session.startRunning()
            DispatchQueue.main.async { [self] in MainActor.assumeIsolated { onRunning?() } }
        }
        return true
    }

    @MainActor func stop() {
        queue.async { [self] in session.stopRunning() }
    }

    nonisolated func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        // A frame Vision can't read is skipped; the next one is tried.
        try? VNImageRequestHandler(cmSampleBuffer: sampleBuffer, orientation: .up).perform([request])
        guard let code = request.results?.lazy.compactMap(\.payloadStringValue).first else { return }
        DispatchQueue.main.async { [self] in MainActor.assumeIsolated { onCode?(code) } }
    }
}
