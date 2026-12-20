import AppKit

@MainActor
final class VoiceTranscriptionSettingsViewController: NSViewController, NSTextFieldDelegate {
    private let settings = TranscriptionSettings.shared
    private let form = SettingsForm()
    private let stylePopup = NSPopUpButton()
    private let stylePreview = NSTextField(wrappingLabelWithString: "")
    private let enginePopup = NSPopUpButton()
    private let urlField = NSTextField()
    private let modelField = NSTextField()
    private let apiKeyField = NSSecureTextField()
    private let testButton = NSButton(title: String(localized: "Test Connection"), target: nil, action: nil)
    private let shareQRButton = NSButton(title: String(localized: "Share Server QR Code"), target: nil, action: nil)
    private let scanQRButton = NSButton(title: String(localized: "Scan Server QR Code"), target: nil, action: nil)
    private let testStatus = NSTextField(wrappingLabelWithString: "")
    private let languagePopup = NSPopUpButton()
    private var dictationNote: NSView?
    private var styleViews: [NSView] = []
    private var serverViews: [NSView] = []
    private let httpNote = NSTextField(wrappingLabelWithString: TranscriptionSettings.plainHTTPWarning)
    private var ttsToggle: SettingsToggle?
    private var ttsViews: [NSView] = []
    private var testTask: Task<Void, Never>?

    override func loadView() {
        form.heading(String(localized: "Dictation"))
        let dictationToggle = SettingsToggle(
            String(localized: "Voice Dictation"), on: settings.dictationEnabled
        ) { [weak self, settings] on in
            settings.dictationEnabled = on
            self?.updateStyleState()
        }
        form.addArrangedSubview(dictationToggle)
        form.note(String(localized: "Adds a dictation button to the message bar."))
        dictationNote = form.arrangedSubviews.last

        stylePopup.addItems(withTitles: [
            String(localized: "Original"),
            String(localized: "Casual"),
        ])
        let styleIndex = TranscriptionSettings.DictationStyle.allCases.firstIndex(of: settings.dictationStyle) ?? 0
        stylePopup.selectItem(at: styleIndex)
        stylePopup.target = self
        stylePopup.action = #selector(styleChanged)
        let styleRow = labeledRow(String(localized: "Style"), stylePopup, width: nil)
        form.addArrangedSubview(styleRow)

        stylePreview.font = .preferredFont(forTextStyle: .subheadline)
        stylePreview.textColor = .secondaryLabelColor
        stylePreview.preferredMaxLayoutWidth = 540
        form.addArrangedSubview(stylePreview)

        let styleNote = NSTextField(
            wrappingLabelWithString: String(
                localized: "Applies to messages you dictate. Voice messages you receive stay as they are."))
        styleNote.font = .preferredFont(forTextStyle: .subheadline)
        styleNote.textColor = .secondaryLabelColor
        styleNote.preferredMaxLayoutWidth = 540
        form.addArrangedSubview(styleNote)
        styleViews = [styleRow, stylePreview, styleNote]
        updateStyleState()

        form.heading(String(localized: "Transcribe On"))
        enginePopup.addItems(withTitles: [
            String(localized: "This Device"),
            String(localized: "Custom Server"),
        ])
        enginePopup.selectItem(at: settings.engine == .customServer ? 1 : 0)
        enginePopup.target = self
        enginePopup.action = #selector(engineChanged)
        form.addArrangedSubview(labeledRow(String(localized: "Engine"), enginePopup, width: nil))

        languagePopup.addItem(withTitle: String(localized: "Automatic"))
        languagePopup.addItems(withTitles: TranscriptionSettings.languages.map(\.name))
        if let index = TranscriptionSettings.languages.firstIndex(where: { $0.code == settings.language }) {
            languagePopup.selectItem(at: index + 1)
        } else {
            languagePopup.selectItem(at: 0)
        }
        languagePopup.target = self
        languagePopup.action = #selector(languageChanged)
        let langRow = labeledRow(String(localized: "Language"), languagePopup, width: nil)
        form.addArrangedSubview(langRow)
        form.note(String(localized: "Used for dictation and received voice messages."))

        urlField.placeholderString = "https://host/v1"
        urlField.stringValue = settings.serverURL
        urlField.delegate = self

        modelField.placeholderString = TranscriptionSettings.defaultModel
        modelField.stringValue = settings.model
        modelField.delegate = self

        apiKeyField.placeholderString = String(localized: "Token")
        apiKeyField.stringValue = settings.apiKey()
        apiKeyField.delegate = self

        testButton.bezelStyle = .rounded
        testButton.target = self
        testButton.action = #selector(runTest)
        shareQRButton.bezelStyle = .rounded
        shareQRButton.target = self
        shareQRButton.action = #selector(showShareQR)
        scanQRButton.bezelStyle = .rounded
        scanQRButton.target = self
        scanQRButton.action = #selector(openScanner)
        testStatus.font = .preferredFont(forTextStyle: .subheadline)
        testStatus.textColor = .secondaryLabelColor

        let urlRow = labeledRow(String(localized: "URL"), urlField)
        let modelRow = labeledRow(String(localized: "Model"), modelField)
        let keyRow = labeledRow(String(localized: "API Key"), apiKeyField)
        let testRow = NSStackView(views: [testButton, shareQRButton, testStatus])
        testRow.spacing = 10
        let keyNote = NSTextField(
            wrappingLabelWithString: String(localized: "API keys stay in the Keychain on this device."))
        keyNote.font = .preferredFont(forTextStyle: .subheadline)
        keyNote.textColor = .secondaryLabelColor
        keyNote.preferredMaxLayoutWidth = 540

        httpNote.font = .preferredFont(forTextStyle: .subheadline)
        httpNote.textColor = .systemOrange
        httpNote.preferredMaxLayoutWidth = 540

        let serverHeading = NSTextField(labelWithString: String(localized: "Server"))
        serverHeading.font = .preferredFont(forTextStyle: .headline)
        if let last = form.arrangedSubviews.last { form.setCustomSpacing(24, after: last) }
        serverViews = [serverHeading, urlRow, modelRow, keyRow, testRow, keyNote]
        for row in serverViews { form.addArrangedSubview(row) }
        form.insertArrangedSubview(httpNote, at: form.arrangedSubviews.firstIndex(of: urlRow).map { $0 + 1 } ?? 0)
        form.addArrangedSubview(scanQRButton)

        let ttsHeading = NSTextField(labelWithString: String(localized: "Read Aloud"))
        ttsHeading.font = .preferredFont(forTextStyle: .headline)
        let ttsToggle = SettingsToggle(
            String(localized: "Read Messages on Server"), on: settings.ttsOnServer
        ) { [settings] on in
            settings.ttsOnServer = on
        }
        self.ttsToggle = ttsToggle
        let ttsNote = NSTextField(
            wrappingLabelWithString: String(localized: "Uses your server for Speak, with automatic language detection."))
        ttsNote.font = .preferredFont(forTextStyle: .subheadline)
        ttsNote.textColor = .secondaryLabelColor
        ttsNote.preferredMaxLayoutWidth = 540
        ttsViews = [ttsHeading, ttsToggle, ttsNote]
        form.setCustomSpacing(24, after: scanQRButton)
        for row in ttsViews { form.addArrangedSubview(row) }

        updateServerVisibility()
        view = form.page()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        testTask?.cancel()
        testTask = nil
    }

    private func labeledRow(_ title: String, _ control: NSControl, width: CGFloat? = 260) -> NSStackView {
        control.setAccessibilityLabel(title)
        let label = NSTextField(labelWithString: title)
        label.widthAnchor.constraint(equalToConstant: 64).isActive = true
        let row = NSStackView(views: [label, control])
        row.spacing = 12
        if let width { control.widthAnchor.constraint(equalToConstant: width).isActive = true }
        return row
    }

    private func updateServerVisibility() {
        let showServer = settings.engine == .customServer
        let hasValidURL = settings.snapshot().endpointURL() != nil
        for row in serverViews { row.isHidden = !showServer }
        for row in ttsViews { row.isHidden = !showServer }
        httpNote.isHidden = !showServer || !TranscriptionSettings.isPlainHTTP(settings.serverURL)
        testButton.isEnabled = showServer && hasValidURL
        shareQRButton.isEnabled = showServer && hasValidURL
    }

    private func updateStyleState() {
        let showStyle = settings.dictationEnabled
        for row in styleViews { row.isHidden = !showStyle }
        if let dictationNote { form.setCustomSpacing(showStyle ? 12 : 24, after: dictationNote) }
        let sample = DictationFormatter.format(
            String(localized: "Hi Marc, I'm on my way. See you at 8."),
            style: settings.dictationStyle,
            language: settings.language)
        stylePreview.stringValue = sample
    }

    @objc private func styleChanged() {
        let index = stylePopup.indexOfSelectedItem
        let styles = TranscriptionSettings.DictationStyle.allCases
        if styles.indices.contains(index) {
            settings.dictationStyle = styles[index]
        }
        updateStyleState()
    }

    @objc private func engineChanged() {
        settings.engine = enginePopup.indexOfSelectedItem == 1 ? .customServer : .onDevice
        testStatus.stringValue = ""
        updateServerVisibility()
    }

    @objc private func languageChanged() {
        let index = languagePopup.indexOfSelectedItem
        settings.language = index == 0 ? "" : TranscriptionSettings.languages[index - 1].code
        updateStyleState()
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        if field === urlField {
            settings.serverURL = field.stringValue
            apiKeyField.stringValue = settings.apiKey()
            ttsToggle?.state = settings.ttsOnServer ? .on : .off
            testStatus.stringValue = ""
            updateServerVisibility()
        } else if field === modelField {
            settings.model = field.stringValue
            testStatus.stringValue = ""
        } else if field === apiKeyField {
            settings.setAPIKey(field.stringValue)
            testStatus.stringValue = ""
        }
    }

    @objc private func openScanner() {
        let scanner = QRScannerViewController { [weak self] code in
            guard let self else { return }
            if let config = TranscriptionSettings.QRConfig.parse(code) {
                confirmScanned(config)
            } else if let window = view.window {
                let alert = NSAlert()
                alert.messageText = String(localized: "Not a Transcription QR Code")
                alert.informativeText = String(localized: "Scan a Digues transcription server QR code.")
                alert.beginSheetModal(for: window)
            }
        }
        presentAsSheet(scanner)
    }

    private func confirmScanned(_ config: TranscriptionSettings.QRConfig) {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Use This Transcription Server?")
        alert.informativeText = settings.confirmationMessage(for: config)
        alert.alertStyle = TranscriptionSettings.isPlainHTTP(config.serverURL) ? .warning : .informational
        alert.addButton(withTitle: String(localized: "Use Server"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            settings.apply(config)
            enginePopup.selectItem(at: 1)
            urlField.stringValue = settings.serverURL
            modelField.stringValue = settings.model
            apiKeyField.stringValue = settings.apiKey()
            ttsToggle?.state = settings.ttsOnServer ? .on : .off
            if let idx = TranscriptionSettings.languages.firstIndex(where: { $0.code == settings.language }) {
                languagePopup.selectItem(at: idx + 1)
            } else {
                languagePopup.selectItem(at: 0)
            }
            testStatus.stringValue = ""
            updateServerVisibility()
            updateStyleState()
        }
    }

    @objc private func showShareQR() {
        presentAsSheet(ShareTranscriptionQRWindowController(settings: settings))
    }

    @objc private func runTest() {
        testTask?.cancel()
        let snapshot = settings.snapshot()
        testButton.isEnabled = false
        testStatus.textColor = .secondaryLabelColor
        testStatus.stringValue = String(localized: "Testing…")
        testTask = Task { [weak self] in
            do {
                let elapsed = try await OpenAITranscriptionClient.testConnection(using: snapshot)
                guard let self, !Task.isCancelled else { return }
                let ms = Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
                testStatus.textColor = .systemGreen
                testStatus.stringValue = String(localized: "Connected (\(max(1, ms)) ms)")
                updateServerVisibility()
            } catch {
                guard let self, !Task.isCancelled else { return }
                testStatus.textColor = .systemRed
                testStatus.stringValue = error.localizedDescription
                updateServerVisibility()
            }
        }
    }
}

@MainActor
private final class ShareTranscriptionQRWindowController: NSViewController {
    private let settings: TranscriptionSettings
    private let qrImageView = NSImageView()
    private let includeKey = NSButton(checkboxWithTitle: String(localized: "Include API Key"), target: nil, action: nil)
    private let copyButton = NSButton(title: String(localized: "Copy Link"), target: nil, action: nil)
    private let copiedLabel = NSTextField(labelWithString: "")

    init(settings: TranscriptionSettings) {
        self.settings = settings
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 390))
        qrImageView.imageScaling = .scaleProportionallyUpOrDown
        qrImageView.wantsLayer = true
        qrImageView.layer?.backgroundColor = NSColor.white.cgColor
        qrImageView.layer?.cornerRadius = 12

        let note = NSTextField(
            wrappingLabelWithString: String(localized: "Scan on another device to use this transcription server."))
        note.alignment = .center
        note.font = .preferredFont(forTextStyle: .subheadline)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 260

        includeKey.state = .on
        includeKey.target = self
        includeKey.action = #selector(refreshQR)
        includeKey.isHidden = !settings.hasAPIKey

        copyButton.bezelStyle = .rounded
        copyButton.target = self
        copyButton.action = #selector(copyLink)
        copiedLabel.font = .preferredFont(forTextStyle: .footnote)
        copiedLabel.textColor = .systemGreen

        let done = NSButton(title: String(localized: "Done"), target: self, action: #selector(closeSheet))
        done.keyEquivalent = "\r"
        done.bezelStyle = .rounded

        let buttons = NSStackView(views: [copyButton, done])
        buttons.spacing = 10

        let stack = NSStackView(views: [qrImageView, note, includeKey, buttons, copiedLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            qrImageView.widthAnchor.constraint(equalToConstant: 210),
            qrImageView.heightAnchor.constraint(equalToConstant: 210),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -16),
        ])
        view = root
        refreshQR()
    }

    private var currentURI: String {
        settings.qrConfig()?.encodeURI(includeAPIKey: includeKey.state == .on) ?? ""
    }

    @objc private func refreshQR() {
        copiedLabel.stringValue = ""
        guard !currentURI.isEmpty, let cg = QRImage.renderCGImage(currentURI) else {
            qrImageView.image = nil
            return
        }
        qrImageView.image = NSImage(cgImage: cg, size: NSSize(width: 210, height: 210))
    }

    @objc private func copyLink() {
        guard !currentURI.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(currentURI, forType: .string)
        copiedLabel.stringValue = String(localized: "Copied")
    }

    @objc private func closeSheet() {
        dismiss(nil)
    }
}
