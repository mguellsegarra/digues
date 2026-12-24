import Chatmail
import LocalAuthentication
import SwiftUI
import UniformTypeIdentifiers

/// Black-on-white QR for a Delta Chat code (invite or second-device backup).
struct QRCodeImage: View {
    let text: String
    var cornerRadius: CGFloat = 24
    var quietZone: CGFloat = 20
    var badge: QRBadge?

    var body: some View {
        if let image = Self.render(text, highErrorCorrection: badge != nil) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .overlay {
                    if let badge {
                        badgeOverlay(badge)
                    }
                }
                .padding(quietZone)
                .background(.white, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color(.separator).opacity(0.4), lineWidth: 0.5)
                }
                .accessibilityLabel("QR code")
        }
    }

    @ViewBuilder private func badgeOverlay(_ badge: QRBadge) -> some View {
        let icon = Image(badge.assetName)
            .resizable()
            .scaledToFit()
            .frame(width: 36, height: 36)
        Group {
            if badge.clipsToIconShape {
                icon.clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                icon
            }
        }
        .padding(4)
        .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }

    static func render(_ text: String, highErrorCorrection: Bool = false) -> UIImage? {
        QRImage.renderCGImage(text, highErrorCorrection: highErrorCorrection).map(UIImage.init(cgImage:))
    }
}

/// Pill segmented switcher with app icons for choosing between Digues and Delta Chat QR codes.
private struct QRFormatPicker: View {
    @Binding var selection: QRBadge
    @Namespace private var indicator
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(QRBadge.allCases, id: \.self) { option in
                let isSelected = selection == option
                Button {
                    withAnimation(.snappy(duration: 0.22)) { selection = option }
                } label: {
                    HStack(spacing: 6) {
                        badgeIcon(option)
                        Text(verbatim: option.title)
                            .font(DiguesFont(size: 13, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? theme.list.primaryText : theme.list.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(theme.list.blockCardBackground)
                                .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
                                .matchedGeometryEffect(id: "selection", in: indicator)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color(.tertiarySystemFill), in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Invite format")
    }

    @ViewBuilder private func badgeIcon(_ badge: QRBadge) -> some View {
        let icon = Image(badge.assetName)
            .resizable()
            .scaledToFit()
            .frame(width: 18, height: 18)
        if badge.clipsToIconShape {
            icon.clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
        } else {
            icon
        }
    }
}

/// What a QR screen shows; only `code` can be copied or shared.
private enum QRCodeState: Equatable {
    case loading, code(String), finished, failed(String)

    var code: String? { if case .code(let code) = self { code } else { nil } }
}

/// Add Member's Invite by Link: the group's QR code and link, to share or copy.
struct GroupInviteView: View {
    let chatName: String
    let load: () async throws -> String
    @State private var state = QRCodeState.loading
    @State private var badge: QRBadge = .digues
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 16)
                    InviteQR(state: state, badge: $badge)
                    Spacer(minLength: 24)
                    InviteLinkButtons(state: state, badge: badge, chatName: chatName)
                    Spacer(minLength: 16)
                }
                .padding(.horizontal, DiguesMetrics.List.insetGroupedMargin)
                .frame(minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(theme.list.blocksBackground)
        .navigationTitle(Text("Invite to \(chatName)"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { state = .code(try await load()) } catch {
                // Leaving the screen cancels the load; that isn't an error to show.
                if !Task.isCancelled { state = .failed(error.localizedDescription) }
            }
        }
    }
}

/// An invite's format picker, QR code and who it suits.
private struct InviteQR: View {
    let state: QRCodeState
    @Binding var badge: QRBadge
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        VStack(spacing: 12) {
            QRFormatPicker(selection: $badge)
                .frame(maxWidth: max(240, DiguesTypography.scaled(220, for: dynamicTypeSize)))
                .disabled(state.code == nil)
            // Same size while loading, so nothing moves when the code arrives.
            Group {
                switch state {
                case .code(let code):
                    QRCodeImage(text: DeepLink.shareable(code, for: badge), badge: badge)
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
                Text("For iPhone or Mac, with or without Digues.")
                    .opacity(badge == .digues ? 1 : 0)
                    .accessibilityHidden(badge != .digues)
                Text("For Android, or anyone using Delta Chat.")
                    .opacity(badge == .deltaChat ? 1 : 0)
                    .accessibilityHidden(badge != .deltaChat)
            }
            .font(DiguesTypography.listSectionFooter)
            .foregroundStyle(theme.list.secondaryText)
            .multilineTextAlignment(.center)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Share and Copy for an invite link; `chatName` set for a group.
private struct InviteLinkButtons: View {
    let state: QRCodeState
    let badge: QRBadge
    var chatName: String?

    var body: some View {
        VStack(spacing: 12) {
            ShareLink(item: InviteLink.message(state.code ?? "", for: badge, chatName: chatName)) {
                Text(chatName == nil ? "Share My Link" : "Share Link")
            }
            .buttonStyle(.primary)
            .disabled(state.code == nil)
            CopyButton(title: chatName == nil ? "Copy My Link" : "Copy Link", isEnabled: state.code != nil) {
                if let code = state.code { SystemActions.copy(DeepLink.shareable(code, for: badge)) }
            }
        }
    }
}

/// Add Contact: this profile's QR code and link on top, someone else's code or link below.
struct AddContactView: View {
    let client: any CoreClient
    let accountId: Int
    @State private var state = QRCodeState.loading
    @State private var scanning = false
    @State private var pasteError: String?
    /// Core's own link works in Delta Chat's scanner and on Android; the Digues link suits iPhone and Mac.
    @State private var badge: QRBadge = .digues
    @Environment(AppModel.self) private var model
    @Environment(\.diguesTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // The three groups share the free height evenly and scroll only when they no longer fit.
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 16)
                    InviteQR(state: state, badge: $badge)
                    Spacer(minLength: 24)
                    InviteLinkButtons(state: state, badge: badge)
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
                Text(InviteClipboard.deniedMessage).hidden()  // the longest paste error
                if let pasteError { Text(pasteError).foregroundStyle(theme.list.destructive) }
            }
            .font(DiguesTypography.listSectionFooter)
            .padding(.horizontal, 16)
        }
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
        switch InviteClipboard.read() {
        case .text(let text):
            pasteError = nil
            model.handleScanned(text)
        case .empty:
            pasteError = InviteClipboard.emptyMessage
        case .denied:
            pasteError = InviteClipboard.deniedMessage
        }
    }
}

/// Safe clipboard read for invite links; checks `hasStrings`/`hasURLs` first so empty pasteboards don't trigger a prompt.
@MainActor enum InviteClipboard {
    enum ReadResult {
        case text(String)
        case empty
        case denied
    }

    static var emptyMessage: String {
        String(localized: "No link copied.")
    }

    static var deniedMessage: String {
        String(localized: "Digues can’t read the clipboard. Allow pasting for Digues in Settings.")
    }

    static func read() -> ReadResult {
        let pasteboard = UIPasteboard.general
        guard pasteboard.hasStrings || pasteboard.hasURLs else { return .empty }
        guard let text = (pasteboard.string ?? pasteboard.url?.absoluteString)?.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return .denied }
        return text.isEmpty ? .empty : .text(text)
    }
}

/// Offers this profile to a new device; the transfer runs while the screen stays open. The code unlocks the whole
/// profile: a warning under Copy, a copy that stays on this iPhone for two minutes, and no Share.
struct AddSecondDeviceView: View {
    let client: RPCClient
    let accountId: Int
    let events: EventDispatcher
    @State private var state = QRCodeState.loading
    @State private var transferTask: Task<Void, Never>?
    // Transfer progress in thousandths, set once the new device reached this one: leaving now breaks the transfer.
    @State private var progress: Int?
    @State private var confirmingStop = false
    // Set once the owner check passed, so leaving never stops a process this screen didn't start.
    @State private var started = false
    @Environment(\.diguesTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isSceneCaptured) private var isSceneCaptured

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 24) {
                    Spacer(minLength: 0)
                    stage
                    // Every state's action shares one slot, so the card above never moves.
                    ZStack(alignment: .top) {
                        copyBlock
                            .opacity(showsCode ? 1 : 0)
                            .accessibilityHidden(!showsCode)
                        if isTransferring {
                            Button("Stop Transfer", role: .destructive) { confirmingStop = true }
                                .font(DiguesTypography.primaryButton)
                                .frame(maxWidth: .infinity, minHeight: DiguesMetrics.Onboarding.primaryButtonHeight)
                        } else if state == .finished {
                            Button("Done") { dismiss() }.buttonStyle(.primary)
                        } else if isFailed {
                            Button("Try Again") { start() }.buttonStyle(.primary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(DiguesMetrics.List.insetGroupedMargin)
                .frame(minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(theme.list.blocksBackground)
        .navigationTitle("Link a Device")
        .navigationBarTitleDisplayMode(.inline)
        // Hiding Back also turns off the swipe back, so only a confirmed Cancel stops a running transfer.
        .navigationBarBackButtonHidden(isTransferring)
        .alert("Stop the transfer?", isPresented: $confirmingStop) {
            Button("Stop Transfer", role: .destructive) { dismiss() }
            Button("Keep Transferring", role: .cancel) {}
        } message: {
            Text("The new device won't get your profile.")
        }
        // Core reports progress only once the new device has connected and proved it has the code.
        .coreEvents(events) { event in
            if event.contextId == accountId, event.kind == .imexProgress, let value = event.progress, value > 0, state.code != nil
            {
                progress = value
            }
        }
        .onChange(of: isTransferring) { _, transferring in
            if transferring {
                AccessibilityNotification.Announcement(String(localized: "Transferring profile\u{2026}")).post()
            } else {
                // A transfer that finished or failed while the alert was up has nothing left to stop.
                confirmingStop = false
            }
        }
        // The transfer dies if the phone locks while the person is busy with the other device.
        .onChange(of: state, initial: true) { _, state in
            UIApplication.shared.isIdleTimerDisabled = state == .loading || state.code != nil
            if state == .finished {
                DiguesHaptics.success()
                AccessibilityNotification.Announcement(String(localized: "Device linked")).post()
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
    private var isTransferring: Bool { progress != nil && state.code != nil }
    private var showsCode: Bool { state == .loading || (state.code != nil && !isTransferring) }

    /// One card for every state; the code layout is the tallest, so it sets the card's size.
    private var stage: some View {
        ZStack {
            codeLayout.hidden().accessibilityHidden(true)
            switch state {
            case .finished:
                result(symbol: "checkmark.circle.fill", color: .green, title: "Device linked") {
                    Text("Your profile is ready on the new device. You can leave this screen now.")
                }
            case .failed(let message):
                result(symbol: "exclamationmark.circle.fill", color: .red, title: "Transfer failed") { Text(message) }
            default:
                codeLayout
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(
            theme.list.blockCardBackground,
            in: RoundedRectangle(cornerRadius: DiguesMetrics.List.insetGroupedCardRadius, style: .continuous))
    }

    private var codeLayout: some View {
        VStack(spacing: 20) {
            slot.frame(width: 232, height: 232)
            // Both titles reserve their height, so a two-line translation never resizes the card.
            ZStack {
                stageTitle("Scan on your new device", shown: !isTransferring)
                stageTitle("Transferring profile\u{2026}", shown: isTransferring)
            }
            steps
        }
    }

    private func stageTitle(_ title: LocalizedStringKey, shown: Bool) -> some View {
        Text(title)
            .font(DiguesTypography.stageTitle)
            .foregroundStyle(theme.list.primaryText)
            .opacity(shown ? 1 : 0)
            .accessibilityHidden(!shown)
    }

    @ViewBuilder private var slot: some View {
        switch state {
        case .code where isTransferring: progressRing
        case .code(let code):
            // The code gives away the profile: kept out of the app switcher's snapshot and screen recordings.
            if scenePhase == .active, !isSceneCaptured { QRCodeImage(text: code, quietZone: 0) } else { Color.clear }
        default: ProgressView()
        }
    }

    private var fraction: Double { Double(progress ?? 0) / 1000 }

    private var progressRing: some View {
        ZStack {
            Circle().stroke(theme.list.separator.opacity(0.5), lineWidth: 10)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(theme.accent, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.3), value: fraction)
            Text(fraction, format: .percent.precision(.fractionLength(0)))
                .font(DiguesTypography.peerInfoName)
                .monospacedDigit()
                .foregroundStyle(theme.list.primaryText)
                .contentTransition(.numericText())
        }
        .frame(width: 144, height: 144)
    }

    /// The three steps; the first two tick once the new device connects, so only the waiting stays highlighted.
    private var steps: some View {
        VStack(alignment: .leading, spacing: 0) {
            step(1, "On the new device, choose \u{201C}I Already Have a Profile\u{201D}.", done: isTransferring)
            Divider().padding(.leading, 32)
            step(2, "Scan this code, or copy and paste it there.", done: isTransferring)
            Divider().padding(.leading, 32)
            step(3, "Keep this screen open and this iPhone unlocked until the transfer finishes.", done: false)
        }
    }

    private func step(_ number: Int, _ text: LocalizedStringKey, done: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle.fill")
                .foregroundStyle(done ? theme.list.secondaryText : theme.accent)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(text).foregroundStyle(done ? theme.list.secondaryText : theme.list.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(DiguesTypography.listRowTitle)
        .padding(.vertical, 10)
    }

    private func result(symbol: String, color: Color, title: LocalizedStringKey, @ViewBuilder body: () -> Text)
        -> some View
    {
        VStack(spacing: 20) {
            Image(systemName: symbol).font(DiguesFont(size: 72)).foregroundStyle(color).accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(title).font(DiguesTypography.stageTitle).foregroundStyle(theme.list.primaryText)
                body().font(DiguesTypography.listSectionFooter).foregroundStyle(theme.list.secondaryText)
            }
            .multilineTextAlignment(.center)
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
        progress = nil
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
            // provide_backup also returns normally when the transfer failed or was dropped; only a successful one
            // stamps this key.
            let before = try await client.request("get_config", [accountId, "backup_transfer_timestamp"], as: String?.self)
            _ = try await client.request("provide_backup", [accountId], as: String?.self)
            let after = try await client.request("get_config", [accountId, "backup_transfer_timestamp"], as: String?.self)
            guard !Task.isCancelled else { return }
            state =
                after != nil && after != before
                ? .finished
                : .failed(
                    String(
                        localized:
                            "The transfer didn't finish. Try again, and keep this screen open and this iPhone unlocked."))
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
