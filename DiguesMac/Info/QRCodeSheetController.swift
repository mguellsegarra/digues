import AppKit
import Chatmail
import UniformTypeIdentifiers

/// Sheet showing a QR code for a profile invite, a group/channel invite, or linking a second device.
@MainActor
final class QRCodeSheetController: NSViewController {
    enum Mode {
        case profileInvite(onScan: (() -> Void)?)
        case chatInvite(chatId: Int, chatName: String)
        case linkDevice(AppModel)
    }

    private enum State: Equatable {
        case loading
        case code(String)
        case finished
        case failed(String)

        var code: String? { if case .code(let value) = self { value } else { nil } }
    }

    private let client: any CoreClient
    private let accountId: Int
    private let embedded: Bool
    private let mode: Mode
    private var state: State = .loading
    private var offeringBackup = false
    private var loadTask: Task<Void, Never>?
    private var copyFeedbackTask: Task<Void, Never>?

    private let titleLabel = NSTextField(labelWithString: "")
    private let qrCard = NSView()
    private let qrLayer = CALayer()
    private let badgeBox = NSView()
    private let badgeImageView = NSImageView()
    private let spinner = NSProgressIndicator()
    private let statusIcon = NSImageView()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    /// The Touch ID or password prompt can open behind other windows.
    private let waitingLabel = NSTextField(labelWithString: String(localized: "Waiting for permission…"))
    private let footerLabel = NSTextField(wrappingLabelWithString: "")
    /// The other code's footer, invisible, so switching codes never resizes the sheet.
    private let footerTwin = NSTextField(wrappingLabelWithString: "")
    private let footerBox = NSView()
    /// Swaps the Digues link for core's own, which Delta Chat's scanner and Android read directly.
    private let formatControl = NSSegmentedControl(
        labels: ["Digues", "Delta Chat"], trackingMode: .selectOne, target: nil, action: nil)
    private var badge: QRBadge = .digues
    private let copyButton = NSButton()
    private let saveButton = NSButton()
    private let scanButton = NSButton()
    private let doneButton = NSButton()
    /// In Settings the page is reached by arrow keys and restored after a profile switch: the owner prompt waits for this.
    private let startButton = NSButton()
    private var waitsForStart: Bool

    init(client: any CoreClient, accountId: Int, mode: Mode, embedded: Bool = false) {
        self.client = client
        self.accountId = accountId
        self.mode = mode
        self.embedded = embedded
        if case .linkDevice = mode { waitsForStart = embedded } else { waitsForStart = false }
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 380, height: 480)
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit {
        loadTask?.cancel()
        copyFeedbackTask?.cancel()
    }

    override func loadView() {
        let root = embedded ? NSView() : SheetBackgroundView()
        root.frame.size = preferredContentSize

        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.alignment = .center
        titleLabel.stringValue = pageTitle
        titleLabel.isHidden = embedded

        qrCard.wantsLayer = true
        qrCard.layer?.backgroundColor = NSColor.white.cgColor
        qrCard.layer?.cornerRadius = 14
        qrCard.layer?.borderColor = NSColor.separatorColor.cgColor
        qrCard.layer?.borderWidth = 1

        qrLayer.magnificationFilter = .nearest
        qrLayer.minificationFilter = .nearest
        qrLayer.contentsGravity = .resizeAspect
        qrCard.layer?.addSublayer(qrLayer)

        badgeBox.wantsLayer = true
        badgeBox.layer?.backgroundColor = NSColor.white.cgColor
        badgeBox.layer?.cornerRadius = 12
        badgeBox.layer?.cornerCurve = .continuous
        badgeBox.isHidden = true
        badgeBox.translatesAutoresizingMaskIntoConstraints = false

        badgeImageView.imageScaling = .scaleProportionallyUpOrDown
        badgeImageView.wantsLayer = true
        badgeImageView.layer?.masksToBounds = true
        badgeImageView.layer?.cornerCurve = .continuous
        badgeImageView.setAccessibilityElement(false)
        badgeImageView.translatesAutoresizingMaskIntoConstraints = false
        badgeBox.addSubview(badgeImageView)

        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isDisplayedWhenStopped = false

        statusIcon.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)
        statusIcon.symbolConfiguration = .init(pointSize: 56, weight: .regular)
        statusIcon.contentTintColor = .systemGreen
        statusIcon.isHidden = true

        errorLabel.font = MacTypography.body
        errorLabel.textColor = .systemRed
        errorLabel.alignment = .center
        errorLabel.isHidden = true

        waitingLabel.font = .systemFont(ofSize: 12)
        waitingLabel.textColor = .secondaryLabelColor
        waitingLabel.alignment = .center
        waitingLabel.isHidden = true

        startButton.title = String(localized: "Link Device")
        startButton.bezelStyle = .push
        startButton.keyEquivalent = "\r"
        startButton.target = self
        startButton.action = #selector(startTapped)
        for child in [badgeBox, spinner, statusIcon, errorLabel, waitingLabel, startButton] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            qrCard.addSubview(child)
        }
        NSLayoutConstraint.activate([
            badgeBox.centerXAnchor.constraint(equalTo: qrCard.centerXAnchor),
            badgeBox.centerYAnchor.constraint(equalTo: qrCard.centerYAnchor),
            badgeBox.widthAnchor.constraint(equalToConstant: 44),
            badgeBox.heightAnchor.constraint(equalToConstant: 44),
            badgeImageView.centerXAnchor.constraint(equalTo: badgeBox.centerXAnchor),
            badgeImageView.centerYAnchor.constraint(equalTo: badgeBox.centerYAnchor),
            badgeImageView.widthAnchor.constraint(equalToConstant: 36),
            badgeImageView.heightAnchor.constraint(equalToConstant: 36),
            spinner.centerXAnchor.constraint(equalTo: qrCard.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: qrCard.centerYAnchor),
            startButton.centerXAnchor.constraint(equalTo: qrCard.centerXAnchor),
            startButton.centerYAnchor.constraint(equalTo: qrCard.centerYAnchor),
            statusIcon.centerXAnchor.constraint(equalTo: qrCard.centerXAnchor),
            statusIcon.centerYAnchor.constraint(equalTo: qrCard.centerYAnchor),
            errorLabel.centerYAnchor.constraint(equalTo: qrCard.centerYAnchor),
            waitingLabel.centerXAnchor.constraint(equalTo: qrCard.centerXAnchor),
            waitingLabel.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 10),
            errorLabel.leadingAnchor.constraint(equalTo: qrCard.leadingAnchor, constant: 16),
            errorLabel.trailingAnchor.constraint(equalTo: qrCard.trailingAnchor, constant: -16),
        ])

        footerLabel.font = .systemFont(ofSize: 12)
        footerLabel.textColor = .secondaryLabelColor
        footerLabel.alignment = .center
        footerTwin.font = footerLabel.font
        footerTwin.alphaValue = 0
        footerTwin.setAccessibilityElement(false)
        for label in [footerLabel, footerTwin] {
            label.translatesAutoresizingMaskIntoConstraints = false
            footerBox.addSubview(label)
            NSLayoutConstraint.activate([
                label.topAnchor.constraint(equalTo: footerBox.topAnchor),
                label.leadingAnchor.constraint(equalTo: footerBox.leadingAnchor),
                label.trailingAnchor.constraint(equalTo: footerBox.trailingAnchor),
                label.bottomAnchor.constraint(lessThanOrEqualTo: footerBox.bottomAnchor),
            ])
        }
        let hug = footerBox.heightAnchor.constraint(equalToConstant: 0)
        hug.priority = .defaultLow
        hug.isActive = true

        formatControl.selectedSegment = 0
        formatControl.segmentDistribution = .fillEqually
        formatControl.setImage(Self.segmentIcon(for: .digues), forSegment: 0)
        formatControl.setImage(Self.segmentIcon(for: .deltaChat), forSegment: 1)
        formatControl.setImageScaling(.scaleProportionallyDown, forSegment: 0)
        formatControl.setImageScaling(.scaleProportionallyDown, forSegment: 1)
        formatControl.target = self
        formatControl.action = #selector(formatChanged)
        formatControl.setAccessibilityLabel(String(localized: "QR code format"))
        if case .linkDevice = mode { formatControl.isHidden = true }

        copyButton.title = String(localized: "Copy Code")
        copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        copyButton.imagePosition = .imageLeading
        copyButton.bezelStyle = .push
        copyButton.target = self
        copyButton.action = #selector(copyCode)

        saveButton.title = String(localized: "Save Image…")
        saveButton.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: nil)
        saveButton.imagePosition = .imageLeading
        saveButton.bezelStyle = .push
        saveButton.target = self
        saveButton.action = #selector(saveQRImage)
        // A saved picture of the link code would unlock the profile for as long as it is kept.
        if case .linkDevice = mode { saveButton.isHidden = true }

        scanButton.title = String(localized: "Scan QR Code…")
        scanButton.image = NSImage(systemSymbolName: "qrcode.viewfinder", accessibilityDescription: nil)
        scanButton.imagePosition = .imageLeading
        scanButton.bezelStyle = .push
        scanButton.target = self
        scanButton.action = #selector(scanTapped)
        if case .profileInvite(let onScan) = mode, onScan != nil {
            scanButton.isHidden = false
        } else {
            scanButton.isHidden = true
        }

        doneButton.isHidden = embedded
        doneButton.title = String(localized: "Done")
        doneButton.bezelStyle = .push
        doneButton.keyEquivalent = "\u{1b}"
        doneButton.target = self
        doneButton.action = #selector(closeSheet)

        let actionRow = NSStackView(views: [copyButton, saveButton])
        actionRow.orientation = .horizontal
        actionRow.distribution = .fillEqually
        actionRow.spacing = 8

        let stack = NSStackView(views: [titleLabel, formatControl, qrCard, footerBox, actionRow, scanButton, doneButton])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            formatControl.widthAnchor.constraint(equalTo: qrCard.widthAnchor),
            qrCard.widthAnchor.constraint(equalToConstant: 240),
            qrCard.heightAnchor.constraint(equalToConstant: 240),
            footerBox.widthAnchor.constraint(equalTo: stack.widthAnchor),
            actionRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scanButton.widthAnchor.constraint(equalTo: stack.widthAnchor),
            doneButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 88),
        ])

        if !embedded { stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20).isActive = true }
        view = root
        applyState()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        qrLayer.frame = qrCard.bounds.insetBy(dx: 16, dy: 16)
        CATransaction.commit()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if !waitsForStart { startLoading() }
    }

    @objc private func startTapped() {
        waitsForStart = false
        startLoading()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        loadTask?.cancel()
        if offeringBackup {
            offeringBackup = false
            let client = client
            let accountId = accountId
            Task { _ = try? await client.request("stop_ongoing_process", [accountId], as: String?.self) }
        }
    }

    var pageTitle: String {
        switch mode {
        case .profileInvite: String(localized: "Invite QR")
        case .chatInvite(_, let name): String(localized: "Invite to \(name)")
        case .linkDevice: String(localized: "Link a Device")
        }
    }

    private func startLoading() {
        loadTask?.cancel()
        state = .loading
        applyState()
        loadTask = Task { [weak self] in
            guard let self else { return }
            switch mode {
            case .profileInvite:
                do {
                    let code = try await client.getChatSecurejoinQRCode(accountId: accountId, chatId: nil)
                    guard !Task.isCancelled else { return }
                    state = .code(code)
                } catch {
                    guard !Task.isCancelled else { return }
                    state = .failed(error.localizedDescription)
                }
                applyState()
            case .chatInvite(let chatId, _):
                do {
                    let code = try await client.getChatSecurejoinQRCode(accountId: accountId, chatId: chatId)
                    guard !Task.isCancelled else { return }
                    state = .code(code)
                } catch {
                    guard !Task.isCancelled else { return }
                    state = .failed(error.localizedDescription)
                }
                applyState()
            case .linkDevice(let model):
                do {
                    try await confirmOwner()
                    try Task.checkCancellation()
                    try await model.withDeviceLink(accountId: accountId) { try await self.offerBackup() }
                } catch {
                    guard !Task.isCancelled else { return }
                    state = .failed(error.localizedDescription)
                    applyState()
                }
            }
        }
    }

    private func confirmOwner() async throws {
        waitingLabel.isHidden = false
        defer { waitingLabel.isHidden = true }
        try await DeviceOwner.confirm(String(localized: "Link a new device to this profile"))
    }

    private func offerBackup() async throws {
        offeringBackup = true
        defer { offeringBackup = false }
        // The provider blocks until the other device has received its backup.
        async let qr: Void = readBackupCode()
        // provide_backup also returns normally when the transfer failed or was dropped; only a successful one
        // stamps this key.
        let before = try await client.request("get_config", [accountId, "backup_transfer_timestamp"], as: String?.self)
        _ = try await client.request("provide_backup", [accountId], as: String?.self)
        let after = try await client.request("get_config", [accountId, "backup_transfer_timestamp"], as: String?.self)
        try Task.checkCancellation()
        state =
            after != nil && after != before
            ? .finished
            : .failed(
                String(
                    localized:
                        "The transfer didn't finish. Try again and keep this screen open until you see the green checkmark."))
        applyState()
        await qr
    }

    private func readBackupCode() async {
        do {
            let code = try await client.request("get_backup_qr", [accountId], as: String.self)
            guard !Task.isCancelled, state == .loading else { return }
            state = .code(code)
        } catch {
            guard !Task.isCancelled, state == .loading else { return }
            state = .failed(error.localizedDescription)
        }
        applyState()
    }

    private var inviteBadge: QRBadge? {
        if case .linkDevice = mode { return nil }
        return badge
    }

    private func applyState() {
        let activeBadge = inviteBadge
        switch state {
        case .loading:
            if waitsForStart { spinner.stopAnimation(nil) } else { spinner.startAnimation(nil) }
            qrLayer.contents = nil
            badgeBox.isHidden = true
            statusIcon.isHidden = true
            errorLabel.isHidden = true
        case .code(let code):
            spinner.stopAnimation(nil)
            qrLayer.contents = QRImage.renderCGImage(shownCode(code), highErrorCorrection: activeBadge != nil)
            if let activeBadge {
                badgeImageView.image = NSImage(named: activeBadge.assetName)
                badgeImageView.layer?.cornerRadius = activeBadge.clipsToIconShape ? 8 : 0
                badgeBox.isHidden = false
            } else {
                badgeBox.isHidden = true
            }
            statusIcon.isHidden = true
            errorLabel.isHidden = true
        case .finished:
            spinner.stopAnimation(nil)
            qrLayer.contents = nil
            badgeBox.isHidden = true
            statusIcon.isHidden = false
            errorLabel.isHidden = true
        case .failed(let message):
            spinner.stopAnimation(nil)
            qrLayer.contents = nil
            badgeBox.isHidden = true
            statusIcon.isHidden = true
            errorLabel.stringValue = message
            errorLabel.isHidden = false
        }
        startButton.isHidden = !waitsForStart
        let hasCode = state.code != nil
        copyButton.isEnabled = hasCode
        saveButton.isEnabled = hasCode
        formatControl.isEnabled = hasCode
        footerLabel.stringValue = footerText(badge: badge)
        footerTwin.stringValue = footerText(badge: badge == .digues ? .deltaChat : .digues)
    }

    /// The link device code is never rewritten; invites show the Digues link unless Delta Chat is selected.
    private func shownCode(_ code: String) -> String {
        if case .linkDevice = mode { return code }
        return badge == .deltaChat ? code : DeepLink.shareable(code)
    }

    @objc private func formatChanged() {
        badge = formatControl.selectedSegment == 1 ? .deltaChat : .digues
        applyState()
    }

    private static func segmentIcon(for badge: QRBadge) -> NSImage? {
        guard let source = NSImage(named: badge.assetName) else { return nil }
        let size = NSSize(width: 15, height: 15)
        return NSImage(size: size, flipped: false) { rect in
            if badge.clipsToIconShape {
                NSBezierPath(roundedRect: rect, xRadius: 3.5, yRadius: 3.5).addClip()
            }
            source.draw(in: rect)
            return true
        }
    }

    private func footerText(badge: QRBadge) -> String {
        switch mode {
        case .profileInvite:
            badge == .deltaChat
                ? String(localized: "For Android, or anyone using Delta Chat.")
                : String(localized: "For iPhone or Mac, with or without Digues.")
        case .chatInvite:
            badge == .deltaChat
                ? String(localized: "Scan on Android, or in Delta Chat.")
                : String(localized: "Scan on iPhone or Mac, with or without Digues.")
        case .linkDevice:
            state == .finished
                ? String(localized: "Transfer finished. The new device is ready.")
                : String(
                    localized:
                        "On the new device, choose \u{201C}I Already Have a Profile\u{201D} and scan or paste this code. Keep this window open until the transfer ends. Anyone with this code gets your profile, chats and keys."
                )
        }
    }

    @objc private func copyCode() {
        guard let code = state.code else { return }
        if case .linkDevice = mode {
            // The code unlocks the whole profile: kept off other devices and out of clipboard history.
            let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
            NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
            NSPasteboard.general.declareTypes([.string, concealed], owner: nil)
            NSPasteboard.general.setString(code, forType: .string)
            NSPasteboard.general.setString("", forType: concealed)
            let copy = NSPasteboard.general.changeCount
            Task {
                // Gone after two minutes, unless something else was copied since.
                do { try await Task.sleep(for: .seconds(120)) } catch { return }
                if NSPasteboard.general.changeCount == copy { NSPasteboard.general.clearContents() }
            }
        } else {
            SystemActions.copy(DeepLink.shareable(code))
        }
        copyButton.title = String(localized: "Copied")
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.copyButton.title = String(localized: "Copy Code")
        }
    }

    @objc private func saveQRImage() {
        guard let code = state.code.map(shownCode), let window = view.window else { return }
        let activeBadge = inviteBadge
        let badgeCG = activeBadge.flatMap {
            NSImage(named: $0.assetName)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        let clipBadge = activeBadge?.clipsToIconShape ?? false
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "digues-qr.png"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            Task { await Self.writeQRImage(code: code, badge: badgeCG, clipBadge: clipBadge, to: url) }
        }
    }

    @concurrent private static func writeQRImage(code: String, badge: CGImage?, clipBadge: Bool, to url: URL) async {
        guard let cg = QRImage.renderCGImage(code, highErrorCorrection: badge != nil) else { return }
        let size = 600
        let border = 48
        let total = size + border * 2
        guard
            let ctx = CGContext(
                data: nil, width: total, height: total, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: total, height: total))
        ctx.interpolationQuality = .none
        ctx.draw(cg, in: CGRect(x: border, y: border, width: size, height: size))
        if let badge {
            let boxSize: CGFloat = 128
            let pad: CGFloat = 12
            let boxRect = CGRect(
                x: (CGFloat(total) - boxSize) / 2, y: (CGFloat(total) - boxSize) / 2, width: boxSize, height: boxSize)
            ctx.saveGState()
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.addPath(CGPath(roundedRect: boxRect, cornerWidth: 34, cornerHeight: 34, transform: nil))
            ctx.fillPath()
            let iconRect = boxRect.insetBy(dx: pad, dy: pad)
            if clipBadge {
                ctx.addPath(CGPath(roundedRect: iconRect, cornerWidth: 22, cornerHeight: 22, transform: nil))
                ctx.clip()
            }
            ctx.interpolationQuality = .high
            ctx.draw(badge, in: iconRect)
            ctx.restoreGState()
        }
        guard let rendered = ctx.makeImage() else { return }
        let rep = NSBitmapImageRep(cgImage: rendered)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }

    @objc private func scanTapped() {
        guard case .profileInvite(let onScan) = mode else { return }
        if !embedded { closeSheet() }
        onScan?()
    }

    @objc private func closeSheet() {
        presentingViewController?.dismiss(self)
    }
}
