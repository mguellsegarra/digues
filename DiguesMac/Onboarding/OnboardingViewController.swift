import AppKit
import LocalAuthentication
import UniformTypeIdentifiers

/// First launch: create a new profile on a chatmail relay, or link an existing one from another device. A profile kept
/// in iCloud is offered back first.
@MainActor
final class OnboardingViewController: NSViewController, NSTextFieldDelegate {
    private let model: AppModel
    private let createPane = NSStackView()
    private let linkPane = NSStackView()
    private let restorePane = NSStackView()
    // Read before the first frame, so the welcome doesn't swap for the offer once it's on screen.
    private let saved = ICloudProfile.all()
    private let savedPopUp = NSPopUpButton()
    private let restoreNote = OnboardingViewController.note("", size: 11)
    private let restoreButton = NSButton()
    private let restoreProgress = NSProgressIndicator()
    private let restoreError = NSTextField(wrappingLabelWithString: "")

    private let nameField = NSTextField()
    private let relayPopUp = NSPopUpButton()
    private let createButton = NSButton()
    private let createProgress = NSProgressIndicator()
    private let createError = NSTextField(wrappingLabelWithString: "")

    private let codeField = NSTextField()
    private let linkButton = NSButton()
    private lazy var backup = Self.link(String(localized: "Choose Backup File"), target: self, action: #selector(restoreBackup))
    private let linkProgress = NSProgressIndicator()
    private let linkError = NSTextField(wrappingLabelWithString: "")

    private var task: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit { task?.cancel() }

    override func loadView() {
        let view = NSView()
        buildCreatePane()
        buildLinkPane()
        buildRestorePane()
        for pane in [createPane, linkPane, restorePane] {
            pane.orientation = .vertical
            pane.alignment = .centerX
            pane.spacing = 12
            pane.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(pane)
            NSLayoutConstraint.activate([
                pane.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                pane.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                pane.widthAnchor.constraint(equalToConstant: 340),
            ])
        }
        linkPane.isHidden = true
        createPane.isHidden = !saved.isEmpty
        restorePane.isHidden = saved.isEmpty
        self.view = view
        updateButtons()
    }

    private func buildCreatePane() {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        let title = Self.title(String(localized: "Welcome to Digues"))
        let subtitle = Self.note(
            String(localized: "Private chat over email. Pick a name and a relay to get your address."), size: 13)

        nameField.placeholderString = String(localized: "Name")
        nameField.delegate = self
        relayPopUp.addItems(withTitles: ChatmailRelay.all.map(\.domain))
        let relayNote = Self.note(
            String(localized: "Your messages go through this chatmail relay, end-to-end encrypted."), size: 11)

        Self.primary(createButton, String(localized: "Create Profile"), target: self, action: #selector(create))
        let existing = Self.link(String(localized: "I Already Have a Profile"), target: self, action: #selector(showLink))

        for view in [
            icon, title, subtitle, nameField, relayPopUp, relayNote, createButton, createProgress, createError, existing,
        ] {
            createPane.addArrangedSubview(view)
        }
        createPane.setCustomSpacing(20, after: subtitle)
        createPane.setCustomSpacing(20, after: relayNote)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 96),
            icon.heightAnchor.constraint(equalToConstant: 96),
        ])
        fill(createPane, [subtitle, nameField, relayPopUp, relayNote, createButton])
        reserve(createProgress, createError)
    }

    private func buildLinkPane() {
        let title = Self.title(String(localized: "Existing Profile"))
        let steps = [
            String(localized: "On your other device, open Delta Chat or Digues."),
            String(localized: "Go to Settings \u{2192} Link a Device (in Delta Chat: Add Second Device)."),
            String(localized: "Scan its QR code, paste the code text here, or pick a screenshot of the QR."),
        ]
        let list = NSStackView(
            views: steps.enumerated().map { index, text in
                let number = NSImageView(
                    image: NSImage(systemSymbolName: "\(index + 1).circle.fill", accessibilityDescription: nil) ?? NSImage())
                number.contentTintColor = .controlAccentColor
                number.symbolConfiguration = .init(pointSize: 15, weight: .regular)
                let label = Self.note(text, size: 13)
                label.alignment = .left
                label.textColor = .labelColor
                let row = NSStackView(views: [number, label])
                row.alignment = .firstBaseline
                row.spacing = 8
                return row
            })
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 8

        codeField.placeholderString = String(localized: "DCBACKUP…")
        codeField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        codeField.delegate = self
        codeField.lineBreakMode = .byTruncatingMiddle
        let scan = NSButton(
            title: String(localized: "Scan QR Code"), target: self, action: #selector(scanQR))
        scan.image = NSImage(systemSymbolName: "camera", accessibilityDescription: nil)
        scan.imagePosition = .imageLeading
        let pick = NSButton(
            title: String(localized: "Choose QR Screenshot"), target: self, action: #selector(chooseQRImage))
        pick.image = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)
        pick.imagePosition = .imageLeading
        let sources = NSStackView(views: [scan, pick])
        sources.distribution = .fillEqually
        sources.spacing = 8
        let footer = Self.note(
            String(
                localized:
                    "Both devices stay connected to the same profile. Keep the other device open until the transfer ends."),
            size: 11)

        Self.primary(linkButton, String(localized: "Link This Device"), target: self, action: #selector(link))
        let back = Self.link(String(localized: "Back"), target: self, action: #selector(showCreate))

        for view in [title, list, codeField, sources, footer, linkButton, linkProgress, linkError, backup, back] {
            linkPane.addArrangedSubview(view)
        }
        linkPane.setCustomSpacing(20, after: title)
        linkPane.setCustomSpacing(20, after: list)
        linkPane.setCustomSpacing(20, after: footer)
        fill(linkPane, [list, codeField, sources, footer, linkButton])
        reserve(linkProgress, linkError)
    }

    private func buildRestorePane() {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        let title = Self.title(String(localized: "Welcome back"))
        let subtitle = Self.note(String(localized: "Digues found your profile in iCloud."), size: 13)
        // Names are user content: the popup shows each as it was saved, with its address.
        savedPopUp.addItems(withTitles: saved.map { $0.name.isEmpty ? $0.address : "\($0.name) (\($0.address))" })
        savedPopUp.target = self
        savedPopUp.action = #selector(savedSelectionChanged)
        Self.primary(restoreButton, String(localized: "Use This Profile"), target: self, action: #selector(restoreFromICloud))
        let new = Self.link(String(localized: "Create a New Profile"), target: self, action: #selector(showCreate))
        let other = Self.link(String(localized: "Use Another Profile"), target: self, action: #selector(showLink))

        for view in [icon, title, subtitle, savedPopUp, restoreNote, restoreButton, restoreProgress, restoreError, new, other] {
            restorePane.addArrangedSubview(view)
        }
        restorePane.setCustomSpacing(20, after: subtitle)
        restorePane.setCustomSpacing(20, after: restoreNote)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 96),
            icon.heightAnchor.constraint(equalToConstant: 96),
        ])
        fill(restorePane, [subtitle, savedPopUp, restoreNote, restoreButton])
        reserve(restoreProgress, restoreError)
        savedSelectionChanged()
    }

    private var selectedSaved: ICloudProfile.Saved? {
        saved.indices.contains(savedPopUp.indexOfSelectedItem) ? saved[savedPopUp.indexOfSelectedItem] : saved.first
    }

    private var isSelectedLegacy: Bool { selectedSaved?.isLegacy == true }

    @objc private func savedSelectionChanged() {
        let selected = selectedSaved
        let isLegacy = selected?.isLegacy == true
        if isLegacy {
            restoreNote.stringValue = String(
                localized:
                    "This iCloud profile uses an older format. Open Digues on your other device and turn on iCloud Backup again, or link your device."
            )
        } else if let selected, selected.hasValidBackupDate {
            let date = ICloudProfile.formattedBackupDate(selected.updatedAt)
            restoreNote.stringValue =
                String(localized: "Backed up \(date)") + "\n"
                + String(
                    localized:
                        "Digues will restore your profile, chats, and media from your encrypted iCloud Drive backup.")
        } else {
            restoreNote.stringValue = String(
                localized:
                    "Digues will restore your profile, chats, and media from your encrypted iCloud Drive backup.")
        }
        restoreButton.isEnabled = task == nil && !model.isSettingUp && !isLegacy
    }

    // MARK: Actions

    @objc private func restoreFromICloud() {
        guard restoreButton.isEnabled, saved.indices.contains(savedPopUp.indexOfSelectedItem) else { return }
        let profile = saved[savedPopUp.indexOfSelectedItem]
        run(progress: restoreProgress, error: restoreError) { model in
            do {
                try await model.restoreFromICloud(profile)
            } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
                // The person said no: the pane stays as it was.
            }
        }
    }

    @objc private func restoreBackup() {
        guard task == nil, let window = view.window else { return }
        run(progress: linkProgress, error: linkError) { model in
            try await BackupSettingsViewController.chooseBackup(in: window, model: model)
        }
    }

    @objc private func showLink() { show(link: true) }
    @objc private func showCreate() { show(link: false) }

    private func show(link: Bool) {
        restorePane.isHidden = true
        createPane.isHidden = link
        linkPane.isHidden = !link
        view.window?.makeFirstResponder(link ? codeField : nameField)
    }

    func controlTextDidChange(_ notification: Notification) { updateButtons() }

    private var name: String { nameField.stringValue.trimmingCharacters(in: .whitespaces) }
    private var code: String { codeField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func updateButtons() {
        let idle = task == nil && !model.isSettingUp
        createButton.isEnabled = idle && !name.isEmpty
        linkButton.isEnabled = idle && !code.isEmpty
        backup.isEnabled = idle
        restoreButton.isEnabled = idle && !isSelectedLegacy
        linkButton.title =
            task != nil && !linkPane.isHidden ? String(localized: "Transferring…") : String(localized: "Link This Device")
    }

    @objc private func create() {
        guard createButton.isEnabled else { return }
        let relay = ChatmailRelay.all[max(0, relayPopUp.indexOfSelectedItem)]
        let name = name
        run(progress: createProgress, error: createError) { model in
            // Set first, so the chats open already covered by the backup offer.
            model.showsWelcome = true
            do {
                try await model.createChatmailProfile(name: name, relay: relay)
            } catch {
                model.showsWelcome = false
                throw error
            }
        }
    }

    @objc private func link() {
        guard linkButton.isEnabled else { return }
        let code = code
        run(progress: linkProgress, error: linkError) { model in try await model.addSecondDevice(qr: code) }
    }

    private func run(
        progress: NSProgressIndicator, error: NSTextField, _ work: @escaping @MainActor (AppModel) async throws -> Void
    ) {
        error.stringValue = ""
        progress.startAnimation(nil)
        task = Task { [weak self, model] in
            do {
                try await work(model)
            } catch let failure {
                error.stringValue = failure.localizedDescription
            }
            progress.stopAnimation(nil)
            self?.task = nil
            self?.updateButtons()
        }
        updateButtons()
    }

    @objc private func scanQR() {
        linkError.stringValue = ""
        presentAsSheet(
            QRScannerViewController { [weak self] code in
                self?.codeField.stringValue = code
                self?.updateButtons()
            })
    }

    @objc private func chooseQRImage() {
        guard let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { [weak self] in
                let code = await Self.readQR(at: url)
                guard let self else { return }
                if let code {
                    codeField.stringValue = code
                    linkError.stringValue = ""
                } else {
                    linkError.stringValue = String(localized: "No QR code found in that image.")
                }
                updateButtons()
            }
        }
    }

    @concurrent private static func readQR(at url: URL) async -> String? {
        // The panel grants access to the picked file for this session only.
        guard let data = try? Data(contentsOf: url) else { return nil }
        return QRImage.decode(data)
    }

    // MARK: Building

    private static func title(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = MacTypography.welcomeTitle
        return label
    }

    private static func note(_ text: String, size: CGFloat) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: size)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        return label
    }

    private static func primary(_ button: NSButton, _ title: String, target: AnyObject, action: Selector) {
        button.title = title
        button.bezelStyle = .push
        button.controlSize = .large
        button.keyEquivalent = "\r"
        button.target = target
        button.action = action
    }

    private static func link(_ title: String, target: AnyObject, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: target, action: action)
        button.isBordered = false
        button.contentTintColor = .controlAccentColor
        return button
    }

    private func fill(_ pane: NSStackView, _ views: [NSView]) {
        for view in views { view.widthAnchor.constraint(equalTo: pane.widthAnchor).isActive = true }
    }

    /// Room for the spinner and two lines of error, so showing them moves nothing.
    private func reserve(_ progress: NSProgressIndicator, _ error: NSTextField) {
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        error.font = MacTypography.body
        error.textColor = .systemRed
        error.alignment = .center
        NSLayoutConstraint.activate([
            progress.heightAnchor.constraint(equalToConstant: 16),
            error.heightAnchor.constraint(equalToConstant: 34),
        ])
        error.superview.map { error.widthAnchor.constraint(equalTo: $0.widthAnchor).isActive = true }
    }
}
