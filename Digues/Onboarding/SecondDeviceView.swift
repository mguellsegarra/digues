import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// "I already have a profile": copies an existing Delta Chat profile from another device or a backup file.
struct SecondDeviceView: View {
    @Environment(AppModel.self) private var model
    @State private var code: String
    @State private var photo: PhotosPickerItem?
    @State private var photoLoad: Task<Void, Never>?
    @State private var scanning = false
    @State private var pickingBackup = false
    @State private var pendingBackupFile: URL?
    @State private var backupPassphrase = ""
    @State private var askingPassphrase = false
    @State private var wrongKey = false
    @State private var working = false
    @State private var error: String?
    @FocusState private var codeFocused: Bool

    /// `code` prefills the field with a code scanned elsewhere in the app.
    init(code: String = "") { _code = State(initialValue: code) }

    var body: some View {
        Form {
            Section {
                Label("On your other device, open Delta Chat or Digues.", systemImage: "1.circle.fill")
                Label("Go to Settings \u{2192} Link a Device (in Delta Chat: Add Second Device).", systemImage: "2.circle.fill")
                Label("Scan its QR code, paste the code text here, or pick a screenshot of the QR.", systemImage: "3.circle.fill")
            } footer: {
                Text("Both devices stay connected to the same profile. Keep the other device open until the transfer ends.")
                    .diguesSectionFooterStyle()
            }

            Section {
                TextField("Code", text: $code, axis: .vertical)
                    .font(DiguesFont(size: 13, design: .monospaced))
                    .lineLimit(3...6)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .focused($codeFocused)
                    .onChange(of: code) { old, new in
                        // Vertical fields insert "\n" on return instead of submitting; the code is one line.
                        if new.contains(where: \.isNewline) {
                            code = new.filter { !$0.isNewline }
                            codeFocused = false
                        } else if new.count - old.count > 1 {
                            codeFocused = false  // pasted
                        }
                    }
                Button("Scan QR Code", systemImage: "qrcode.viewfinder") { scanning = true }
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Choose QR Screenshot", systemImage: "qrcode.viewfinder")
                }
            } header: {
                Text("QR code").diguesSectionHeaderStyle()
            }

            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }

            Section {
                Button(action: transfer) {
                    if working {
                        HStack(spacing: 8) {
                            ProgressView().tint(.white); Text("Transferring…")
                        }
                    } else {
                        Text("Link This Device")
                    }
                }
                .buttonStyle(.primary)
                .disabled(transferDisabled)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            Section {
                Button("Choose Backup File", systemImage: "externaldrive") { pickingBackup = true }
                    .disabled(working || model.isSettingUp)
            } header: {
                Text("Or restore from a backup").diguesSectionHeaderStyle()
            } footer: {
                Text("Import a Delta Chat backup file (.tar) to restore your chats, contacts and keys.")
                    .diguesSectionFooterStyle()
            }
        }
        .fullScreenCover(isPresented: $scanning) { QRScannerView(scansInvites: false) { code = $0 } }
        .fileImporter(isPresented: $pickingBackup, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let url):
                Task { await startBackupImport(from: url) }
            case .failure(let failure):
                error = failure.localizedDescription
            }
        }
        .alert("Recovery Key", isPresented: $askingPassphrase) {
            TextField("Recovery Key", text: $backupPassphrase)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.characters)
            Button("Restore") {
                if let file = pendingBackupFile {
                    // Backups from before recovery keys used a free-form passphrase; pass that through as typed.
                    let secret = RecoveryKey.parse(backupPassphrase) ?? backupPassphrase
                    backupPassphrase = ""
                    Task { await runBackupImport(file: file, passphrase: secret) }
                }
            }
            Button("Cancel", role: .cancel) {
                backupPassphrase = ""
                wrongKey = false
                clearPendingBackup()
            }
        } message: {
            wrongKey
                ? Text("Wrong recovery key. Check it and try again.")
                : Text("Enter the recovery key or passphrase for this backup.")
        }
        .scrollDismissesKeyboard(.interactively)
        .labelStyle(.settingsRow)
        .navigationTitle("Existing Profile")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: photo) { _, item in
            photoLoad?.cancel()
            guard let item else { return }
            photoLoad = Task { await readQR(from: item) }
        }
        .onDisappear { clearPendingBackup() }
    }

    private var trimmedCode: String { code.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var transferDisabled: Bool { working || model.isSettingUp || trimmedCode.isEmpty }

    private func readQR(from item: PhotosPickerItem) async {
        error = nil
        let data = try? await item.loadTransferable(type: Data.self)
        let text = if let data { await QRScannerView.decode(data) } else { String?.none }
        // A newer pick replaced this one while it loaded.
        guard !Task.isCancelled, photo == item else { return }
        guard let text else {
            error = String(localized: "No QR code found in that image.")
            return
        }
        code = text
    }

    private func transfer() {
        working = true
        error = nil
        Task {
            do {
                // Next to a profile already in use the new one is added; on first run it finishes the pending setup.
                if case .ready = model.phase {
                    try await model.addSecondDeviceProfile(qr: trimmedCode)
                } else {
                    try await model.addSecondDevice(qr: trimmedCode)
                }
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }

    private func startBackupImport(from pickedURL: URL) async {
        working = true
        error = nil
        clearPendingBackup()
        guard let localCopy = await Self.copySecurityScopedFile(pickedURL) else {
            error = String(localized: "Couldn't read the selected backup file.")
            working = false
            return
        }
        pendingBackupFile = localCopy
        await runBackupImport(file: localCopy, passphrase: nil)
    }

    private func runBackupImport(file: URL, passphrase: String?) async {
        working = true
        error = nil
        do {
            if case .ready = model.phase {
                try await model.addBackupProfile(from: file.path, passphrase: passphrase)
            } else {
                try await model.importBackup(from: file.path, passphrase: passphrase)
            }
            wrongKey = false
            clearPendingBackup()
        } catch {
            if RecoveryKey.isWrongKey(error) {
                // The file stays for another try; a second wrong key says so instead of core's text.
                wrongKey = passphrase != nil
                askingPassphrase = true
            } else {
                self.error = error.localizedDescription
                clearPendingBackup()
            }
        }
        working = false
    }

    private func clearPendingBackup() {
        if let file = pendingBackupFile {
            pendingBackupFile = nil
            Task { await Self.remove(file) }
        }
    }

    @concurrent private static func copySecurityScopedFile(_ url: URL) async -> URL? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.isEmpty ? "tar" : url.pathExtension
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("Digues-import-\(UUID().uuidString).\(ext)")
        do {
            try FileManager.default.copyItem(at: url, to: copy)
            return copy
        } catch {
            return nil
        }
    }

    @concurrent private static func remove(_ url: URL) async {
        try? FileManager.default.removeItem(at: url)
    }
}
