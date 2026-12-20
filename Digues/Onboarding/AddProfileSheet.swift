import SwiftUI

/// Add Profile over a profile already in use: the onboarding form, or the transfer screen when a second-device code
/// was scanned.
struct AddProfileSheet: View {
    let request: AddProfileRequest
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let code = request.backupCode {
                NavigationStack {
                    SecondDeviceView(code: code)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.cancelAddProfile() } }
                        }
                }
            } else {
                OnboardingView()
            }
        }
        // A swipe would leave the setup running with no way back to it; Cancel stops it.
        .interactiveDismissDisabled(model.isSettingUp)
    }
}

/// "Use Invite Code": a relay code or a contact, group or channel invite creates the profile.
struct InviteCodeView: View {
    @Environment(AppModel.self) private var model
    @State private var code = ""
    @State private var scanning = false
    @State private var working = false
    @State private var error: String?
    @FocusState private var codeFocused: Bool

    var body: some View {
        Form {
            Section {
                TextField("Invite Link or Code", text: $code, axis: .vertical)
                    .font(.system(.footnote, design: .monospaced))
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
            }

            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }

            Section {
                Button(action: create) {
                    if working { ProgressView().tint(.white) } else { Text("Create Profile") }
                }
                .buttonStyle(.primary)
                .disabled(working || model.isSettingUp || trimmedCode.isEmpty)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        }
        .fullScreenCover(isPresented: $scanning) { QRScannerView(scansInvites: false) { code = $0 } }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Use Invite Code")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var trimmedCode: String { code.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func create() {
        working = true
        error = nil
        Task {
            do {
                try await model.createAdditionalProfile(inviteCode: trimmedCode)
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}
