import SwiftUI
import UIKit

/// Exports the active profile as a Delta Chat backup archive (.tar) and presents the system share sheet.
struct BackupView: View {
    let accountId: Int
    @Environment(AppModel.self) private var model
    @State private var passphrase = ""
    @State private var working = false
    @State private var error: String?
    @State private var exportDir: URL?

    var body: some View {
        Form {
            Section {
                SecureField("Passphrase (optional)", text: $passphrase)
                    .textContentType(.newPassword)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            } header: {
                Text("Encryption")
            } footer: {
                Text("Leave empty for a standard backup, or enter a passphrase to encrypt the file.")
            }

            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }

            Section {
                Button(action: export) {
                    if working {
                        HStack(spacing: 8) {
                            ProgressView().tint(.white)
                            Text("Exporting…")
                        }
                    } else {
                        Text("Export Backup")
                    }
                }
                .buttonStyle(.primary)
                .disabled(working || model.isSettingUp)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } footer: {
                Text(
                    "A backup contains your chats, contacts, media and private keys. Save it in a safe place so you can restore your profile on a new device."
                )
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Backup")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            if let dir = exportDir {
                exportDir = nil
                Task { await Self.remove(dir) }
            }
        }
    }

    private func export() {
        working = true
        error = nil
        let secret = passphrase.isEmpty ? nil : passphrase
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Digues-backup-\(UUID().uuidString)")
        exportDir = directory
        Task {
            do {
                let file = try await model.exportBackup(accountId: accountId, to: directory, passphrase: secret)
                guard let presenter = UIApplication.shared.topViewController else {
                    await Self.remove(directory)
                    exportDir = nil
                    working = false
                    return
                }
                let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
                sheet.popoverPresentationController?.sourceView = presenter.view
                sheet.completionWithItemsHandler = { _, _, _, _ in
                    Task { @MainActor in
                        if exportDir == directory { exportDir = nil }
                        await Self.remove(directory)
                    }
                }
                presenter.present(sheet, animated: true)
            } catch {
                await Self.remove(directory)
                if exportDir == directory { exportDir = nil }
                self.error = error.localizedDescription
            }
            working = false
        }
    }

    @concurrent private static func remove(_ url: URL) async {
        try? FileManager.default.removeItem(at: url)
    }
}
