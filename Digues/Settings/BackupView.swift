import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Exports the active profile as a Delta Chat backup archive (.tar), locked with its recovery key.
struct BackupView: View {
    let accountId: Int
    let address: String
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    @State private var key: String?
    @State private var lastBackup: Date?
    @State private var copied = false
    @State private var saved = false
    @State private var working = false
    @State private var error: String?
    @State private var inICloud: Bool
    @State private var savingToICloud = false
    @State private var confirmsICloudRemoval = false

    init(accountId: Int, address: String) {
        self.accountId = accountId
        self.address = address
        _lastBackup = State(initialValue: RecoveryKey.lastBackup(for: address))  // no footer line popping in
        _inICloud = State(initialValue: ICloudProfile.isSaved(address))
    }

    var body: some View {
        Form {
            Section {
                Toggle("Keep Profile in iCloud", isOn: Binding(get: { inICloud }, set: setICloud))
                    .tint(theme.accent)
                    .disabled(savingToICloud)
            } header: {
                Text("iCloud")
            } footer: {
                Text(
                    "Keeps an encrypted backup of your profile, chats, and media in iCloud Drive so you can bring them back on a new iPhone that uses your Apple Account. Anyone who can get into your Apple Account could also use your profile."
                )
            }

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
                }
            } header: {
                Text("Recovery Key")
            } footer: {
                Text("You need this key to open your backups. Keep a copy somewhere other than this iPhone.")
            }

            if let error {
                Section { Text(error).foregroundStyle(.red) }
            } else if saved {
                Section { Label("Backup saved", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            }

            Section {
                Button(action: export) {
                    if working {
                        HStack(spacing: 8) {
                            ProgressView().tint(.white)
                            Text("Saving…")
                        }
                    } else {
                        Text("Save Backup")
                    }
                }
                .buttonStyle(.primary)
                .disabled(working || model.isSettingUp)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let lastBackup {
                        Text("Last backup: \(lastBackup.formatted(date: .abbreviated, time: .shortened))")
                    }
                    Text(
                        "Your chats and contacts are locked with your recovery key. Photos and files in the backup are not locked. Choose Save to Files, iCloud Drive, or another safe place."
                    )
                }
            }
        }
        .navigationTitle("Backup")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Remove your profile from iCloud?", isPresented: $confirmsICloudRemoval) {
            Button("Remove", role: .destructive) {
                ICloudProfile.remove(address)
                inICloud = false
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your profile stays on this iPhone, but Digues won't be able to bring it back on a new one.")
        }
    }

    private func setICloud(_ on: Bool) {
        guard on else {
            confirmsICloudRemoval = true
            return
        }
        guard let client = model.client else { return }
        savingToICloud = true
        error = nil
        Task {
            do {
                inICloud = try await ICloudProfile.save(client, accountId: accountId)
                if !inICloud { error = ICloudProfile.refusedMessage }
            } catch {
                self.error = error.localizedDescription
            }
            savingToICloud = false
        }
    }

    private func reveal() {
        Task {
            do {
                try await DeviceOwner.confirm(String(localized: "Show the recovery key for your backups"))
            } catch {
                return  // Cancelled or refused: the key stays hidden.
            }
            key = RecoveryKey.key(for: address)
            if key == nil { error = String(localized: "The recovery key couldn't be saved on this iPhone.") }
        }
    }

    private func export() {
        guard let secret = RecoveryKey.key(for: address) else {
            error = String(localized: "The recovery key couldn't be saved on this iPhone.")
            return
        }
        working = true
        error = nil
        saved = false
        Task {
            do {
                try await Self.exportAndShare(model: model, accountId: accountId, key: secret, address: address) {
                    lastBackup = RecoveryKey.lastBackup(for: address)
                    saved = true
                }
            } catch {
                self.error = error.localizedDescription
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
