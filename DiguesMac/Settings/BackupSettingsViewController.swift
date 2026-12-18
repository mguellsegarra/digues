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
        checkboxWithTitle: String(localized: "Keep Profile in iCloud"), target: self, action: #selector(toggleICloud))
    private var savingToICloud = false
    private lazy var show = NSButton(title: String(localized: "Show Recovery Key"), target: self, action: #selector(reveal))
    private lazy var hide = NSButton(title: String(localized: "Hide Recovery Key"), target: self, action: #selector(conceal))
    private lazy var copy = NSButton(title: String(localized: "Copy"), target: self, action: #selector(copyKey))
    private let keyLabel = BackupSettingsViewController.keyLabel()
    private lazy var keyRow = NSStackView(views: [keyLabel, copy])
    private lazy var export = NSButton(title: String(localized: "Save Backup"), target: self, action: #selector(save))
    private lazy var restore = NSButton(title: String(localized: "Choose Backup File"), target: self, action: #selector(open))
    private let lastBackup = NSTextField(wrappingLabelWithString: "")
    private let saveStatus = NSTextField(wrappingLabelWithString: "")
    private let status = NSTextField(wrappingLabelWithString: "")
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
        stack.heading(String(localized: "iCloud"))
        stack.addArrangedSubview(iCloud)
        stack.note(
            String(
                localized:
                    "Keeps an encrypted backup of your profile, chats, and media in iCloud Drive so you can bring them back on a new Mac or iPhone that uses your Apple Account. Anyone who can get into your Apple Account could also use your profile."
            ))
        stack.arrangedSubviews.last.map { stack.setCustomSpacing(24, after: $0) }
        stack.heading(String(localized: "Recovery Key"))
        show.image = NSImage(systemSymbolName: "key", accessibilityDescription: nil)
        show.imagePosition = .imageLeading
        hide.image = NSImage(systemSymbolName: "eye.slash", accessibilityDescription: nil)
        hide.imagePosition = .imageLeading
        keyRow.spacing = 16
        keyRow.isHidden = true
        hide.isHidden = true
        for view in [show, keyRow, hide] { stack.addArrangedSubview(view) }
        stack.note(String(localized: "You need this key to open your backups. Keep a copy somewhere other than this Mac."))
        stack.arrangedSubviews.last.map { stack.setCustomSpacing(24, after: $0) }
        stack.addArrangedSubview(export)
        stack.addArrangedSubview(saveStatus)
        saveStatus.isHidden = true
        lastBackup.font = .preferredFont(forTextStyle: .subheadline)
        lastBackup.textColor = .secondaryLabelColor
        stack.addArrangedSubview(lastBackup)
        stack.note(
            String(
                localized:
                    "Your chats and contacts are locked with your recovery key. Photos and files in the backup are not locked."
            ))
        stack.heading(String(localized: "Or restore from a backup"))
        stack.addArrangedSubview(restore)
        stack.addArrangedSubview(status)
        view = stack.page()
        showLastBackup()
        observation = ObservationLoop { [weak self] in self?.sync() }
    }

    private var address: String? {
        guard let id = model.phase.accountID else { return nil }
        return model.profiles.profiles.first { $0.id == id }.flatMap { $0.address.isEmpty ? nil : $0.address }
    }

    private func sync() {
        let idle = task == nil && !model.isSettingUp
        export.isEnabled = idle && model.phase.accountID != nil && address != nil
        export.title = saving ? String(localized: "Saving…") : String(localized: "Save Backup")
        show.isEnabled = address != nil
        iCloud.isEnabled = address != nil && !savingToICloud
        if !savingToICloud { iCloud.state = address.map { ICloudProfile.isSaved($0) } == true ? .on : .off }
        restore.isEnabled = idle && BackupOperation.restore(model.phase).canStart(in: model.phase, settingUp: false)
    }

    private func report(_ text: String) {
        saveStatus.stringValue = text
        saveStatus.isHidden = text.isEmpty
    }

    private func showLastBackup() {
        let date = address.flatMap { RecoveryKey.lastBackup(for: $0) }
        lastBackup.stringValue =
            date.map { String(localized: "Last backup: \($0.formatted(date: .abbreviated, time: .shortened))") } ?? ""
        lastBackup.isHidden = date == nil
    }

    @objc private func reveal() {
        Task {
            do {
                try await DeviceOwner.confirm(String(localized: "Show the recovery key for your backups"))
            } catch {
                return  // Cancelled or refused: the key stays hidden.
            }
            guard let address, let key = RecoveryKey.key(for: address) else {
                report(String(localized: "The recovery key couldn't be saved on this Mac."))
                return
            }
            keyLabel.stringValue = key
            copy.title = String(localized: "Copy")
            setKeyShown(true)
        }
    }

    @objc private func toggleICloud() {
        guard let address, let accountId = model.phase.accountID, let client = model.client else { return sync() }
        guard iCloud.state == .on else { return confirmICloudRemoval(address) }
        savingToICloud = true
        report("")
        sync()
        Task {
            do {
                if try await !ICloudProfile.save(client, accountId: accountId) { report(ICloudProfile.refusedMessage) }
            } catch {
                report(error.localizedDescription)
            }
            savingToICloud = false
            sync()
        }
    }

    private func confirmICloudRemoval(_ address: String) {
        guard let window = view.window else { return sync() }
        let alert = NSAlert()
        alert.messageText = String(localized: "Remove your profile from iCloud?")
        alert.informativeText = String(
            localized: "Your profile stays on this Mac, but Digues won't be able to bring it back on a new one.")
        alert.addButton(withTitle: String(localized: "Remove")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { ICloudProfile.remove(address) }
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
            report(String(localized: "The recovery key couldn't be saved on this Mac."))
            return
        }
        Self.chooseDestination(in: window) { [weak self] url in
            guard let self, task == nil else { return }
            report("")
            saving = true
            task = Task {
                defer {
                    task = nil
                    saving = false
                    sync()
                }
                do {
                    try await Self.saveBackup(model: model, accountId: id, key: key, address: address, to: url)
                    report(String(localized: "Backup saved"))
                    showLastBackup()
                } catch is CancellationError {
                    // Another save or a profile change got there first; nothing was written.
                } catch {
                    report(error.localizedDescription)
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
        status.stringValue = String(localized: "Restoring…")
        task = Task {
            defer { task = nil; sync() }
            do {
                let restored = try await Self.chooseBackup(in: window, model: model)
                status.stringValue = restored ? String(localized: "Done") : ""
            } catch {
                status.stringValue = error.localizedDescription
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

    isolated deinit { observation?.cancel() }
}
