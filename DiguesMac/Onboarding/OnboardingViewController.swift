import AppKit

/// First launch: a name and a chatmail relay make a new profile.
@MainActor
final class OnboardingViewController: NSViewController, NSTextFieldDelegate {
    private let model: AppModel
    private let nameField = NSTextField()
    private let relayPopUp = NSPopUpButton()
    private let createButton = NSButton()
    private let progress = NSProgressIndicator()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private var task: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit { task?.cancel() }

    override func loadView() {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        let title = NSTextField(labelWithString: String(localized: "Welcome to Digues"))
        title.font = MacTypography.welcomeTitle
        let subtitle = NSTextField(
            wrappingLabelWithString: String(localized: "Private chat over email. Pick a name and a relay to get your address."))
        subtitle.font = MacTypography.body
        subtitle.textColor = .secondaryLabelColor
        subtitle.alignment = .center

        nameField.placeholderString = String(localized: "Name")
        nameField.delegate = self
        relayPopUp.addItems(withTitles: ChatmailRelay.all.map(\.domain))
        let relayNote = NSTextField(
            wrappingLabelWithString: String(localized: "Your messages go through this chatmail relay, end-to-end encrypted."))
        relayNote.font = NSFont.systemFont(ofSize: 11)
        relayNote.textColor = .secondaryLabelColor
        relayNote.alignment = .center

        createButton.title = String(localized: "Create Profile")
        createButton.bezelStyle = .push
        createButton.controlSize = .large
        createButton.keyEquivalent = "\r"
        createButton.target = self
        createButton.action = #selector(create)
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        errorLabel.font = MacTypography.body
        errorLabel.textColor = .systemRed
        errorLabel.alignment = .center

        let stack = NSStackView(views: [
            icon, title, subtitle, nameField, relayPopUp, relayNote, createButton, progress, errorLabel,
        ])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.setCustomSpacing(20, after: subtitle)
        stack.setCustomSpacing(20, after: relayNote)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let view = NSView()
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.widthAnchor.constraint(equalToConstant: 320),
            icon.widthAnchor.constraint(equalToConstant: 96),
            icon.heightAnchor.constraint(equalToConstant: 96),
            subtitle.widthAnchor.constraint(equalTo: stack.widthAnchor),
            nameField.widthAnchor.constraint(equalTo: stack.widthAnchor),
            relayPopUp.widthAnchor.constraint(equalTo: stack.widthAnchor),
            relayNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            createButton.widthAnchor.constraint(equalTo: stack.widthAnchor),
            // Reserved for the spinner and two lines of error, so showing them moves nothing.
            progress.heightAnchor.constraint(equalToConstant: 16),
            errorLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            errorLabel.heightAnchor.constraint(equalToConstant: 34),
        ])
        self.view = view
        updateButton()
    }

    func controlTextDidChange(_ notification: Notification) { updateButton() }

    private var name: String { nameField.stringValue.trimmingCharacters(in: .whitespaces) }

    private func updateButton() {
        createButton.isEnabled = task == nil && !model.isSettingUp && !name.isEmpty
    }

    @objc private func create() {
        guard createButton.isEnabled else { return }
        let relay = ChatmailRelay.all[max(0, relayPopUp.indexOfSelectedItem)]
        let name = name
        errorLabel.stringValue = ""
        progress.startAnimation(nil)
        task = Task { [weak self] in
            do {
                try await self?.model.createChatmailProfile(name: name, relay: relay)
            } catch {
                self?.errorLabel.stringValue = error.localizedDescription
            }
            self?.task = nil
            self?.progress.stopAnimation(nil)
            self?.updateButton()
        }
        updateButton()
    }
}
