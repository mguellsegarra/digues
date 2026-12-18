import AppKit
import Chatmail

/// The sheet over a new profile's chats: one choice, keep the profile in iCloud or not. The backup file stays in
/// Settings > Backup.
@MainActor
final class ICloudWelcomeViewController: NSViewController {
    private let model: AppModel
    private let accountId: Int
    private var saving = false

    private let error = NSTextField(wrappingLabelWithString: "")
    private let primary = NSButton()
    private lazy var secondary = NSButton(title: String(localized: "Not Now"), target: self, action: #selector(finish))

    init(model: AppModel, accountId: Int) {
        self.model = model
        self.accountId = accountId
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        let title = NSTextField(labelWithString: String(localized: "Keep your profile in iCloud?"))
        title.font = MacTypography.welcomeTitle
        title.alignment = .center
        let message = Self.label(
            String(
                localized:
                    "If you lose or replace this Mac, Digues can bring your profile back on the new one, so people can still reach you."
            ), size: 13)
        let risk = Self.label(
            String(localized: "Anyone who can get into your Apple Account could also use your profile."), size: 12)
        error.font = MacTypography.body
        error.textColor = .systemRed
        error.alignment = .center
        error.isHidden = true

        let card = Self.chatsCard()
        let content = NSStackView(views: [icon, title, message, card, risk, error])
        content.orientation = .vertical
        content.alignment = .centerX
        content.spacing = 12
        content.setCustomSpacing(16, after: icon)
        content.setCustomSpacing(20, after: message)

        primary.title = String(localized: "Save to iCloud")
        primary.bezelStyle = .push
        primary.controlSize = .large
        primary.keyEquivalent = "\r"
        // Accent even while the sheet's window isn't key, as the main action.
        primary.bezelColor = .controlAccentColor
        primary.target = self
        primary.action = #selector(save)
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
        // The content centres in the space above the buttons.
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
        for label in [title, message, risk, error] {
            label.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }
        self.view = view
    }

    @objc private func save() {
        guard !saving, let client = model.client else { return }
        setSaving(true)
        error.isHidden = true
        Task {
            do {
                if try await ICloudProfile.save(client, accountId: accountId) { return finish() }
                show(ICloudProfile.refusedMessage)
            } catch {
                show(error.localizedDescription)
            }
            setSaving(false)
        }
    }

    private func show(_ text: String) {
        error.stringValue = text
        error.isHidden = false
    }

    private func setSaving(_ on: Bool) {
        saving = on
        primary.isEnabled = !on
        secondary.isEnabled = !on
    }

    @objc private func finish() {
        dismiss(nil)
    }

    // Any way the sheet closes ends the welcome, so it never comes back over another profile's chats.
    override func viewDidDisappear() {
        super.viewDidDisappear()
        if model.showsWelcome { model.finishWelcome() }
    }

    private static func label(_ text: String, size: CGFloat) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: size)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        return label
    }

    /// Encrypted backup notice shown during welcome.
    private static func chatsCard() -> NSBox {
        let symbol = NSImageView(
            image: NSImage(systemSymbolName: "lock.icloud", accessibilityDescription: nil) ?? NSImage())
        symbol.contentTintColor = .controlAccentColor
        symbol.symbolConfiguration = .init(pointSize: 15, weight: .regular)
        let text = NSTextField(
            wrappingLabelWithString: String(
                localized: "Your profile, chats, and media are encrypted before they are saved to iCloud Drive."))
        text.font = MacTypography.body
        let row = NSStackView(views: [symbol, text])
        row.spacing = 10
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        let card = NSBox()
        card.boxType = .custom
        card.borderWidth = 0
        card.cornerRadius = 10
        card.fillColor = .quaternarySystemFill
        card.contentView?.addSubview(row)
        if let content = card.contentView {
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
                row.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
                row.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
                row.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            ])
        }
        return card
    }
}
