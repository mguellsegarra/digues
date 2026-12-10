import Chatmail
import SwiftUI
import UniformTypeIdentifiers

/// Black-on-white QR for a Delta Chat code (invite or second-device backup).
struct QRCodeImage: View {
    let text: String

    var body: some View {
        if let image = Self.render(text) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(16)
                .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityLabel("QR code")
        }
    }

    static func render(_ text: String) -> UIImage? {
        QRImage.renderCGImage(text).map(UIImage.init(cgImage:))
    }
}

/// What a QR screen shows; only `code` can be copied or shared.
private enum QRCodeState: Equatable {
    case loading, code(String), finished, failed(String)

    var code: String? { if case .code(let code) = self { code } else { nil } }
}

/// Shows a QR with its text below and a copy button.
private struct QRCodeScreen: View {
    let title: LocalizedStringKey
    let footer: LocalizedStringKey
    let state: QRCodeState
    /// Adds a "Scan QR Code" row when set.
    var onScan: (() -> Void)?
    /// A code that unlocks the whole profile: no Share, a warning under Copy, and a copy that stays on this device for
    /// two minutes.
    var isSecret = false
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        List {
            Section {
                Group {
                    switch state {
                    case .loading: ProgressView()
                    case .code(let code): QRCodeImage(text: code)
                    case .finished:  // the footer says it in words
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 72))
                            .foregroundStyle(.green)
                            .accessibilityHidden(true)
                    case .failed(let message): Text(message).foregroundStyle(.red)
                    }
                }
                .frame(maxWidth: 280, minHeight: 280)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            } footer: {
                Text(footer).frame(maxWidth: .infinity)
            }
            // Always laid out (disabled while loading) so the rows don't pop in when the code arrives.
            Section {
                Button {
                    guard let code = state.code else { return }
                    if isSecret {
                        UIPasteboard.general.setItems(
                            [[UTType.utf8PlainText.identifier: code]],
                            options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(120)])
                    } else {
                        UIPasteboard.general.string = code
                    }
                } label: {
                    Label {
                        if isSecret {
                            SettingsRowText(
                                "Copy Code", detail: "Anyone with this code gets your profile, chats and keys",
                                titleColor: actionColor)
                        } else {
                            Text("Copy Code")
                        }
                    } icon: {
                        Image(systemName: "doc.on.doc")
                    }
                }
                if !isSecret {
                    ShareLink(item: state.code ?? "") { Label("Share Code", systemImage: "square.and.arrow.up") }
                }
            }
            // Icon and title dim together while there is nothing to copy.
            .foregroundStyle(actionColor)
            .disabled(state.code == nil)
            if let onScan {
                Section { Button("Scan QR Code", systemImage: "qrcode.viewfinder", action: onScan) }
            }
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var actionColor: Color { state.code == nil ? theme.list.secondaryText : theme.accent }
}

/// Securejoin invite: whoever scans it gets a verified chat with this profile.
struct InviteQRView: View {
    let client: RPCClient
    let accountId: Int
    @State private var state = QRCodeState.loading
    @State private var scanning = false
    @Environment(AppModel.self) private var model

    var body: some View {
        QRCodeScreen(
            title: "Invite QR",
            footer: "Scan this with Delta Chat or Digues to start an end-to-end encrypted chat with you",
            state: state, onScan: { scanning = true }
        )
        .fullScreenCover(isPresented: $scanning) { QRScannerView { model.handleScanned($0) } }
        .task {
            do { state = .code(try await client.getChatSecurejoinQRCode(accountId: accountId)) } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }
}

/// Offers this profile to a new device; the transfer runs while the screen stays open.
struct AddSecondDeviceView: View {
    let client: RPCClient
    let accountId: Int
    @State private var state = QRCodeState.loading

    var body: some View {
        QRCodeScreen(
            title: "Link a Device",
            footer: state == .finished
                ? "Transfer finished. The new device is ready"
                : "On the new device, choose \u{201C}I Already Have a Profile\u{201D} and scan or paste this code. Keep this screen open until the transfer ends",
            state: state, isSecret: true
        )
        .task {
            do {
                try await DeviceOwner.confirm(String(localized: "Link a new device to this profile"))
                // Left the screen during the prompt: no transfer may start after its cleanup ran.
                try Task.checkCancellation()
            } catch {
                state = .failed(error.localizedDescription)
                return
            }
            // provide_backup blocks until the transfer ends; get_backup_qr waits until it's ready.
            async let qr: Void = { @MainActor in
                // A code or error that arrives after the transfer ended is ignored.
                do {
                    let code = try await client.request("get_backup_qr", [accountId], as: String.self)
                    if state == .loading { state = .code(code) }
                } catch {
                    if state == .loading { state = .failed(error.localizedDescription) }
                }
            }()
            do {
                _ = try await client.request("provide_backup", [accountId], as: String?.self)
                state = .finished
            } catch {
                if !Task.isCancelled { state = .failed(error.localizedDescription) }
            }
            await qr
        }
        .onDisappear {
            if state != .finished {
                Task { _ = try? await client.request("stop_ongoing_process", [accountId], as: String?.self) }
            }
        }
    }
}
