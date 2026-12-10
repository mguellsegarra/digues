import AppKit
import Chatmail
import UserNotifications

// MARK: - Notifications Settings Tab

@MainActor
final class NotificationsSettingsViewController: NSViewController {
    private let onBadgePreferenceChanged: (() -> Void)?

    private let permissionLabel = NSTextField(labelWithString: "")
    private let permissionButton = NSButton()
    private let enabledCheck = NSButton(
        checkboxWithTitle: String(localized: "Show notifications for incoming messages"), target: nil, action: nil)
    private let previewCheck = NSButton(checkboxWithTitle: String(localized: "Show message preview"), target: nil, action: nil)
    private let soundCheck = NSButton(checkboxWithTitle: String(localized: "Play notification sound"), target: nil, action: nil)
    private let badgeCheck = NSButton(
        checkboxWithTitle: String(localized: "Show unread count on Dock icon"), target: nil, action: nil)
    private var currentAuthStatus: UNAuthorizationStatus = .notDetermined

    init(onBadgePreferenceChanged: (() -> Void)? = nil) {
        self.onBadgePreferenceChanged = onBadgePreferenceChanged
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 540, height: 270)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))

        permissionLabel.font = MacTypography.body
        permissionLabel.textColor = .secondaryLabelColor

        permissionButton.bezelStyle = .push
        permissionButton.target = self
        permissionButton.action = #selector(permissionButtonTapped)

        let permissionRow = NSStackView(views: [permissionLabel, NSView(), permissionButton])
        permissionRow.orientation = .horizontal
        permissionRow.alignment = .centerY

        let divider = NSBox()
        divider.boxType = .separator

        enabledCheck.target = self
        enabledCheck.action = #selector(enabledChanged)
        previewCheck.target = self
        previewCheck.action = #selector(previewChanged)
        soundCheck.target = self
        soundCheck.action = #selector(soundChanged)
        badgeCheck.target = self
        badgeCheck.action = #selector(badgeChanged)

        let note = NSTextField(
            wrappingLabelWithString: String(
                localized: "Muted chats stay silent and are excluded from the Dock badge."))
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [permissionRow, divider, enabledCheck, previewCheck, soundCheck, badgeCheck, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -28),
            permissionRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            divider.widthAnchor.constraint(equalTo: stack.widthAnchor),
            note.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        view = root
        syncControls()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        syncControls()
        refreshPermissionStatus()
    }

    private func syncControls() {
        let enabled = NotificationPreferences.isEnabled()
        enabledCheck.state = enabled ? .on : .off
        previewCheck.state = NotificationPreferences.showsPreview() ? .on : .off
        soundCheck.state = NotificationPreferences.playsSound() ? .on : .off
        badgeCheck.state = NotificationPreferences.showsBadge() ? .on : .off
        previewCheck.isEnabled = enabled
        soundCheck.isEnabled = enabled
    }

    private func refreshPermissionStatus() {
        guard AppModel.supportsUserNotifications else {
            permissionLabel.stringValue = String(localized: "System notifications require the app bundle.")
            permissionButton.isHidden = true
            return
        }
        Task { [weak self] in
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            guard let self else { return }
            self.currentAuthStatus = settings.authorizationStatus
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                self.permissionLabel.stringValue = String(localized: "Notifications are allowed in System Settings.")
                self.permissionButton.title = String(localized: "System Settings…")
                self.permissionButton.isHidden = false
            case .denied:
                self.permissionLabel.stringValue = String(localized: "Notifications are turned off in System Settings.")
                self.permissionButton.title = String(localized: "Open System Settings…")
                self.permissionButton.isHidden = false
            case .notDetermined:
                self.permissionLabel.stringValue = String(localized: "Notification permission has not been granted yet.")
                self.permissionButton.title = String(localized: "Allow Notifications")
                self.permissionButton.isHidden = false
            @unknown default:
                self.permissionButton.isHidden = true
            }
        }
    }

    @objc private func permissionButtonTapped() {
        if currentAuthStatus == .notDetermined {
            Task { [weak self] in
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                self?.refreshPermissionStatus()
            }
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            SystemActions.open(url)
        }
    }

    @objc private func enabledChanged() {
        NotificationPreferences.setEnabled(enabledCheck.state == .on)
        syncControls()
    }

    @objc private func previewChanged() {
        NotificationPreferences.setShowsPreview(previewCheck.state == .on)
    }

    @objc private func soundChanged() {
        NotificationPreferences.setPlaysSound(soundCheck.state == .on)
    }

    @objc private func badgeChanged() {
        NotificationPreferences.setShowsBadge(badgeCheck.state == .on)
        onBadgePreferenceChanged?()
    }
}

// MARK: - Privacy Settings Tab

@MainActor
final class PrivacySettingsViewController: NSViewController, NSTextFieldDelegate {
    private let model: AppModel
    private var phaseLoop: ObservationLoop?
    private var loadTask: Task<Void, Never>?
    private var readReceiptsTask: Task<Void, Never>?
    private var loadedAccountId: Int?
    /// Last successfully read core value; nil until read so a failed read is never saved back.
    private var loadedReadReceipts: Bool?
    private var originalKlipyKey = ""
    private var originalGiphyKey = ""

    private var filterDownload: Task<Void, Never>?
    private lazy var filterButton = NSButton(
        title: String(localized: "Custom filter list"), target: self, action: #selector(editFilter))
    private lazy var cleanLinksCheck = NSButton(
        checkboxWithTitle: String(localized: "Remove tracking from pasted links"), target: self,
        action: #selector(cleanLinksToggled))
    private let readReceiptsCheck = NSButton(checkboxWithTitle: String(localized: "Send read receipts"), target: nil, action: nil)
    private let readReceiptsNote = NSTextField(
        wrappingLabelWithString: String(localized: "Let contacts know when you have read their messages."))
    private let linkPreviewsCheck = NSButton(checkboxWithTitle: String(localized: "Link Previews"), target: nil, action: nil)
    private let linkPreviewsNote = NSTextField(
        wrappingLabelWithString: String(
            localized:
                "Previews are generated on this device. To build one, Digues contacts the linked website, which can see your IP address."
        ))
    private let klipyField = NSSecureTextField()
    private let giphyField = NSSecureTextField()
    private let gifNote = NSTextField(
        wrappingLabelWithString: String(
            localized:
                "Type @gif or @pic and a search in a chat. GIF searches go from this device to KLIPY or GIPHY, using the key you add here instead of the built-in one; picture searches go to Openverse."
        ))
    private let saveKeysButton = NSButton()
    private let statusLabel = NSTextField(labelWithString: "")

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 540, height: 390)
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit {
        phaseLoop?.cancel()
        loadTask?.cancel()
        readReceiptsTask?.cancel()
    }

    override func loadView() {
        let root = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))

        readReceiptsCheck.target = self
        readReceiptsCheck.action = #selector(readReceiptsToggled)
        readReceiptsCheck.isEnabled = false
        readReceiptsNote.font = .systemFont(ofSize: 11)
        readReceiptsNote.textColor = .secondaryLabelColor

        linkPreviewsCheck.target = self
        linkPreviewsCheck.action = #selector(linkPreviewsToggled)
        linkPreviewsNote.font = .systemFont(ofSize: 11)
        linkPreviewsNote.textColor = .secondaryLabelColor

        let divider = NSBox()
        divider.boxType = .separator

        let gifHeading = NSTextField(labelWithString: String(localized: "GIF Search"))
        gifHeading.font = .systemFont(ofSize: 13, weight: .semibold)

        klipyField.placeholderString = String(localized: "Optional")
        klipyField.delegate = self
        giphyField.placeholderString = String(localized: "Optional")
        giphyField.delegate = self

        let grid = NSGridView(views: [
            [formLabel(String(localized: "KLIPY API Key:")), klipyField],
            [formLabel(String(localized: "GIPHY API Key:")), giphyField],
        ])
        grid.rowSpacing = 10
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = 110

        gifNote.font = .systemFont(ofSize: 11)
        gifNote.textColor = .secondaryLabelColor

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor

        saveKeysButton.title = String(localized: "Save Keys")
        saveKeysButton.bezelStyle = .push
        saveKeysButton.target = self
        saveKeysButton.action = #selector(saveKeys)

        let footerRow = NSStackView(views: [statusLabel, NSView(), saveKeysButton])
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY

        let cleanRow = NSStackView(views: [cleanLinksCheck, filterButton])
        cleanRow.spacing = 8
        let stack = NSStackView(views: [
            readReceiptsCheck, readReceiptsNote, cleanRow, linkPreviewsCheck, linkPreviewsNote,
            divider, gifHeading, grid, gifNote, footerRow,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(14, after: readReceiptsNote)
        stack.setCustomSpacing(16, after: linkPreviewsNote)
        stack.setCustomSpacing(14, after: divider)
        stack.setCustomSpacing(12, after: gifNote)
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -28),
            readReceiptsNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            linkPreviewsNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            divider.widthAnchor.constraint(equalTo: stack.widthAnchor),
            grid.widthAnchor.constraint(equalTo: stack.widthAnchor),
            gifNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            footerRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        view = root
        phaseLoop = ObservationLoop { [weak self] in self?.observePhase() }
        reloadValues()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        reloadValues()
    }

    private func formLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = MacTypography.body
        return label
    }

    private var activeAccountId: Int? {
        if case .ready(let accountId) = model.phase { accountId } else { nil }
    }

    private func observePhase() {
        if activeAccountId != loadedAccountId {
            reloadValues()
        }
    }

    private func reloadValues() {
        cleanLinksCheck.state = UserDefaults.standard.bool(forKey: PastedLinkCleaner.preferenceKey) ? .on : .off
        filterButton.isEnabled = cleanLinksCheck.state == .on && filterDownload == nil
        linkPreviewsCheck.state = PrivacyPreferences.linkPreviewsEnabled() ? .on : .off
        originalKlipyKey = PrivacyPreferences.klipyKey()
        originalGiphyKey = PrivacyPreferences.giphyKey()
        klipyField.stringValue = originalKlipyKey
        giphyField.stringValue = originalGiphyKey
        statusLabel.stringValue = ""
        updateSaveKeysButton()

        loadTask?.cancel()
        loadedReadReceipts = nil
        readReceiptsCheck.isEnabled = false
        guard let accountId = activeAccountId, let client = model.client else {
            loadedAccountId = nil
            return
        }
        loadedAccountId = accountId
        loadTask = Task { [weak self] in
            let value = await PrivacyPreferences.loadReadReceipts(client, accountId: accountId)
            guard let self, !Task.isCancelled, self.activeAccountId == accountId else { return }
            self.loadedReadReceipts = value
            if let value {
                self.readReceiptsCheck.state = value ? .on : .off
                self.readReceiptsCheck.isEnabled = true
            }
        }
    }

    @objc private func readReceiptsToggled() {
        guard let accountId = activeAccountId, let client = model.client, let previous = loadedReadReceipts else { return }
        let next = readReceiptsCheck.state == .on
        guard next != previous else { return }
        readReceiptsCheck.isEnabled = false
        readReceiptsTask?.cancel()
        readReceiptsTask = Task { [weak self] in
            guard let self else { return }
            defer { self.readReceiptsCheck.isEnabled = true }
            do {
                try await PrivacyPreferences.saveReadReceipts(next, client: client, accountId: accountId)
                guard !Task.isCancelled, self.activeAccountId == accountId else { return }
                self.loadedReadReceipts = next
                self.statusLabel.textColor = .secondaryLabelColor
                self.statusLabel.stringValue = String(localized: "Saved")
            } catch {
                guard !Task.isCancelled else { return }
                self.readReceiptsCheck.state = previous ? .on : .off
                self.statusLabel.textColor = .systemRed
                self.statusLabel.stringValue = error.localizedDescription
            }
        }
    }

    @objc private func editFilter() {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Custom filter list")
        alert.informativeText = String(localized: "Enter a $removeparam list URL, or clear it to use the built-in rules.")
        let field = NSTextField(string: TrackingFilterStore.shared.address)
        field.frame.size = NSSize(width: 360, height: 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: String(localized: "Apply"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            filterButton.isEnabled = false
            statusLabel.stringValue = String(localized: "Downloading…")
            filterDownload = Task {
                defer {
                    filterDownload = nil
                    filterButton.isEnabled = cleanLinksCheck.state == .on
                }
                do {
                    try await TrackingFilterStore.shared.apply(field.stringValue, model: model)
                    statusLabel.stringValue = ""
                } catch { statusLabel.stringValue = error.localizedDescription }
            }
        }
    }

    @objc private func cleanLinksToggled() {
        filterButton.isEnabled = cleanLinksCheck.state == .on && filterDownload == nil
        UserDefaults.standard.set(cleanLinksCheck.state == .on, forKey: PastedLinkCleaner.preferenceKey)
    }

    @objc private func linkPreviewsToggled() {
        let on = linkPreviewsCheck.state == .on
        PrivacyPreferences.setLinkPreviewsEnabled(on)
        if !on { LinkPreviewStore.cancelAll() }
    }

    func controlTextDidChange(_ obj: Notification) {
        statusLabel.stringValue = ""
        updateSaveKeysButton()
    }

    private func updateSaveKeysButton() {
        let changed = klipyField.stringValue != originalKlipyKey || giphyField.stringValue != originalGiphyKey
        saveKeysButton.isEnabled = changed
    }

    @objc private func saveKeys() {
        let newKlipy = klipyField.stringValue.trimmingCharacters(in: .whitespaces)
        let newGiphy = giphyField.stringValue.trimmingCharacters(in: .whitespaces)
        var saved = true
        if klipyField.stringValue != originalKlipyKey {
            if PrivacyPreferences.setKlipyKey(newKlipy) {
                originalKlipyKey = newKlipy
                klipyField.stringValue = newKlipy
            } else {
                saved = false
            }
        }
        if giphyField.stringValue != originalGiphyKey {
            if PrivacyPreferences.setGiphyKey(newGiphy) {
                originalGiphyKey = newGiphy
                giphyField.stringValue = newGiphy
            } else {
                saved = false
            }
        }
        statusLabel.textColor = saved ? .secondaryLabelColor : .systemRed
        statusLabel.stringValue = saved ? String(localized: "Saved") : String(localized: "Couldn’t save the key in the Keychain")
        updateSaveKeysButton()
    }
}
