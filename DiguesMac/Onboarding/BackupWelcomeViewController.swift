import AppKit

/// The sheet over a new profile's chats: an offer to back up now, then its recovery key and a first backup locked with it.
@MainActor
final class BackupWelcomeViewController: NSViewController {
    enum Stage { case offer, key, saved }

    private let model: AppModel
    private let accountId: Int
    private let address: String?
    private let key: String?
    private var stage = Stage.offer
    private var saving = false

    private let titleLabel = NSTextField(labelWithString: "")
    private let message = NSTextField(wrappingLabelWithString: "")
    private let keyLabel = BackupSettingsViewController.keyLabel()
    private lazy var copy = NSButton(title: String(localized: "Copy"), target: self, action: #selector(copyKey))
    private let card = NSBox()
    private let hint = NSTextField(wrappingLabelWithString: "")
    private let error = NSTextField(wrappingLabelWithString: "")
    private let primary = NSButton()
    private lazy var secondary = NSButton(title: "", target: self, action: #selector(secondaryAction))

    init(model: AppModel, accountId: Int) {
        self.model = model
        self.accountId = accountId
        address = model.profiles.profiles.first { $0.id == accountId }.flatMap { $0.address.isEmpty ? nil : $0.address }
        // No address or a refused Keychain write leaves Save off; Settings offers the backup again.
        key = address.flatMap { RecoveryKey.key(for: $0) }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        titleLabel.font = MacTypography.welcomeTitle
        titleLabel.alignment = .center
        message.font = .systemFont(ofSize: 13)
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.alignment = .center
        hint.stringValue = String(localized: "You need this key to open your backups. Keep a copy somewhere other than this Mac.")
        error.font = MacTypography.body
        error.textColor = .systemRed
        error.alignment = .center

        // Two lines of three groups, so the key reads in chunks.
        keyLabel.stringValue = key.map(Self.twoLines) ?? ""
        keyLabel.maximumNumberOfLines = 2
        keyLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        copy.isEnabled = key != nil
        let keyRow = NSStackView(views: [keyLabel, copy])
        keyRow.spacing = 12
        keyRow.distribution = .fill
        keyRow.translatesAutoresizingMaskIntoConstraints = false
        card.boxType = .custom
        card.borderWidth = 0
        card.cornerRadius = 10
        card.fillColor = .quaternarySystemFill
        card.contentView?.addSubview(keyRow)
        if let content = card.contentView {
            NSLayoutConstraint.activate([
                keyRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
                keyRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
                keyRow.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
                keyRow.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            ])
        }

        let content = NSStackView(views: [icon, titleLabel, message, card, hint, error])
        content.orientation = .vertical
        content.alignment = .centerX
        content.spacing = 12
        content.setCustomSpacing(16, after: icon)
        content.setCustomSpacing(20, after: message)

        primary.bezelStyle = .push
        primary.controlSize = .large
        primary.keyEquivalent = "\r"
        // Accent even while the sheet's window isn't key, as the main action on every stage.
        primary.bezelColor = .controlAccentColor
        primary.target = self
        primary.action = #selector(primaryAction)
        secondary.isBordered = false
        secondary.contentTintColor = .controlAccentColor
        let buttons = NSStackView(views: [primary, secondary])
        buttons.orientation = .vertical
        buttons.spacing = 10

        let view = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 460))
        for subview in [content, buttons] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        // The content centres in the space above the buttons, the same line in every stage.
        let area = NSLayoutGuide()
        view.addLayoutGuide(area)
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: 440),
            view.heightAnchor.constraint(equalToConstant: 460),
            area.topAnchor.constraint(equalTo: view.topAnchor, constant: 24),
            area.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -16),
            content.centerYAnchor.constraint(equalTo: area.centerYAnchor),
            content.topAnchor.constraint(greaterThanOrEqualTo: area.topAnchor),
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
            buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            buttons.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -24),
            icon.widthAnchor.constraint(equalToConstant: 64),
            icon.heightAnchor.constraint(equalToConstant: 64),
            primary.widthAnchor.constraint(equalTo: buttons.widthAnchor),
            card.widthAnchor.constraint(equalTo: content.widthAnchor),
        ])
        for label in [titleLabel, message, hint, error] {
            label.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }
        self.view = view
        update()
    }

    func show(_ next: Stage) {
        stage = next
        error.stringValue = ""
        update()
    }

    private func update() {
        switch stage {
        case .offer:
            titleLabel.stringValue = String(localized: "Back up your profile")
            message.stringValue = String(
                localized: "Your profile stays only on this Mac. You can back it up now, or anytime later in Settings > Backup.")
            primary.title = String(localized: "Do This Later")
            secondary.title = String(localized: "Back Up Now")
        case .key:
            titleLabel.stringValue = String(localized: "Save a backup")
            message.stringValue = String(
                localized: "You need two things to restore your profile: the backup file and this recovery key.")
            primary.title = saving ? String(localized: "Saving…") : String(localized: "Save Backup File")
            secondary.title = String(localized: "Do This Later")
        case .saved:
            titleLabel.stringValue = String(localized: "Backup saved")
            message.stringValue = String(
                localized:
                    "Make sure you also keep this recovery key somewhere safe. You can view it again anytime in Settings > Backup."
            )
            primary.title = String(localized: "Continue")
        }
        card.isHidden = stage == .offer
        hint.isHidden = stage != .key
        error.isHidden = error.stringValue.isEmpty
        // Same button area in every stage, so the content stays centred on the same line.
        secondary.alphaValue = stage == .saved ? 0 : 1
        secondary.isEnabled = stage != .saved && !saving
        primary.isEnabled = !saving && (stage != .key || (key != nil && !model.isSettingUp))
    }

    @objc private func primaryAction() {
        switch stage {
        case .offer, .saved: finish()
        case .key: save()
        }
    }

    @objc private func secondaryAction() {
        stage == .offer ? show(.key) : finish()
    }

    @objc private func copyKey() {
        guard let key else { return }
        BackupSettingsViewController.copy(key)
        copy.title = String(localized: "Copied")
    }

    private func save() {
        guard let key, let address, let window = view.window else { return }
        BackupSettingsViewController.chooseDestination(in: window) { [weak self] url in
            guard let self, !saving else { return }
            saving = true
            error.stringValue = ""
            update()
            Task {
                do {
                    try await BackupSettingsViewController.saveBackup(
                        model: self.model, accountId: self.accountId, key: key, address: address, to: url)
                    self.saving = false
                    self.show(.saved)
                } catch is CancellationError {
                    // Another save or a profile change got there first; nothing was written.
                    self.saving = false
                    self.update()
                } catch {
                    self.saving = false
                    self.error.stringValue = error.localizedDescription
                    self.update()
                }
            }
        }
    }

    private func finish() {
        dismiss(nil)
    }

    // Any way the sheet closes ends the welcome, so it never comes back over another profile's chats.
    override func viewDidDisappear() {
        super.viewDidDisappear()
        if model.showsWelcome { model.finishWelcome() }
    }

    private static func twoLines(_ key: String) -> String {
        let groups = key.split(separator: "-")
        return groups.prefix(3).joined(separator: "-") + "\n" + groups.dropFirst(3).joined(separator: "-")
    }
}
