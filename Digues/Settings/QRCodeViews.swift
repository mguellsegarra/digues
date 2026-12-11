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

/// A code that unlocks the whole profile: a QR, a warning under Copy, and a copy that stays on this device for two
/// minutes. No Share.
private struct QRCodeScreen: View {
    let title: LocalizedStringKey
    let footer: LocalizedStringKey
    let state: QRCodeState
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
            // Always laid out (disabled while loading) so the row doesn't pop in when the code arrives.
            Section {
                Button {
                    guard let code = state.code else { return }
                    UIPasteboard.general.setItems(
                        [[UTType.utf8PlainText.identifier: code]],
                        options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(120)])
                } label: {
                    Label {
                        SettingsRowText(
                            "Copy Code", detail: "Anyone with this code gets your profile, chats and keys",
                            titleColor: actionColor)
                    } icon: {
                        Image(systemName: "doc.on.doc")
                    }
                }
            }
            // Icon and title dim together while there is nothing to copy.
            .foregroundStyle(actionColor)
            .disabled(state.code == nil)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var actionColor: Color { state.code == nil ? theme.list.secondaryText : theme.accent }
}

/// This profile's invite: a big QR to scan in person, Invite Someone to send the link, and Scan an Invite.
struct InviteQRView: View {
    let client: RPCClient
    let accountId: Int
    @State private var state = QRCodeState.loading
    @State private var scanning = false
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        VStack(spacing: 16) {
            // Same size while loading, so nothing moves when the code arrives.
            Group {
                switch state {
                case .code(let code): QRCodeImage(text: DeepLink.shareable(code))
                case .failed(let message): Text(message).foregroundStyle(theme.list.destructive)
                case .loading, .finished: ProgressView()
                }
            }
            .frame(maxWidth: 320, maxHeight: 320)
            .aspectRatio(1, contentMode: .fit)
            .padding(.top, 24)
            Text("Have someone scan this with Digues to start chatting with you.")
                .font(DiguesTypography.listSectionFooter)
                .foregroundStyle(theme.list.secondaryText)
                .multilineTextAlignment(.center)
            Spacer(minLength: 16)
            ShareLink(item: InviteLink<EmptyView>.message(state.code ?? "")) { Text("Invite Someone") }
                .buttonStyle(.primary)
                .disabled(state.code == nil)
            Button("Scan an Invite") { scanning = true }
                .font(DiguesTypography.primaryButton)
                .foregroundStyle(theme.accent)
                .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Onboarding.primaryButtonHeight)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
        .frame(maxWidth: 500)
        .frame(maxWidth: .infinity)
        .background(theme.list.blocksBackground)
        .navigationTitle("My Invite")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Copy Link", systemImage: "doc.on.doc") {
                    guard let code = state.code else { return }
                    SystemActions.copy(DeepLink.shareable(code))
                }
                .disabled(state.code == nil)
            }
        }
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
            state: state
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
