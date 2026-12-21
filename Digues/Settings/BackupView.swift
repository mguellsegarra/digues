import Chatmail
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Manages automatic encrypted iCloud Backup and manual Delta Chat `.tar` backup files.
struct BackupView: View {
    let accountId: Int
    let address: String
    let events: EventDispatcher
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    @State private var key: String?
    @State private var lastBackup: Date?
    @State private var copied = false
    @State private var working = false
    @State private var fileError: String?
    @State private var savedProfile: ICloudProfile.Saved?
    @State private var localStatus: ICloudProfile.LocalStatus
    @State private var toggleOn: Bool
    @State private var savingToICloud = false
    @State private var iCloudError: String?
    @State private var iCloudProgress: Int?
    @State private var uploadState: ICloudProfile.UploadState?
    @State private var confirmsICloudRemoval = false

    init(accountId: Int, address: String, events: EventDispatcher) {
        self.accountId = accountId
        self.address = address
        self.events = events
        let saved = address.isEmpty ? nil : ICloudProfile.load(address)
        _lastBackup = State(initialValue: address.isEmpty ? nil : RecoveryKey.lastBackup(for: address))
        _savedProfile = State(initialValue: saved)
        _localStatus = State(
            initialValue: address.isEmpty ? ICloudProfile.LocalStatus() : ICloudProfile.localStatus(for: address))
        _toggleOn = State(initialValue: saved != nil)
    }

    private var isBackingUpToICloud: Bool {
        savingToICloud || model.iCloudBackupAccountId == accountId
    }

    private var activeICloudError: String? {
        iCloudError ?? localStatus.lastError
    }

    private var hasICloudWarning: Bool {
        if activeICloudError != nil { return true }
        switch uploadState {
        case .storageFull, .error, .missing, .unavailable: return true
        default: return false
        }
    }

    private var lastICloudSummary: String {
        guard let saved = savedProfile, saved.hasValidBackupDate else {
            return String(localized: "Never")
        }
        let dateText = ICloudProfile.formattedBackupDate(saved.updatedAt)
        if let device = saved.deviceName, !device.isEmpty {
            return "\(dateText) · \(device)"
        }
        return dateText
    }

    var body: some View {
        Form {
            iCloudSection
            backupFileSection
            recoveryKeySection
        }
        .navigationTitle("Backup")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { reloadState() }
        .onChange(of: model.iCloudBackupRevision) { _, _ in reloadState() }
        .onChange(of: model.iCloudBackupAccountId) { _, activeId in
            if activeId != accountId { iCloudProgress = nil }
        }
        .task(id: savedProfile?.updatedAt) { await refreshUploadState() }
        .coreEvents(events) { event in
            guard isBackingUpToICloud, event.contextId == accountId, event.kind == .imexProgress,
                let value = event.progress, value > 0
            else { return }
            iCloudProgress = value
        }
        .alert("Turn off iCloud Backup?", isPresented: $confirmsICloudRemoval) {
            Button("Turn Off and Delete", role: .destructive) {
                model.removeICloudBackup(for: address, accountId: accountId)
                reloadState()
                uploadState = nil
                iCloudError = nil
            }
            Button("Cancel", role: .cancel) {
                toggleOn = savedProfile != nil
            }
        } message: {
            Text(
                "Your profile stays on this iPhone, but its encrypted backup in iCloud will be deleted and Digues won't be able to restore it on a new device."
            )
        }
    }

    // MARK: Sections

    private var iCloudSection: some View {
        Section {
            Toggle(isOn: Binding(get: { toggleOn }, set: setICloud)) {
                Text("Back Up to iCloud").font(DiguesTypography.listRowTitle)
            }
            .tint(theme.list.switchOn)
            .disabled(address.isEmpty || isBackingUpToICloud || model.isSettingUp)

            if let savedProfile, !savedProfile.isLegacy {
                HStack(spacing: 8) {
                    Text("Last Backup").font(DiguesTypography.listRowTitle)
                    Spacer(minLength: 8)
                    if hasICloudWarning {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityLabel(Text("Backup failed"))
                    }
                    Text(lastICloudSummary)
                        .font(DiguesTypography.listRowDetail)
                        .foregroundStyle(theme.list.secondaryText)
                        .multilineTextAlignment(.trailing)
                }
                if let bytes = savedProfile.byteCount {
                    HStack(spacing: 8) {
                        Text("Size").font(DiguesTypography.listRowTitle)
                        Spacer(minLength: 8)
                        Text(ICloudProfile.formattedByteCount(bytes))
                            .font(DiguesTypography.listRowDetail)
                            .foregroundStyle(theme.list.secondaryText)
                    }
                }
            }

            if isBackingUpToICloud {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        if iCloudProgress == nil || (iCloudProgress ?? 0) >= 1000 {
                            ProgressView().controlSize(.small)
                        }
                        Text("Backing Up…")
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.list.secondaryText)
                    }
                    if let progress = iCloudProgress, progress > 0, progress < 1000 {
                        ProgressView(value: Double(progress), total: 1000)
                            .tint(theme.accent)
                    }
                }
            } else if toggleOn, savedProfile != nil {
                Button(action: backUpNow) {
                    Label("Back Up Now", systemImage: "icloud.and.arrow.up")
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.accent)
                }
                .disabled(address.isEmpty || model.isSettingUp || model.calls.call != nil)
            }
        } header: {
            Text("iCloud Backup").diguesSectionHeaderStyle()
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let msg = activeICloudError {
                    Text("Last backup failed: \(msg)").foregroundStyle(.red)
                }
                if !ICloudProfile.isICloudDriveAvailable {
                    Text(ICloudProfile.BackupError.iCloudUnavailable.localizedDescription)
                } else if uploadState == .storageFull {
                    Text("Your iCloud storage is full, so the latest backup hasn't been uploaded.")
                        .foregroundStyle(.orange)
                } else if case .error(let uploadErr) = uploadState {
                    Text("Last backup failed: \(uploadErr)").foregroundStyle(.red)
                } else if uploadState == .missing, toggleOn {
                    Text(ICloudProfile.BackupError.backupFileMissing.localizedDescription)
                        .foregroundStyle(.orange)
                } else if uploadState == .uploading {
                    Text("Uploading to iCloud…")
                } else if toggleOn {
                    Text(
                        "Digues backs up about once a day while it's open or charging. The whole backup is encrypted and doesn't need your recovery key."
                    )
                } else {
                    Text(
                        "Keeps an encrypted copy of your profile, chats, and media in iCloud Drive, so you can restore it on a new iPhone or Mac signed in to your Apple Account. It uses your iCloud storage. Anyone who can get into your Apple Account could also restore it."
                    )
                }
            }
            .diguesSectionFooterStyle()
        }
    }

    private var backupFileSection: some View {
        Section {
            Button(action: export) {
                if working {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Saving…")
                            .font(DiguesTypography.listRowTitle)
                            .foregroundStyle(theme.list.secondaryText)
                    }
                } else {
                    Label("Save Backup File…", systemImage: "square.and.arrow.up")
                        .font(DiguesTypography.listRowTitle)
                        .foregroundStyle(theme.accent)
                }
            }
            .disabled(working || model.isSettingUp || address.isEmpty)

            HStack(spacing: 8) {
                Text("Last Saved").font(DiguesTypography.listRowTitle)
                Spacer(minLength: 8)
                Text(lastBackup.map { ICloudProfile.formattedBackupDate($0) } ?? String(localized: "Never"))
                    .font(DiguesTypography.listRowDetail)
                    .foregroundStyle(theme.list.secondaryText)
                    .multilineTextAlignment(.trailing)
            }
        } header: {
            Text("Backup File").diguesSectionHeaderStyle()
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let fileError {
                    Text(fileError).foregroundStyle(.red)
                }
                Text(
                    "Saves a .tar file you can keep in Files, on a computer, or anywhere else. Chats and contacts in it are locked with your recovery key. Photos and files are not, so keep it somewhere private."
                )
            }
            .diguesSectionFooterStyle()
        }
    }

    private var recoveryKeySection: some View {
        Section {
            if let key {
                HStack(spacing: 12) {
                    Text(verbatim: key).font(DiguesTypography.messageCode()).textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button(copied ? "Copied" : "Copy") {
                        Self.copy(key)
                        copied = true
                    }.foregroundStyle(theme.accent)
                }
                Button("Hide Recovery Key", systemImage: "eye.slash") {
                    self.key = nil
                    copied = false
                }
            } else {
                Button("Show Recovery Key", systemImage: "key", action: reveal)
                    .disabled(address.isEmpty)
            }
        } header: {
            Text("Recovery Key").diguesSectionHeaderStyle()
        } footer: {
            Text(
                "You need this key to restore a backup file. It's kept only on this iPhone, so save a copy in a password manager or write it down. iCloud Backup doesn't use it."
            ).diguesSectionFooterStyle()
        }
    }

    // MARK: Actions

    private func reloadState() {
        guard !address.isEmpty else { return }
        let saved = ICloudProfile.load(address)
        savedProfile = saved
        localStatus = ICloudProfile.localStatus(for: address)
        lastBackup = RecoveryKey.lastBackup(for: address)
        if !isBackingUpToICloud {
            toggleOn = saved != nil
        }
    }

    private func refreshUploadState() async {
        guard let saved = savedProfile, !saved.isLegacy else {
            uploadState = nil
            return
        }
        let state = await ICloudProfile.uploadState(for: saved)
        guard !Task.isCancelled else { return }
        uploadState = state
    }

    private func setICloud(_ on: Bool) {
        guard !address.isEmpty else { return }
        guard on else {
            confirmsICloudRemoval = true
            return
        }
        toggleOn = true
        runICloudBackup()
    }

    private func backUpNow() {
        guard !address.isEmpty else { return }
        runICloudBackup()
    }

    private func runICloudBackup() {
        savingToICloud = true
        iCloudError = nil
        iCloudProgress = nil
        Task {
            do {
                let ok = try await model.backUpToICloud(accountId: accountId)
                if !ok { iCloudError = ICloudProfile.refusedMessage }
            } catch {
                iCloudError = error.localizedDescription
            }
            savingToICloud = false
            iCloudProgress = nil
            reloadState()
            await refreshUploadState()
        }
    }

    private func reveal() {
        guard !address.isEmpty else { return }
        Task {
            do {
                try await DeviceOwner.confirm(String(localized: "Show the recovery key for your backups"))
            } catch {
                return  // Cancelled or refused: the key stays hidden.
            }
            key = RecoveryKey.key(for: address)
            if key == nil { fileError = String(localized: "The recovery key couldn't be saved on this iPhone.") }
        }
    }

    private func export() {
        guard !address.isEmpty else { return }
        guard let secret = RecoveryKey.key(for: address) else {
            fileError = String(localized: "The recovery key couldn't be saved on this iPhone.")
            return
        }
        working = true
        fileError = nil
        Task {
            do {
                try await Self.exportAndShare(model: model, accountId: accountId, key: secret, address: address) {
                    lastBackup = RecoveryKey.lastBackup(for: address)
                }
            } catch {
                fileError = error.localizedDescription
            }
            working = false
        }
    }

    /// Exports the profile locked with `key` and opens the share sheet. The temporary file goes when the sheet closes;
    /// `saved` runs once the user saved or sent it somewhere.
    static func exportAndShare(
        model: AppModel, accountId: Int, key: String, address: String, saved: @escaping @MainActor () -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Digues-backup-\(UUID().uuidString)")
        let file: URL
        do {
            file = try await model.exportBackup(accountId: accountId, to: directory, passphrase: key)
        } catch {
            await remove(directory)
            throw error
        }
        guard let presenter = UIApplication.shared.topViewController else { return await remove(directory) }
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = presenter.view
        sheet.completionWithItemsHandler = { _, completed, _, _ in
            Task { @MainActor in
                if completed {
                    RecoveryKey.setLastBackup(.now, for: address)
                    saved()
                }
                await remove(directory)
            }
        }
        presenter.present(sheet, animated: true)
    }

    /// On this iPhone only, and gone after two minutes, so the key doesn't linger on the clipboard.
    static func copy(_ key: String) {
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: key]], options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(120)])
    }

    @concurrent private static func remove(_ url: URL) async {
        try? FileManager.default.removeItem(at: url)
    }
}
