import AppKit
import UniformTypeIdentifiers

/// The panel belongs to the profile that opened it, even if a different profile finishes loading meanwhile.
enum BackupOperation: Equatable {
    case export(Int)
    case restore(AppModel.Phase)

    func canStart(in phase: AppModel.Phase, settingUp: Bool) -> Bool {
        guard !settingUp else { return false }
        switch self {
        case .export(let id): return phase == .ready(accountId: id)
        case .restore(let original): return original == phase && (phase == .onboarding || phase.accountID != nil)
        }
    }
}

private extension AppModel.Phase {
    var accountID: Int? { if case .ready(let id) = self { id } else { nil } }
}

@MainActor
final class BackupSettingsViewController: NSViewController {
    private let model: AppModel
    private lazy var iCloud = NSButton(
        checkboxWithTitle: String(localized: "Back up this profile to iCloud"), target: self, action: #selector(toggleICloud))
    private let iCloudStatus = NSTextField(wrappingLabelWithString: "")
    private let iCloudProgress = NSProgressIndicator()
    private lazy var iCloudStatusRow = NSStackView(views: [iCloudStatus, iCloudProgress])
    private lazy var backUpNow = NSButton(
        title: String(localized: "Back Up Now"), target: self, action: #selector(runBackUpNow))
    private let iCloudError = NSTextField(wrappingLabelWithString: "")
    private let iCloudNote = NSTextField(wrappingLabelWithString: "")
    private var savingToICloud = false
    private var iCloudErrorText: String?
    private var uploadState: ICloudProfile.UploadState?
    private var uploadCheckTask: Task<Void, Never>?
    private var lastObservedRevision = -1

    private lazy var export = NSButton(
        title: String(localized: "Save Backup File…"), target: self, action: #selector(save))
    private let lastBackup = NSTextField(wrappingLabelWithString: "")
    private let fileStatus = NSTextField(wrappingLabelWithString: "")

    private lazy var show = NSButton(title: String(localized: "Show Recovery Key"), target: self, action: #selector(reveal))
    private lazy var hide = NSButton(title: String(localized: "Hide Recovery Key"), target: self, action: #selector(conceal))
    private lazy var copy = NSButton(title: String(localized: "Copy"), target: self, action: #selector(copyKey))
    private let keyLabel = BackupSettingsViewController.keyLabel()
    private lazy var keyRow = NSStackView(views: [keyLabel, copy])

    private lazy var restore = NSButton(
        title: String(localized: "Restore from Backup File…"), target: self, action: #selector(open))
    private let restoreStatus = NSTextField(wrappingLabelWithString: "")

    private var task: Task<Void, Never>?
    private var saving = false
    /// Quitting waits for this, so the unencrypted archive never outlives the app in temporary storage.
    private(set) static var runningExport: Task<Void, Never>?
    /// Holds unencrypted archives only; attachments refuse anything inside it.
    nonisolated static let exportRoot = FileManager.default.temporaryDirectory.appending(path: "Digues-backup")
    private var observation: ObservationLoop?

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let stack = SettingsForm()

        // Section 1: iCloud Backup
        stack.heading(String(localized: "iCloud Backup"))
        stack.addArrangedSubview(iCloud)
        iCloudStatus.font = .preferredFont(forTextStyle: .subheadline)
        iCloudStatus.textColor = .secondaryLabelColor
        iCloudProgress.style = .spinning
        iCloudProgress.controlSize = .small
        iCloudProgress.isDisplayedWhenStopped = false
        iCloudStatusRow.orientation = .horizontal
        iCloudStatusRow.alignment = .centerY
        iCloudStatusRow.spacing = 8
        stack.addArrangedSubview(iCloudStatusRow)
        stack.addArrangedSubview(backUpNow)
        iCloudError.font = .preferredFont(forTextStyle: .subheadline)
        iCloudError.textColor = .systemRed
        iCloudError.isHidden = true
        stack.addArrangedSubview(iCloudError)
        iCloudNote.font = .preferredFont(forTextStyle: .subheadline)
        iCloudNote.textColor = .secondaryLabelColor
        stack.addArrangedSubview(iCloudNote)
        stack.setCustomSpacing(24, after: iCloudNote)

        // Section 2: Backup File
        stack.heading(String(localized: "Backup File"))
        stack.addArrangedSubview(export)
        lastBackup.font = .preferredFont(forTextStyle: .subheadline)
        lastBackup.textColor = .secondaryLabelColor
        stack.addArrangedSubview(lastBackup)
        fileStatus.font = .preferredFont(forTextStyle: .subheadline)
        fileStatus.textColor = .systemRed
        fileStatus.isHidden = true
        stack.addArrangedSubview(fileStatus)
        stack.note(
            String(
                localized:
                    "Saves a .tar file you can keep in Files, on a computer, or anywhere else. Chats and contacts in it are locked with your recovery key. Photos and files are not, so keep it somewhere private."
            ))
        stack.arrangedSubviews.last.map { stack.setCustomSpacing(24, after: $0) }

        // Section 3: Recovery Key
        stack.heading(String(localized: "Recovery Key"))
        show.image = NSImage(systemSymbolName: "key", accessibilityDescription: nil)
        show.imagePosition = .imageLeading
        hide.image = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: nil)
        hide.imagePosition = .imageLeading
        keyRow.spacing = 16
        keyRow.isHidden = true
        hide.isHidden = true
        for view in [show, keyRow, hide] { stack.addArrangedSubview(view) }
        stack.note(
            String(
                localized:
                    "You need this key to restore a backup file. It's kept only on this Mac, so save a copy in a password manager or write it down. iCloud Backup doesn't use it."
            ))
        stack.arrangedSubviews.last.map { stack.setCustomSpacing(24, after: $0) }

        // Section 4: Restore
        stack.heading(String(localized: "Restore"))
        stack.addArrangedSubview(restore)
        stack.addArrangedSubview(restoreStatus)

        view = stack.page()
        showLastBackup()
        observation = ObservationLoop { [weak self] in self?.sync() }
        refreshUploadState()
    }

    private var address: String? {
        guard let id = model.phase.accountID else { return nil }
        return model.profiles.profiles.first { $0.id == id }.flatMap { $0.address.isEmpty ? nil : $0.address }
    }

    private var isBackingUpToICloud: Bool {
        savingToICloud || (model.phase.accountID != nil && model.iCloudBackupAccountId == model.phase.accountID)
    }

    private func sync() {
        let revision = model.iCloudBackupRevision
        if lastObservedRevision != -1, lastObservedRevision != revision {
            lastObservedRevision = revision
            refreshUploadState()
        } else {
            lastObservedRevision = revision
        }
        let idle = task == nil && !model.isSettingUp
        let saved = address.flatMap { ICloudProfile.load($0) }
        let localStatus = address.map { ICloudProfile.localStatus(for: $0) } ?? ICloudProfile.LocalStatus()
        let backingUp = isBackingUpToICloud

        export.isEnabled = idle && model.phase.accountID != nil && address != nil
        export.title = saving ? String(localized: "Saving…") : String(localized: "Save Backup File…")
        show.isEnabled = address != nil

        iCloud.isEnabled = address != nil && !backingUp && !model.isSettingUp
        if !backingUp { iCloud.state = saved != nil ? .on : .off }
        let isOn = iCloud.state == .on

        if backingUp {
            iCloudStatus.stringValue = String(localized: "Backing Up…")
            iCloudStatusRow.isHidden = false
            iCloudProgress.startAnimation(nil)
        } else if let saved, !saved.isLegacy {
            iCloudProgress.stopAnimation(nil)
            var parts: [String] = []
            if saved.hasValidBackupDate {
                parts.append(String(localized: "Last backup: \(ICloudProfile.formattedBackupDate(saved.updatedAt))"))
            }
            if let device = saved.deviceName, !device.isEmpty { parts.append(device) }
            if let bytes = saved.byteCount { parts.append(ICloudProfile.formattedByteCount(bytes)) }
            iCloudStatus.stringValue = parts.joined(separator: " · ")
            iCloudStatusRow.isHidden = parts.isEmpty
        } else {
            iCloudProgress.stopAnimation(nil)
            iCloudStatusRow.isHidden = true
        }

        backUpNow.isHidden = !(isOn && saved != nil)
        backUpNow.isEnabled = idle && !backingUp && model.calls.call == nil && address != nil

        let errorMessage = iCloudErrorText ?? localStatus.lastError
        if let errorMessage, !errorMessage.isEmpty {
            iCloudError.stringValue = String(localized: "Last backup failed: \(errorMessage)")
            iCloudError.isHidden = false
        } else {
            iCloudError.stringValue = ""
            iCloudError.isHidden = true
        }

        if !ICloudProfile.isICloudDriveAvailable {
            iCloudNote.stringValue = ICloudProfile.BackupError.iCloudUnavailable.localizedDescription
            iCloudNote.textColor = .secondaryLabelColor
        } else if uploadState == .storageFull {
            iCloudNote.stringValue = String(
                localized: "Your iCloud storage is full, so the latest backup hasn't been uploaded.")
            iCloudNote.textColor = .systemOrange
        } else if case .error(let uploadErr) = uploadState {
            iCloudNote.stringValue = String(localized: "Last backup failed: \(uploadErr)")
            iCloudNote.textColor = .systemRed
        } else if uploadState == .missing, isOn {
            iCloudNote.stringValue = ICloudProfile.BackupError.backupFileMissing.localizedDescription
            iCloudNote.textColor = .systemOrange
        } else if uploadState == .uploading {
            iCloudNote.stringValue = String(localized: "Uploading to iCloud…")
            iCloudNote.textColor = .secondaryLabelColor
        } else if isOn {
            iCloudNote.stringValue = String(
                localized:
                    "Digues backs up about once a day while it's open. The whole backup is encrypted and doesn't need your recovery key."
            )
            iCloudNote.textColor = .secondaryLabelColor
        } else {
            iCloudNote.stringValue = String(
                localized:
                    "Keeps an encrypted copy of your profile, chats, and media in iCloud Drive, so you can restore it on a new iPhone or Mac signed in to your Apple Account. It uses your iCloud storage. Anyone who can get into your Apple Account could also restore it."
            )
            iCloudNote.textColor = .secondaryLabelColor
        }

        restore.isEnabled = idle && BackupOperation.restore(model.phase).canStart(in: model.phase, settingUp: false)
    }

    private func refreshUploadState() {
        uploadCheckTask?.cancel()
        guard let saved = address.flatMap({ ICloudProfile.load($0) }), !saved.isLegacy else {
            uploadState = nil
            sync()
            return
        }
        uploadCheckTask = Task { [weak self] in
            let state = await ICloudProfile.uploadState(for: saved)
            guard !Task.isCancelled, let self else { return }
            self.uploadState = state
            self.sync()
        }
    }

    private func reportFile(_ text: String, isError: Bool = true) {
        fileStatus.stringValue = text
        fileStatus.textColor = isError ? .systemRed : .secondaryLabelColor
        fileStatus.isHidden = text.isEmpty
    }

    private func showLastBackup() {
        let date = address.flatMap { RecoveryKey.lastBackup(for: $0) }
        let formatted = date.map { ICloudProfile.formattedBackupDate($0) } ?? String(localized: "Never")
        lastBackup.stringValue = String(localized: "Last saved: \(formatted)")
    }

    @objc private func reveal() {
        Task {
            do {
                try await DeviceOwner.confirm(String(localized: "Show the recovery key for your backups"))
            } catch {
                return  // Cancelled or refused: the key stays hidden.
            }
            guard let address, let key = RecoveryKey.key(for: address) else {
                reportFile(String(localized: "The recovery key couldn't be saved on this Mac."))
                return
            }
            keyLabel.stringValue = key
            copy.title = String(localized: "Copy")
            setKeyShown(true)
        }
    }

    @objc private func toggleICloud() {
        guard let address, let accountId = model.phase.accountID else { return sync() }
        guard iCloud.state == .on else { return confirmICloudRemoval(address) }
        runICloudBackup(accountId: accountId)
    }

    @objc private func runBackUpNow() {
        guard let accountId = model.phase.accountID else { return }
        runICloudBackup(accountId: accountId)
    }

    private func runICloudBackup(accountId: Int) {
        savingToICloud = true
        iCloudErrorText = nil
        sync()
        Task {
            do {
                if try await !model.backUpToICloud(accountId: accountId) {
                    iCloudErrorText = ICloudProfile.refusedMessage
                }
            } catch {
                iCloudErrorText = error.localizedDescription
            }
            savingToICloud = false
            sync()
            refreshUploadState()
        }
    }

    private func confirmICloudRemoval(_ address: String) {
        guard let window = view.window else { return sync() }
        let alert = NSAlert()
        alert.messageText = String(localized: "Turn off iCloud Backup?")
        alert.informativeText = String(
            localized:
                "Your profile stays on this Mac, but its encrypted backup in iCloud will be deleted and Digues won't be able to restore it on a new device."
        )
        alert.addButton(withTitle: String(localized: "Turn Off & Delete")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn {
                self?.model.removeICloudBackup(for: address, accountId: self?.model.phase.accountID)
                self?.iCloudErrorText = nil
                self?.uploadState = nil
            }
            self?.sync()
        }
    }

    @objc private func conceal() {
        keyLabel.stringValue = ""
        setKeyShown(false)
    }

    private func setKeyShown(_ shown: Bool) {
        show.isHidden = shown
        keyRow.isHidden = !shown
        hide.isHidden = !shown
    }

    @objc private func copyKey() {
        Self.copy(keyLabel.stringValue)
        copy.title = String(localized: "Copied")
    }

    @objc private func save() {
        guard let id = model.phase.accountID, let address, let window = view.window else { return }
        guard let key = RecoveryKey.key(for: address) else {
            reportFile(String(localized: "The recovery key couldn't be saved on this Mac."))
            return
        }
        Self.chooseDestination(in: window) { [weak self] url in
            guard let self, task == nil else { return }
            reportFile("")
            saving = true
            task = Task {
                defer {
                    task = nil
                    saving = false
                    sync()
                }
                do {
                    try await Self.saveBackup(model: model, accountId: id, key: key, address: address, to: url)
                    reportFile("")
                    showLastBackup()
                } catch is CancellationError {
                    // Another save or a profile change got there first; nothing was written.
                } catch {
                    reportFile(error.localizedDescription)
                }
            }
            sync()
        }
    }

    static func chooseDestination(in window: NSWindow, then save: @escaping @MainActor (URL) -> Void) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: "tar") ?? .archive]
        panel.nameFieldStringValue = "Digues-backup.tar"
        panel.beginSheetModal(for: window) { result in
            guard result == .OK, let url = panel.url else { return }
            save(url)
        }
    }

    /// Saves the profile, locked with `key`, at `destination` and remembers when.
    static func saveBackup(model: AppModel, accountId id: Int, key: String, address: String, to destination: URL) async throws {
        let operation = BackupOperation.export(id)
        // Thrown, not returned: a skipped save must never read as "Backup saved".
        guard runningExport == nil, operation.canStart(in: model.phase, settingUp: model.isSettingUp) else {
            throw CancellationError()
        }
        let job = Task {
            let directory = exportRoot.appending(path: UUID().uuidString)
            do {
                try await create(directory)
                guard operation.canStart(in: model.phase, settingUp: model.isSettingUp) else { throw CancellationError() }
                let file = try await model.exportBackup(accountId: id, to: directory, passphrase: key)
                try await SystemActions.save(file, to: destination)
            } catch {
                await remove(directory)
                throw error
            }
            await remove(directory)
            RecoveryKey.setLastBackup(.now, for: address)
        }
        runningExport = Task { _ = await job.result }
        defer { runningExport = nil }
        try await job.value
    }

    /// Keeps the key on this Mac's clipboard only, never handed to other devices.
    static func copy(_ key: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.setString(key, forType: .string)
    }

    static func keyLabel() -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = .monospacedSystemFont(ofSize: 15, weight: .medium)
        label.isSelectable = true
        label.setAccessibilityLabel(String(localized: "Recovery key"))
        return label
    }

    @objc private func open() {
        guard let window = view.window, task == nil else { return }
        restoreStatus.stringValue = String(localized: "Restoring…")
        task = Task {
            defer { task = nil; sync() }
            do {
                let restored = try await Self.chooseBackup(in: window, model: model)
                restoreStatus.stringValue = restored ? String(localized: "Done") : ""
            } catch {
                restoreStatus.stringValue = error.localizedDescription
            }
        }
        sync()
    }

    @discardableResult
    static func chooseBackup(in window: NSWindow, model: AppModel) async throws -> Bool {
        let phase = model.phase
        let operation = BackupOperation.restore(phase)
        guard operation.canStart(in: phase, settingUp: model.isSettingUp) else { return false }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "tar") ?? .archive]
        let field = keyField()
        panel.accessoryView = field
        panel.isAccessoryViewDisclosed = true
        guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var typed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        while true {
            try Task.checkCancellation()
            guard operation.canStart(in: model.phase, settingUp: model.isSettingUp) else { return false }
            // Backups from before recovery keys used a free-form passphrase; pass that through as typed.
            let passphrase = typed.isEmpty ? nil : RecoveryKey.parse(typed) ?? typed
            do {
                if phase == .onboarding {
                    try await model.importBackup(from: url.path, passphrase: passphrase)
                } else {
                    try await model.addBackupProfile(from: url.path, passphrase: passphrase)
                }
                return true
            } catch let error where RecoveryKey.isWrongKey(error) {
                // The file stays for another try; a second wrong key says so instead of core's text.
                guard let next = await askKey(in: window, wrong: passphrase != nil) else { return false }
                typed = next.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    private static func askKey(in window: NSWindow, wrong: Bool) async -> String? {
        let alert = NSAlert()
        alert.messageText = String(localized: "Recovery Key")
        alert.informativeText =
            wrong
            ? String(localized: "Wrong recovery key. Check it and try again.")
            : String(localized: "Enter the recovery key or passphrase for this backup.")
        alert.addButton(withTitle: String(localized: "Restore"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let field = keyField()
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }

    private static func keyField() -> NSTextField {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = String(localized: "Recovery key")
        field.setAccessibilityLabel(field.placeholderString)
        field.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        return field
    }

    /// Removes what an earlier run left in the temporary folder: unencrypted archives of an export that never finished,
    /// and the stores of `-DiguesTempStore` runs whose process is gone.
    @concurrent static func sweepLeftovers(in directory: URL = FileManager.default.temporaryDirectory) async {
        let files = FileManager.default
        try? files.removeItem(at: directory.appending(path: exportRoot.lastPathComponent))
        let prefix = "digues-temp-"
        for item in (try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
            let name = item.lastPathComponent
            guard name.hasPrefix(prefix), let process = pid_t(name.dropFirst(prefix.count)), process > 0
            else { continue }
            // Only "no such process" counts as gone; the sandbox refuses the check for another live process.
            if kill(process, 0) == -1, errno == ESRCH { try? files.removeItem(at: item) }
        }
    }

    @concurrent private static func create(_ directory: URL) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    @concurrent private static func remove(_ directory: URL) async {
        try? FileManager.default.removeItem(at: directory)
    }

    isolated deinit {
        uploadCheckTask?.cancel()
        observation?.cancel()
    }
}
