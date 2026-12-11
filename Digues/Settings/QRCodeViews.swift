import Chatmail
import LocalAuthentication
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

/// Add Contact: this profile's QR code and link on top, someone else's code or link below.
struct AddContactView: View {
    let client: RPCClient
    let accountId: Int
    @State private var state = QRCodeState.loading
    @State private var scanning = false
    @State private var pasteError: String?
    /// Core's own link, which a Delta Chat app's scanner reads as an invite; the Digues link suits every camera.
    @State private var showsDeltaChatCode = false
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
                case .code(let code): QRCodeImage(text: showsDeltaChatCode ? code : DeepLink.shareable(code))
                case .failed(let message): Text(message).foregroundStyle(theme.list.destructive)
                case .loading, .finished:
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(.white)
                        .overlay { ProgressView() }
                }
            }
            .frame(width: 240, height: 240)
            // Both wordings stay laid out, so switching codes moves nothing.
            ZStack {
                Text("Scan to chat with me").opacity(showsDeltaChatCode ? 0 : 1).accessibilityHidden(showsDeltaChatCode)
                Text("Scan in the Delta Chat app").opacity(showsDeltaChatCode ? 1 : 0).accessibilityHidden(!showsDeltaChatCode)
            }
            .font(DiguesTypography.listSectionFooter)
            .foregroundStyle(theme.list.secondaryText)
            .multilineTextAlignment(.center)
            Button {
                showsDeltaChatCode.toggle()
            } label: {
                ZStack {
                    Text("Show Delta Chat Code").opacity(showsDeltaChatCode ? 0 : 1).accessibilityHidden(showsDeltaChatCode)
                    Text("Show Digues Code").opacity(showsDeltaChatCode ? 1 : 0).accessibilityHidden(!showsDeltaChatCode)
                }
                .font(DiguesTypography.listSectionFooter)
            }
            .buttonStyle(.pressDim)
            .foregroundStyle(theme.accent)
            .disabled(state.code == nil)
        }
    }

    private var myLinkButtons: some View {
        VStack(spacing: 12) {
            ShareLink(item: InviteLink.message(state.code ?? "")) { Text("Share My Link") }
                .buttonStyle(.primary)
                .disabled(state.code == nil)
            CopyButton(title: "Copy My Link", isEnabled: state.code != nil) {
                if let code = state.code { SystemActions.copy(DeepLink.shareable(code)) }
            }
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
}

/// Offers this profile to a new device; the transfer runs while the screen stays open. The code unlocks the whole
/// profile: a warning under Copy, a copy that stays on this iPhone for two minutes, and no Share.
struct AddSecondDeviceView: View {
    let client: RPCClient
    let accountId: Int
    @State private var state = QRCodeState.loading
    @State private var transferTask: Task<Void, Never>?
    // Set once the owner check passed, so leaving never stops a process this screen didn't start.
    @State private var started = false
    @Environment(\.diguesTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isSceneCaptured) private var isSceneCaptured

    private static let instructions: LocalizedStringKey =
        "On the new device, choose \u{201C}I Already Have a Profile\u{201D} and scan or paste this code. Keep this screen open until the transfer ends."

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 16)
                    VStack(spacing: 12) {
                        code.frame(width: 280, height: 280)
                        // The instructions keep their room in every state, so nothing moves.
                        ZStack {
                            Text(Self.instructions).hidden()
                            footer
                        }
                        .font(DiguesTypography.listSectionFooter)
                        .foregroundStyle(theme.list.secondaryText)
                        .multilineTextAlignment(.center)
                    }
                    Spacer(minLength: 24)
                    ZStack(alignment: .top) {
                        copyBlock
                            .opacity(state == .finished || isFailed ? 0 : 1)
                            .accessibilityHidden(state == .finished || isFailed)
                        if state == .finished {
                            Button("Done") { dismiss() }.buttonStyle(.primary)
                        } else if isFailed {
                            Button("Try Again") { start() }.buttonStyle(.primary)
                        }
                    }
                    Spacer(minLength: 16)
                }
                .padding(.horizontal, DiguesMetrics.List.insetGroupedMargin)
                .frame(minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(theme.list.blocksBackground)
        .navigationTitle("Link a Device")
        .navigationBarTitleDisplayMode(.inline)
        // The transfer dies if the phone locks while the person is busy with the other device.
        .onChange(of: state, initial: true) { _, state in
            UIApplication.shared.isIdleTimerDisabled = state == .loading || state.code != nil
            if state == .finished {
                DiguesHaptics.success()
                AccessibilityNotification.Announcement(String(localized: "Transfer finished. The new device is ready.")).post()
            }
        }
        // Back after leaving (another tab): the transfer was stopped, so a new one starts.
        .onAppear { if transferTask?.isCancelled != false { start() } }
        .onDisappear {
            transferTask?.cancel()
            UIApplication.shared.isIdleTimerDisabled = false
            if started, state != .finished {
                Task { _ = try? await client.request("stop_ongoing_process", [accountId], as: String?.self) }
            }
        }
    }

    private var isFailed: Bool { if case .failed = state { true } else { false } }

    @ViewBuilder private var code: some View {
        switch state {
        case .loading:
            RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white).overlay { ProgressView() }
        case .code(let code):
            // The code gives away the profile: kept out of the app switcher's snapshot and screen recordings.
            if scenePhase == .active, !isSceneCaptured {
                QRCodeImage(text: code)
            } else {
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white)
            }
        case .finished:  // the footer says it in words
            Image(systemName: "checkmark.circle.fill")
                .font(DiguesFont(size: 72))
                .foregroundStyle(.green)
                .accessibilityHidden(true)
        case .failed(let message):
            Text(message)
                .font(DiguesTypography.listSectionFooter)
                .foregroundStyle(theme.list.destructive)
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder private var footer: some View {
        switch state {
        case .loading, .code: Text(Self.instructions)
        case .finished: Text("Transfer finished. The new device is ready.")
        case .failed: EmptyView()  // the message in the code's place says it
        }
    }

    private var copyBlock: some View {
        VStack(spacing: 12) {
            CopyButton(title: "Copy Code", isEnabled: state.code != nil) {
                guard let code = state.code else { return }
                UIPasteboard.general.setItems(
                    [[UTType.utf8PlainText.identifier: code]],
                    options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(120)])
            }
            VStack(spacing: 4) {
                Text("Anyone with this code gets your profile, chats and keys.")
                Text("Pastes only on this iPhone, for 2 minutes.")
            }
            .font(DiguesTypography.listSectionFooter)
            .foregroundStyle(theme.list.secondaryText)
            .multilineTextAlignment(.center)
        }
    }

    /// Starts a transfer once the previous one has ended: core runs one backup process at a time.
    private func start() {
        let previous = transferTask
        transferTask = Task {
            if let previous {
                previous.cancel()
                // A failed code request can leave the earlier provide_backup waiting.
                if started { _ = try? await client.request("stop_ongoing_process", [accountId], as: String?.self) }
                await previous.value
                // shortcut: this waits for Swift only; the owner prompt in transfer() gives core the time to free its
                // process slot. Poll core if that prompt ever goes.
                guard !Task.isCancelled else { return }
            }
            await transfer()
        }
    }

    private func transfer() async {
        state = .loading
        started = false
        do {
            try await DeviceOwner.confirm(String(localized: "Link a new device to this profile"))
            // Left the screen during the prompt: no transfer may start after its cleanup ran.
            try Task.checkCancellation()
        } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
            dismiss()  // the person said no: back to Settings, not an error
            return
        } catch {
            if !Task.isCancelled { state = .failed(error.localizedDescription) }
            return
        }
        started = true
        // provide_backup blocks until the transfer ends; get_backup_qr waits until it's ready.
        async let qr: Void = { @MainActor in
            // A code or error that arrives after the transfer ended, or for an earlier attempt, is ignored.
            do {
                let code = try await client.request("get_backup_qr", [accountId], as: String.self)
                if !Task.isCancelled, state == .loading { state = .code(code) }
            } catch {
                if !Task.isCancelled, state == .loading { state = .failed(error.localizedDescription) }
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
}

/// The tinted Copy button of the QR screens; it reads "Copied" for a moment after `copy` runs.
private struct CopyButton: View {
    let title: LocalizedStringKey
    let isEnabled: Bool
    let copy: () -> Void
    @State private var copied = false
    @State private var copies = 0
    @State private var copiedReset: Task<Void, Never>?
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Button {
            copy()
            DiguesHaptics.success()
            copies += 1
            copied = true
            copiedReset?.cancel()
            copiedReset = Task {
                do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                copied = false
            }
        } label: {
            Label(copied ? "Copied" : title, systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(DiguesTypography.primaryButton)
                .foregroundStyle(theme.accent)
                .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Onboarding.primaryButtonHeight)
                .background(
                    theme.accent.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: DiguesMetrics.Onboarding.primaryButtonRadius, style: .continuous)
                )
        }
        .buttonStyle(PressDimStyle(flash: copies))
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
        .onDisappear { copiedReset?.cancel() }
    }
}
