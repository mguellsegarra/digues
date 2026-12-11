import AppKit
import CoreAudio
@preconcurrency import WebRTC

@MainActor
final class CallWindowController: NSWindowController, NSWindowDelegate {
    private let call: Call
    private weak var manager: CallManager?
    private let remote = CallVideoView()
    private let local = CallVideoView()
    private let avatar = AvatarView()
    private let identity = NSStackView()
    private let status = NSTextField(labelWithString: "")
    private let controls = NSStackView()
    private lazy var mute = CallControl(String(localized: "Mute"), "mic.fill", self, #selector(toggleMute))
    private lazy var camera = CallControl(String(localized: "Camera"), "video.fill", self, #selector(toggleCamera))
    private lazy var speaker = CallControl(String(localized: "Speaker"), "speaker.wave.2.fill", self, #selector(chooseSpeaker))
    private lazy var hangUp = CallControl(String(localized: "End"), "phone.down.fill", self, #selector(end), color: .systemRed)
    private lazy var decline = CallControl(
        String(localized: "Decline"), "phone.down.fill", self, #selector(end), color: .systemRed)
    private lazy var accept = CallControl(
        String(localized: "Accept"), call.hasVideo ? "video.fill" : "phone.fill", self, #selector(answer), color: .systemGreen)
    private var loop: ObservationLoop?
    private var clock: Task<Void, Never>?

    init(manager: CallManager, call: Call) {
        self.manager = manager
        self.call = call
        let window = DiguesWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 420),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = call.hasVideo ? String(localized: "Video call") : String(localized: "Audio call")
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = NSSize(width: 380, height: 340)
        window.backgroundColor = NSColor(white: 0.095, alpha: 1)
        window.delegate = self
        window.center()
        guard let root = window.contentView else { return }
        let name = NSTextField(labelWithString: call.name)
        name.font = MacTypography.welcomeTitle
        name.lineBreakMode = .byTruncatingTail
        name.alignment = .center
        status.font = MacTypography.body
        status.textColor = .secondaryLabelColor
        avatar.showProfile(id: call.chatId, name: call.name, coreColor: call.color, picture: call.avatarPath)
        identity.orientation = .vertical
        identity.alignment = .centerX
        identity.spacing = 6
        for view in [avatar, name, status] { identity.addArrangedSubview(view) }
        identity.setCustomSpacing(14, after: avatar)
        if let profile = call.profile {
            let label = NSTextField(labelWithString: profile)
            label.lineBreakMode = .byTruncatingTail
            label.textColor = .secondaryLabelColor
            identity.addArrangedSubview(label)
        }
        local.wantsLayer = true
        local.layer?.cornerRadius = 12
        local.layer?.masksToBounds = true
        controls.spacing = 12
        controls.alignment = .centerY
        for control in [mute, camera, speaker, hangUp, decline, accept] { controls.addArrangedSubview(control) }
        for view in [remote, identity, local, controls] {
            root.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            remote.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            remote.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            remote.topAnchor.constraint(equalTo: root.topAnchor), remote.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            local.topAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            local.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            local.widthAnchor.constraint(equalToConstant: 128), local.heightAnchor.constraint(equalToConstant: 96),
            avatar.widthAnchor.constraint(equalToConstant: 88), avatar.heightAnchor.constraint(equalTo: avatar.widthAnchor),
            identity.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            identity.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: -36),
            identity.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -32),
            controls.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            controls.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -24),
        ])
        loop = ObservationLoop { [weak self] in self?.update() }
    }

    required init?(coder: NSCoder) { nil }

    private func update() {
        let connection = call.connection
        let track = call.phase == .active && connection?.remoteVideoEnabled == true ? connection?.remoteVideo : nil
        remote.show(track)
        local.show(connection?.isCameraOn == true ? connection?.localVideo : nil, mirrored: true)
        identity.isHidden = track != nil
        window?.title =
            track != nil ? call.name : call.hasVideo ? String(localized: "Video call") : String(localized: "Audio call")
        status.stringValue = call.statusText
        if call.phase == .active, clock == nil {
            clock = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    self?.status.stringValue = self?.call.statusText ?? ""
                }
            }
        }
        let ringing = call.direction == .incoming && call.phase == .ringing
        for control in [accept, decline] { control.isHidden = !ringing }
        for control in [speaker, camera, mute, hangUp] { control.isHidden = ringing }
        let micOn = connection?.isMicrophoneOn ?? true
        mute.update(symbol: micOn ? "mic.fill" : "mic.slash.fill", selected: !micOn, enabled: connection != nil)
        let cameraOn = connection?.isCameraOn == true
        camera.update(symbol: cameraOn ? "video.fill" : "video.slash.fill", selected: cameraOn, enabled: connection != nil)
    }

    func dismiss() {
        loop?.cancel()
        clock?.cancel()
        remote.show(nil)
        local.show(nil)
        window?.delegate = nil
        close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        manager?.end()
        return false
    }

    @objc private func end() { manager?.end() }
    @objc private func answer() { manager?.answer() }
    @objc private func toggleMute() {
        if let connection = call.connection { connection.setMicrophone(!connection.isMicrophoneOn) }
    }
    @objc private func toggleCamera() { manager?.toggleCamera() }

    func showMediaError(_ description: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = description
        alert.beginSheetModal(for: window)
    }

    @objc private func chooseSpeaker() {
        let system = AudioHardwareSystem.shared
        do {
            let current = try system.defaultOutputDevice?.id
            let menu = NSMenu()
            menu.addItem(.sectionHeader(title: String(localized: "System sound output")))
            for device in try system.devices where (try? device.canBeDefaultOutputDevice) == true {
                guard let name = try? device.name else { continue }
                let item = menu.addItem(withTitle: name, action: #selector(selectSpeaker(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = device
                item.state = device.id == current ? .on : .off
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: speaker.bounds.maxY), in: speaker)
        } catch { showMediaError(error.localizedDescription) }
    }

    @objc private func selectSpeaker(_ item: NSMenuItem) {
        guard let device = item.representedObject as? AudioHardwareDevice else { return }
        do { try AudioHardwareSystem.shared.setDefaultOutputDevice(device) } catch {
            showMediaError(error.localizedDescription)
        }
    }
}

@MainActor
private final class CallVideoView: NSView {
    private var renderer: RTCMTLNSVideoView?
    private var track: RTCVideoTrack?

    func show(_ next: RTCVideoTrack?, mirrored: Bool = false) {
        isHidden = next == nil
        guard track !== next else { return }
        if let renderer { track?.remove(renderer) }
        track = next
        guard let next else { renderer?.removeFromSuperview(); renderer = nil; return }
        let view = renderer ?? RTCMTLNSVideoView(frame: bounds)
        if renderer == nil {
            view.autoresizingMask = [.width, .height]
            addSubview(view)
            view.wantsLayer = true
            if mirrored, let layer = view.layer {
                layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
                layer.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
            }
            renderer = view
        }
        next.add(view)
    }
}

@MainActor
private final class CallControl: NSStackView {
    private let button: NSButton
    private let label: NSTextField

    init(_ title: String, _ symbol: String, _ target: AnyObject, _ action: Selector, color: NSColor? = nil) {
        button = CallIconButton(
            image: NSImage(systemSymbolName: symbol, accessibilityDescription: title) ?? NSImage(),
            target: target, action: action)
        label = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .centerX
        spacing = 6
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 22
        button.layer?.backgroundColor = (color ?? NSColor(white: 0.24, alpha: 1)).cgColor
        button.contentTintColor = .white
        button.symbolConfiguration = .init(pointSize: 18, weight: .medium)
        button.setAccessibilityLabel(title)
        button.toolTip = title
        label.font = MacTypography.chatListDate
        label.alignment = .center
        addArrangedSubview(button)
        addArrangedSubview(label)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 44), button.heightAnchor.constraint(equalTo: button.widthAnchor),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 60),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func update(symbol: String, selected: Bool, enabled: Bool) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label.stringValue)
        button.isEnabled = enabled
        button.setAccessibilityValue(selected ? 1 : 0)
        button.layer?.backgroundColor = NSColor(white: selected ? 0.9 : 0.24, alpha: 1).cgColor
        button.contentTintColor = selected ? .black : .white
    }
}

private final class CallIconButton: NSButton {
    // NSButton otherwise adds image-specific insets to its alignment rect.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
}
