@preconcurrency import AVFoundation
import AppKit

/// Owns the temporary recording until the attachment has finished staging or the user cancels.
final class CapturedMovie: Sendable {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("Digues-camera-\(UUID()).mov")

    deinit {
        let url = url
        Task { await Self.remove(url) }
    }

    @concurrent private static func remove(_ url: URL) async { try? FileManager.default.removeItem(at: url) }
}

@MainActor
final class ChatCameraSheet: NSPanel {
    private let camera = ChatCameraSession()
    private let mode = NSSegmentedControl(
        labels: [String(localized: "Photo"), String(localized: "Video")], trackingMode: .selectOne, target: nil, action: nil)
    private let shutter = NSButton()
    private let status = NSTextField(wrappingLabelWithString: "")
    private var permission: Task<Void, Never>?
    private var closed = false
    private var recording = false
    private(set) var source: ChatAttachmentSource?

    /// `photoOnly` hides the photo/video switch, for a group photo.
    init(photoOnly: Bool = false) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 390), styleMask: [.titled], backing: .buffered, defer: false)
        title = photoOnly ? String(localized: "Take Photo") : String(localized: "Take Photo or Video")
        mode.isHidden = photoOnly
        let root = NSView(frame: NSRect(origin: .zero, size: frame.size))
        contentView = root
        let image = NSView()
        image.wantsLayer = true
        image.layer?.backgroundColor = NSColor.black.cgColor
        let preview = AVCaptureVideoPreviewLayer(session: camera.session)
        preview.videoGravity = .resizeAspectFill
        image.layer?.addSublayer(preview)
        preview.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(cancelCapture))
        cancel.keyEquivalent = "\u{1b}"
        mode.selectedSegment = 0
        mode.target = self
        mode.action = #selector(updateLabel)
        shutter.bezelStyle = .push
        shutter.target = self
        shutter.action = #selector(capture)
        shutter.keyEquivalent = "\r"
        shutter.isEnabled = false
        updateLabel()
        let controls = NSStackView(views: [cancel, NSView(), mode, NSView(), shutter])
        controls.distribution = .equalSpacing
        status.textColor = .white
        status.alignment = .center
        for child in [image, controls, status] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(child)
        }
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            image.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            image.topAnchor.constraint(equalTo: root.topAnchor),
            image.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -12),
            status.centerYAnchor.constraint(equalTo: image.centerYAnchor),
            status.centerXAnchor.constraint(equalTo: image.centerXAnchor),
            status.widthAnchor.constraint(lessThanOrEqualTo: image.widthAnchor, constant: -40),
            controls.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            controls.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            controls.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
        ])
        root.layoutSubtreeIfNeeded()
        preview.frame = image.bounds
        camera.onReady = { [weak self] ready in
            guard let self, !closed else { return }
            shutter.isEnabled = ready
            if !ready { status.stringValue = String(localized: "No camera available.") }
        }
        camera.onRecording = { [weak self] hasAudio in
            guard let self, !closed else { return }
            status.stringValue = hasAudio ? "" : String(localized: "Muted")
            recording = true
            shutter.isEnabled = true
            updateLabel()
        }
        camera.onResult = { [weak self] result in
            guard let self, !closed else { return }
            switch result {
            case .success(let value):
                source = value
                finish(.OK)
            case .failure(let error):
                status.stringValue = error.localizedDescription
                mode.isEnabled = true
                shutter.isEnabled = true
                recording = false
                updateLabel()
            }
        }
        guard AVCaptureDevice.default(for: .video) != nil else {
            status.stringValue = String(localized: "No camera available.")
            return
        }
        showWaiting(for: .video)
        permission = Task { [weak self] in
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard let self, !Task.isCancelled, !closed else { return }
            if allowed {
                status.stringValue = ""
                camera.start()
            } else {
                status.stringValue = String(
                    localized: "Digues has no access to the camera. Allow it in System Settings → Privacy & Security → Camera.")
            }
        }
    }

    @objc private func updateLabel() {
        shutter.title =
            mode.selectedSegment == 0
            ? String(localized: "Take Photo") : recording ? String(localized: "Stop") : String(localized: "Record Video")
    }

    @objc private func capture() {
        mode.isEnabled = false
        shutter.isEnabled = false
        status.stringValue = ""
        if recording {
            camera.stopRecording()
        } else if mode.selectedSegment == 0 {
            camera.takePhoto()
        } else {
            showWaiting(for: .audio)
            permission = Task { [weak self] in
                let microphone = await AVCaptureDevice.requestAccess(for: .audio)
                guard let self, !Task.isCancelled, !closed else { return }
                camera.startRecording(audio: microphone)
            }
        }
    }

    /// The system prompt can open behind other windows.
    private func showWaiting(for media: AVMediaType) {
        if AVCaptureDevice.authorizationStatus(for: media) == .notDetermined {
            status.stringValue = String(localized: "Waiting for permission…")
        }
    }

    @objc func cancelCapture() { finish(.cancel) }

    private func finish(_ response: NSApplication.ModalResponse) {
        guard !closed else { return }
        closed = true
        permission?.cancel()
        camera.shutdown()
        sheetParent?.endSheet(self, returnCode: response)
    }
}

/// All capture inputs, outputs, and session operations are confined to the queue.
private final class ChatCameraSession: NSObject, AVCapturePhotoCaptureDelegate, AVCaptureFileOutputRecordingDelegate,
    @unchecked Sendable
{
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "dev.ondori.Digues.chat-camera")
    private let photo = AVCapturePhotoOutput()
    private let movie = AVCaptureMovieFileOutput()
    private var file: CapturedMovie?
    private var photoResult: Result<ChatAttachmentSource, any Error>?
    @MainActor var onReady: ((Bool) -> Void)?
    @MainActor var onRecording: ((Bool) -> Void)?
    @MainActor var onResult: ((Result<ChatAttachmentSource, any Error>) -> Void)?

    func start() {
        queue.async { [self] in
            session.beginConfiguration()
            guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device),
                session.canAddInput(input)
            else {
                session.commitConfiguration()
                Task { @MainActor in onReady?(false) }
                return
            }
            session.addInput(input)
            guard session.canAddOutput(photo) else {
                session.commitConfiguration()
                Task { @MainActor in onReady?(false) }
                return
            }
            session.addOutput(photo)
            session.commitConfiguration()
            session.startRunning()
            let ready = session.isRunning
            Task { @MainActor in onReady?(ready) }
        }
    }

    private func selectOutput(_ output: AVCaptureOutput) -> Bool {
        if !session.outputs.contains(output) {
            session.beginConfiguration()
            for previous in session.outputs { session.removeOutput(previous) }
            if session.canAddOutput(output) { session.addOutput(output) }
            session.commitConfiguration()
        }
        return output.connection(with: .video)?.isActive == true
    }

    func takePhoto() {
        queue.async { [self] in
            guard session.isRunning, selectOutput(photo) else { fail(); return }
            photo.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }

    func startRecording(audio: Bool) {
        queue.async { [self] in
            guard session.isRunning, selectOutput(movie) else { fail(); return }
            if audio, movie.connection(with: .audio) == nil, let mic = AVCaptureDevice.default(for: .audio),
                let input = try? AVCaptureDeviceInput(device: mic), session.canAddInput(input)
            {
                session.beginConfiguration()
                session.addInput(input)
                session.commitConfiguration()
            }
            let recording = CapturedMovie()
            file = recording
            movie.startRecording(to: recording.url, recordingDelegate: self)
        }
    }

    func stopRecording() { queue.async { [self] in if movie.isRecording { movie.stopRecording() } } }
    func shutdown() {
        queue.async { [self] in
            if movie.isRecording { movie.stopRecording() }
            if session.isRunning { session.stopRunning() }
        }
    }

    private func fail() {
        Task { @MainActor in onResult?(.failure(OnboardingError(String(localized: "No camera available.")))) }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        let result: Result<ChatAttachmentSource, any Error>
        if let data = photo.fileDataRepresentation(), error == nil {
            result = .success(.image(data, extension: "jpg"))
        } else {
            result = .failure(error ?? CocoaError(.fileReadCorruptFile))
        }
        queue.async { [self] in photoResult = result }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: (any Error)?
    ) {
        queue.async { [self] in
            let result =
                error.map { Result<ChatAttachmentSource, any Error>.failure($0) } ?? photoResult
                ?? .failure(CocoaError(.fileReadCorruptFile))
            photoResult = nil
            Task { @MainActor in onResult?(result) }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        let hasAudio = connections.contains { $0.inputPorts.contains { $0.mediaType == .audio } }
        Task { @MainActor in onRecording?(hasAudio) }
    }

    func fileOutput(
        _ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection],
        error: (any Error)?
    ) {
        queue.async { [self] in
            guard let recording = file, recording.url == outputFileURL else { return }
            file = nil
            let result: Result<ChatAttachmentSource, any Error>
            if let error, (error as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool != true {
                result = .failure(error)
            } else {
                result = .success(.capturedMovie(recording))
            }
            Task { @MainActor in onResult?(result) }
        }
    }
}
