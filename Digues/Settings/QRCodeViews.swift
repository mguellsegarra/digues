import Chatmail
import SwiftUI
import UniformTypeIdentifiers

/// Black-on-white QR for a Delta Chat code (invite or second-device backup).
struct QRCodeImage: View {
    let text: String
    var cornerRadius: CGFloat = 24
    var quietZone: CGFloat = 20

    var body: some View {
        if let image = Self.render(text) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(quietZone)
                .background(.white, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color(.separator).opacity(0.4), lineWidth: 0.5)
                }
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
    @State private var copied = false
    @State private var copiedReset: Task<Void, Never>?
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
                    DiguesHaptics.success()
                    copied = true
                    copiedReset?.cancel()
                    copiedReset = Task {
                        do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                        copied = false
                    }
                } label: {
                    Label {
                        SettingsRowText(
                            copied ? "Copied" : "Copy Code",
                            detail: "Anyone with this code gets your profile, chats and keys",
                            titleColor: actionColor)
                    } icon: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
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
        .onDisappear { copiedReset?.cancel() }
    }

    private var actionColor: Color { state.code == nil ? theme.list.secondaryText : theme.accent }
}

/// Add Contact: this profile's QR code and link on top, someone else's code or link below.
struct AddContactView: View {
    let client: RPCClient
    let accountId: Int
    @State private var state = QRCodeState.loading
    @State private var scanning = false
    @State private var pasteError: String?
    @State private var copied = false
    @State private var copiedReset: Task<Void, Never>?
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // The three groups share the free height evenly and scroll only when they no longer fit.
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 16)
                    myCode
                    Spacer(minLength: 24)
                    myLinkButtons
                    Spacer(minLength: 24)
                    theirCode
                    Spacer(minLength: 16)
                }
                .padding(.horizontal, DiguesMetrics.List.insetGroupedMargin)
                .frame(minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(theme.list.blocksBackground)
        .navigationTitle("Add Contact")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $scanning) { QRScannerView { model.handleScanned($0) } }
        // The chat a confirmed invite opens shows in Chats; this screen leaves for it.
        .onChange(of: model.openChatSequence) { dismiss() }
        .onDisappear { copiedReset?.cancel() }
        .task {
            do { state = .code(try await client.getChatSecurejoinQRCode(accountId: accountId)) } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    private var myCode: some View {
        VStack(spacing: 12) {
            // Same size while loading, so nothing moves when the code arrives.
            Group {
                switch state {
                case .code(let code): QRCodeImage(text: DeepLink.shareable(code))
                case .failed(let message): Text(message).foregroundStyle(theme.list.destructive)
                case .loading, .finished:
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(.white)
                        .overlay { ProgressView() }
                }
            }
            .frame(width: 240, height: 240)
            Text("Scan to chat with me")
                .font(DiguesTypography.listSectionFooter)
                .foregroundStyle(theme.list.secondaryText)
                .multilineTextAlignment(.center)
        }
    }

    private var myLinkButtons: some View {
        VStack(spacing: 12) {
            ShareLink(item: InviteLink.message(state.code ?? "")) { Text("Share My Link") }
                .buttonStyle(.primary)
                .disabled(state.code == nil)
            Button(action: copyLink) {
                Label(copied ? "Copied" : "Copy My Link", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(DiguesTypography.primaryButton)
                    .foregroundStyle(theme.accent)
                    .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Onboarding.primaryButtonHeight)
                    .background(
                        theme.accent.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: DiguesMetrics.Onboarding.primaryButtonRadius, style: .continuous)
                    )
            }
            .buttonStyle(.pressDim)
            .disabled(state.code == nil)
            .opacity(state.code == nil ? 0.5 : 1)
        }
    }

    /// Scan and paste in one inset card. The paste error's room is kept, so showing it moves nothing.
    private var theirCode: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                actionRow("Scan QR Code", systemImage: "qrcode.viewfinder") {
                    pasteError = nil
                    scanning = true
                }
                DiguesHairline().padding(.leading, 16 + DiguesMetrics.List.settingsIconSize + 12)
                actionRow("Paste a Link", systemImage: "clipboard", action: paste)
            }
            .background(
                theme.list.blockCardBackground,
                in: RoundedRectangle(cornerRadius: DiguesMetrics.List.insetGroupedCardRadius, style: .continuous)
            )
            ZStack(alignment: .topLeading) {
                Text(Self.clipboardDenied).hidden()  // the longest paste error
                if let pasteError { Text(pasteError).foregroundStyle(theme.list.destructive) }
            }
            .font(DiguesTypography.listSectionFooter)
            .padding(.horizontal, 16)
        }
    }

    private static var clipboardDenied: String {
        String(localized: "Digues can’t read the clipboard. Allow pasting for Digues in Settings.")
    }

    private func actionRow(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage).font(DiguesFont(size: 20))
                    .frame(width: DiguesMetrics.List.settingsIconSize)
                Text(title).font(DiguesTypography.listRowTitle)
                Spacer(minLength: 0)
            }
            .foregroundStyle(theme.accent)
            .padding(.horizontal, 16)
            .frame(minHeight: DiguesMetrics.List.rowMinHeight + 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressDim)
    }

    private func paste() {
        let pasteboard = UIPasteboard.general
        // `hasStrings` and `hasURLs` don't ask for permission, so an empty clipboard never shows the paste prompt.
        guard pasteboard.hasStrings || pasteboard.hasURLs else {
            pasteError = String(localized: "No link copied.")
            return
        }
        // Nil after a denied prompt or with pasting turned off in Settings: say so instead of doing nothing.
        guard let text = (pasteboard.string ?? pasteboard.url?.absoluteString)?.trimmingCharacters(in: .whitespacesAndNewlines)
        else {
            pasteError = Self.clipboardDenied
            return
        }
        guard !text.isEmpty else {
            pasteError = String(localized: "No link copied.")
            return
        }
        pasteError = nil
        model.handleScanned(text)
    }

    private func copyLink() {
        guard let code = state.code else { return }
        SystemActions.copy(DeepLink.shareable(code))
        DiguesHaptics.success()
        copied = true
        copiedReset?.cancel()
        copiedReset = Task {
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            copied = false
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
