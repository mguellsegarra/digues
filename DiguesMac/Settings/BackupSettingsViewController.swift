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
    private let secret = NSSecureTextField()
    private lazy var export = NSButton(title: String(localized: "Export Backup"), target: self, action: #selector(save))
    private lazy var restore = NSButton(title: String(localized: "Choose Backup File"), target: self, action: #selector(open))
    private let status = NSTextField(wrappingLabelWithString: "")
    private var task: Task<Void, Never>?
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
        secret.placeholderString = String(localized: "Passphrase (optional)")
        secret.setAccessibilityLabel(secret.placeholderString)
        stack.addRow(String(localized: "Encryption"), secret)
        stack.note(String(localized: "Leave empty for a standard backup, or enter a passphrase to encrypt the file."))
        stack.addArrangedSubview(export)
        stack.note(
            String(
                localized:
                    "A backup contains your chats, contacts, media and private keys. Save it in a safe place so you can restore your profile on a new device."
            ))
        stack.heading(String(localized: "Or restore from a backup"))
        stack.addArrangedSubview(restore)
        stack.addArrangedSubview(status)
        view = stack.page()
        observation = ObservationLoop { [weak self] in self?.sync() }
    }

    private func sync() {
        let idle = task == nil && !model.isSettingUp
        export.isEnabled = idle && model.phase.accountID != nil
        restore.isEnabled = idle && BackupOperation.restore(model.phase).canStart(in: model.phase, settingUp: false)
        secret.isEnabled = idle
    }

    @objc private func save() {
        guard let id = model.phase.accountID, let window = view.window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: "tar") ?? .archive]
        panel.nameFieldStringValue = "Digues-backup.tar"
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let url = panel.url, let self else { return }
            exportBackup(id: id, to: url)
        }
    }

    private func exportBackup(id: Int, to destination: URL) {
        let operation = BackupOperation.export(id)
        guard task == nil, operation.canStart(in: model.phase, settingUp: model.isSettingUp) else { return }
        let passphrase = secret.stringValue.isEmpty ? nil : secret.stringValue
        status.stringValue = String(localized: "Exporting…")
        task = Task {
            defer {
                task = nil
                Self.runningExport = nil
                sync()
            }
            let directory = Self.exportRoot.appending(path: UUID().uuidString)
            do {
                try await Self.create(directory)
                guard operation.canStart(in: model.phase, settingUp: model.isSettingUp) else { throw CancellationError() }
                let file = try await model.exportBackup(accountId: id, to: directory, passphrase: passphrase)
                try await SystemActions.save(file, to: destination)
                secret.stringValue = ""
                status.stringValue = String(localized: "Done")
            } catch {
                status.stringValue = error.localizedDescription
            }
            await Self.remove(directory)
        }
        Self.runningExport = task
        sync()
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
        let password = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        password.placeholderString = String(localized: "Passphrase (optional)")
        password.setAccessibilityLabel(password.placeholderString)
        panel.accessoryView = password
        panel.isAccessoryViewDisclosed = true
        guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return false }
        try Task.checkCancellation()
        guard operation.canStart(in: model.phase, settingUp: model.isSettingUp) else { return false }
        let passphrase = password.stringValue.isEmpty ? nil : password.stringValue
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if phase == .onboarding {
            try await model.importBackup(from: url.path, passphrase: passphrase)
        } else {
            try await model.addBackupProfile(from: url.path, passphrase: passphrase)
        }
        return true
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
