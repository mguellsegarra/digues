import AppKit
import Chatmail
import UniformTypeIdentifiers

/// Settings → Profile: name, avatar, bio, primary address, your Invite QR, and Link a Device QR.
@MainActor
final class ProfileSettingsViewController: NSViewController, NSTextFieldDelegate {
    private let model: AppModel
    private var phaseLoop: ObservationLoop?
    private var loadTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var photoTask: Task<Void, Never>?
    private var loadedAccountId: Int?

    /// Last successfully loaded profile values; only fields changed from these are written back.
    private var profile: SettingsProfile?
    private var originalName = ""
    private var originalBio: String?

    private let contentContainer = NSView()
    private let unavailableLabel = NSTextField(labelWithString: String(localized: "Create or sign in to a profile first."))

    private let avatarView = AvatarView()
    private let changePhotoButton = NSButton()
    private let removePhotoButton = NSButton()
    private let addressField = NSTextField(labelWithString: "")
    private let copyAddressButton = NSButton()
    private let nameField = NSTextField()
    private let bioField = NSTextField()
    private let saveButton = NSButton()
    private let statusLabel = NSTextField(labelWithString: "")
    private let inviteQRButton = NSButton()
    private let linkDeviceButton = NSButton()

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = NSSize(width: 540, height: 348)
    }

    required init?(coder: NSCoder) { nil }

    isolated deinit {
        phaseLoop?.cancel()
        loadTask?.cancel()
        saveTask?.cancel()
        photoTask?.cancel()
    }

    override func loadView() {
        let root = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))

        unavailableLabel.font = MacTypography.body
        unavailableLabel.textColor = .secondaryLabelColor
        unavailableLabel.alignment = .center
        unavailableLabel.translatesAutoresizingMaskIntoConstraints = false
        unavailableLabel.isHidden = true

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(contentContainer)
        root.addSubview(unavailableLabel)

        buildContent()

        NSLayoutConstraint.activate([
            contentContainer.topAnchor.constraint(equalTo: root.topAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            unavailableLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            unavailableLabel.centerYAnchor.constraint(equalTo: root.centerYAnchor),
        ])

        view = root
        phaseLoop = ObservationLoop { [weak self] in self?.observePhase() }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        // Returning from a QR page keeps edits the user has not saved yet.
        if profile != nil, nameField.stringValue == originalName, bioField.stringValue == originalBio ?? "" { reloadProfile() }
    }

    private func buildContent() {
        avatarView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            avatarView.widthAnchor.constraint(equalToConstant: 72),
            avatarView.heightAnchor.constraint(equalToConstant: 72),
        ])

        changePhotoButton.title = String(localized: "Set Photo…")
        changePhotoButton.bezelStyle = .push
        changePhotoButton.target = self
        changePhotoButton.action = #selector(choosePhoto)

        removePhotoButton.title = String(localized: "Remove")
        removePhotoButton.bezelStyle = .push
        removePhotoButton.target = self
        removePhotoButton.action = #selector(removePhoto)

        addressField.font = .systemFont(ofSize: 12)
        addressField.textColor = .secondaryLabelColor
        addressField.isSelectable = true
        addressField.lineBreakMode = .byTruncatingMiddle

        copyAddressButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: String(localized: "Copy"))
        copyAddressButton.symbolConfiguration = .init(pointSize: 12, weight: .regular)
        copyAddressButton.isBordered = false
        copyAddressButton.toolTip = String(localized: "Copy Address")
        copyAddressButton.target = self
        copyAddressButton.action = #selector(copyAddress)

        let addressRow = NSStackView(views: [addressField, copyAddressButton])
        addressRow.orientation = .horizontal
        addressRow.alignment = .centerY
        addressRow.spacing = 6

        let photoButtons = NSStackView(views: [changePhotoButton, removePhotoButton])
        photoButtons.orientation = .horizontal
        photoButtons.spacing = 8

        let headerRight = NSStackView(views: [photoButtons, addressRow])
        headerRight.orientation = .vertical
        headerRight.alignment = .leading
        headerRight.spacing = 8

        let topRow = NSStackView(views: [avatarView, headerRight])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 16

        nameField.placeholderString = String(localized: "Display name")
        nameField.delegate = self

        bioField.placeholderString = String(localized: "A few words about you")
        bioField.usesSingleLineMode = false
        bioField.lineBreakMode = .byWordWrapping
        bioField.cell?.wraps = true
        bioField.cell?.isScrollable = false
        bioField.delegate = self
        bioField.translatesAutoresizingMaskIntoConstraints = false
        bioField.heightAnchor.constraint(equalToConstant: 58).isActive = true

        let grid = NSGridView(views: [
            [fieldLabel(String(localized: "Name:")), nameField],
            [fieldLabel(String(localized: "Bio:")), bioField],
        ])
        grid.rowSpacing = 12
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = 72
        grid.row(at: 1).yPlacement = .top

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor

        saveButton.title = String(localized: "Save Changes")
        saveButton.bezelStyle = .push
        saveButton.keyEquivalent = "\r"
        saveButton.target = self
        saveButton.action = #selector(saveChanges)

        let saveRow = NSStackView(views: [statusLabel, NSView(), saveButton])
        saveRow.orientation = .horizontal
        saveRow.alignment = .centerY

        let divider = NSBox()
        divider.boxType = .separator

        inviteQRButton.title = String(localized: "Your Invite QR…")
        inviteQRButton.image = NSImage(systemSymbolName: "qrcode", accessibilityDescription: nil)
        inviteQRButton.imagePosition = .imageLeading
        inviteQRButton.bezelStyle = .push
        inviteQRButton.target = self
        inviteQRButton.action = #selector(showInviteQR)

        linkDeviceButton.title = String(localized: "Link a Device…")
        linkDeviceButton.image = NSImage(systemSymbolName: "laptopcomputer.and.iphone", accessibilityDescription: nil)
        linkDeviceButton.imagePosition = .imageLeading
        linkDeviceButton.bezelStyle = .push
        linkDeviceButton.target = self
        linkDeviceButton.action = #selector(showLinkDevice)

        let qrRow = NSStackView(views: [inviteQRButton, linkDeviceButton])
        qrRow.orientation = .horizontal
        qrRow.distribution = .fillEqually
        qrRow.spacing = 10

        let stack = NSStackView(views: [topRow, grid, saveRow, divider, qrRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentContainer.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor, constant: -28),
            topRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            grid.widthAnchor.constraint(equalTo: stack.widthAnchor),
            saveRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            divider.widthAnchor.constraint(equalTo: stack.widthAnchor),
            qrRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
    }

    private func fieldLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = MacTypography.body
        label.textColor = .labelColor
        return label
    }

    private var activeAccountId: Int? {
        if case .ready(let accountId) = model.phase { accountId } else { nil }
    }

    private func observePhase() {
        linkDeviceButton.isEnabled = model.calls.call == nil
        let id = activeAccountId
        let hasProfile = id != nil && model.client != nil
        contentContainer.isHidden = !hasProfile
        unavailableLabel.isHidden = hasProfile
        if id != loadedAccountId {
            reloadProfile()
        }
    }

    private func reloadProfile() {
        loadTask?.cancel()
        guard let accountId = activeAccountId, let client = model.client else {
            loadedAccountId = nil
            profile = nil
            return
        }
        loadedAccountId = accountId
        loadTask = Task { [weak self] in
            let loaded = await SettingsProfile.load(client, accountId: accountId)
            guard let self, !Task.isCancelled, self.activeAccountId == accountId else { return }
            self.profile = loaded
            self.originalName = loaded.name
            self.originalBio = loaded.bio
            self.nameField.stringValue = loaded.name
            self.bioField.stringValue = loaded.bio ?? ""
            self.addressField.stringValue = loaded.address.isEmpty ? String(localized: "Offline profile") : loaded.address
            self.copyAddressButton.isHidden = loaded.address.isEmpty
            self.changePhotoButton.title =
                loaded.avatarPath != nil ? String(localized: "Change Photo…") : String(localized: "Set Photo…")
            self.removePhotoButton.isEnabled = loaded.avatarPath != nil
            self.avatarView.showProfile(
                id: accountId, name: loaded.name, coreColor: loaded.color, picture: loaded.avatarPath)
            self.statusLabel.stringValue = ""
            self.updateSaveButton()
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        statusLabel.stringValue = ""
        updateSaveButton()
    }

    private func updateSaveButton() {
        let changes = SettingsProfile.changedConfig(
            originalName: originalName,
            originalBio: originalBio,
            draftName: nameField.stringValue,
            draftBio: bioField.stringValue)
        let hasName = !nameField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
        saveButton.isEnabled = saveTask == nil && profile != nil && hasName && !changes.isEmpty
    }

    @objc private func saveChanges() {
        guard let accountId = activeAccountId, let client = model.client, saveTask == nil else { return }
        let draftName = nameField.stringValue
        let draftBio = bioField.stringValue
        let changes = SettingsProfile.changedConfig(
            originalName: originalName, originalBio: originalBio, draftName: draftName, draftBio: draftBio)
        guard !changes.isEmpty else { return }
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.stringValue = String(localized: "Saving…")
        saveTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.saveTask = nil
                self.updateSaveButton()
            }
            do {
                try await client.batchSetConfig(accountId: accountId, config: changes)
                guard !Task.isCancelled, self.activeAccountId == accountId else { return }
                if let savedName = changes["displayname"] ?? nil {
                    self.originalName = savedName
                    self.nameField.stringValue = savedName
                    self.profile?.name = savedName
                }
                if let savedBio = changes["selfstatus"] ?? nil {
                    self.originalBio = savedBio
                    self.bioField.stringValue = savedBio
                    self.profile?.bio = savedBio
                }
                if let profile = self.profile {
                    self.avatarView.showProfile(
                        id: accountId, name: profile.name, coreColor: profile.color, picture: profile.avatarPath)
                }
                self.statusLabel.textColor = .secondaryLabelColor
                self.statusLabel.stringValue = String(localized: "Saved")
            } catch {
                guard !Task.isCancelled else { return }
                self.statusLabel.textColor = .systemRed
                self.statusLabel.stringValue = error.localizedDescription
            }
        }
        updateSaveButton()
    }

    @objc private func choosePhoto() {
        guard let window = view.window, let accountId = activeAccountId, let client = model.client else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            self.photoTask?.cancel()
            self.photoTask = Task { [weak self] in
                guard let self else { return }
                guard let temp = await Self.prepareAvatarJPEG(from: url) else {
                    self.statusLabel.textColor = .systemRed
                    self.statusLabel.stringValue = String(localized: "Couldn't read that image.")
                    return
                }
                defer { try? FileManager.default.removeItem(at: temp) }
                do {
                    try await client.setConfig(accountId: accountId, key: "selfavatar", value: temp.path)
                    guard !Task.isCancelled, self.activeAccountId == accountId else { return }
                    self.reloadProfile()
                } catch {
                    guard !Task.isCancelled else { return }
                    self.statusLabel.textColor = .systemRed
                    self.statusLabel.stringValue = error.localizedDescription
                }
            }
        }
    }

    @concurrent static func prepareAvatarJPEG(from url: URL) async -> URL? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 800,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return await prepareAvatarJPEG(from: cg)
    }

    @concurrent static func prepareAvatarJPEG(from cg: CGImage) async -> URL? {
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else { return nil }
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("selfavatar-\(UUID().uuidString).jpg")
        do {
            try jpeg.write(to: dest)
            return dest
        } catch {
            return nil
        }
    }

    @objc private func removePhoto() {
        guard let accountId = activeAccountId, let client = model.client else { return }
        photoTask?.cancel()
        photoTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await client.setConfig(accountId: accountId, key: "selfavatar", value: "")
                guard !Task.isCancelled, self.activeAccountId == accountId else { return }
                self.reloadProfile()
            } catch {
                guard !Task.isCancelled else { return }
                self.statusLabel.textColor = .systemRed
                self.statusLabel.stringValue = error.localizedDescription
            }
        }
    }

    @objc private func copyAddress() {
        guard let address = profile?.address, !address.isEmpty else { return }
        SystemActions.copy(address)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.stringValue = String(localized: "Address copied")
    }

    @objc private func showInviteQR() {
        guard let pane = parent as? SettingsDetailViewController else { return }
        showQR(
            .profileInvite(onScan: { [weak pane, weak model] in
                pane?.presentAsSheet(QRScannerViewController { [weak model] code in model?.handleScanned(code) })
            }))
    }

    @objc private func showLinkDevice() {
        guard model.calls.call == nil else { return }
        showQR(.linkDevice(model))
    }

    private func showQR(_ mode: QRCodeSheetController.Mode) {
        guard let accountId = activeAccountId, let client = model.client, let pane = parent as? SettingsDetailViewController
        else {
            return
        }
        let page = QRCodeSheetController(client: client, accountId: accountId, mode: mode, embedded: true)
        pane.push(page, title: page.pageTitle)
    }
}
