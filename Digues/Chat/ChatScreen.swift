import Chatmail
import Photos
import QuickLook
import SwiftUI

/// A conversation, drawn with its own accent and background when it has them.
struct ChatScreen: View {
    let session: CoreSession
    let store: ChatStore
    /// The list's row for this chat: the header shows it if the push came before the chat loaded.
    var seed: ChatListItem? = nil

    var body: some View {
        ChatScreenContent(session: session, store: store, seed: seed)
            .appearanceTheme(chat: AppearanceSettings.chatKey(accountId: store.accountId, chatId: store.chatId))
    }
}

private struct ChatScreenContent: View {
    let session: CoreSession
    /// The list's row for this chat: the header shows it if the push came before the chat loaded.
    let seed: ChatListItem?
    private let store: ChatStore
    @State private var composerMode: ComposerMode?
    @State private var showsAttachments = false
    @State private var quickLookURL: URL?
    @State private var jumpTarget: Int?
    @Environment(\.tabRouter) private var tabRouter
    @State private var loadingInfo = false
    /// The profile's store, loaded before its first push and kept for later ones.
    @State private var infoStore: PeerInfoStore?
    /// The attachment sheet's photo library, started before the sheet shows.
    @State private var attachmentLibrary: PhotoLibrary?
    @State private var forwarding: ChatMessage?
    @State private var headerShown = false
    @State private var actions = ChatActions()
    @State private var keyboardHold = KeyboardHold()
    @Environment(\.diguesTheme) private var theme

    init(session: CoreSession, store: ChatStore, seed: ChatListItem? = nil) {
        self.session = session
        self.seed = seed
        self.store = store
        _composerMode = State(initialValue: store.draftReply.map(ComposerMode.reply))
    }

    var body: some View {
        GeometryReader { geometry in
            ChatHistoryView(
                items: HistoryItem.build(
                    store.messages, isGroup: store.chat?.chatType == "Group",
                    rowKeys: store.rowKeys),
                topInset: geometry.safeAreaInsets.top, bottomInset: geometry.safeAreaInsets.bottom,
                actions: actions, jumpTarget: $jumpTarget, hasNewer: store.hasNewer,
                onReachEnd: { [store] in store.reachedEnd() }, onShowNewest: { [store] in store.showNewest() }
            )
            .overlay { historyEdgeEffects(insets: geometry.safeAreaInsets) }
            .ignoresSafeArea()
        }
        .background { ChatWallpaperView().ignoresSafeArea() }
        .safeAreaInset(edge: .top, spacing: 0) { topBars }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .safeAreaPadding(.bottom, keyboardHold.held ?? 0)
        .ignoresSafeArea(.keyboard, edges: keyboardHold.held == nil ? [] : .bottom)
        .navigationTitle(store.chat?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // System glass, so the bar morphs the capsules with push, pop and the interactive pop.
            ToolbarItem(placement: .principal) { header }
                .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .topBarTrailing) { headerAvatar }
        }
        .environment(\.chatActions, actions)
        .sheet(isPresented: $showsAttachments) {
            AttachmentSheet(library: attachmentLibrary) { items, caption in
                let unsent = await store.send(items, caption: caption, quoting: replyTarget)
                // The reply went with the first attachment; keep it while nothing was sent.
                if unsent.count < items.count { composerMode = nil }
                return unsent
            }
        }
        .sheet(item: $forwarding) { message in
            ChatPicker(client: session.client, accountId: store.accountId) { chatId in
                Task { await store.forward(message, to: chatId) }
            }
        }
        .quickLookPreview($quickLookURL)
        .onChange(of: theme, initial: true) { bindActions() }
        .onChange(of: jumpTarget) { _, id in if let id { store.include(id) } }
        // A draft read after the push (slow preload) still restores its reply.
        .onChange(of: store.draftReply?.id) {
            if composerMode == nil, let reply = store.draftReply { composerMode = .reply(reply) }
        }
        .coreEvents(session.events) { [store] in store.handle($0) }
        .onAppear { store.isVisible = true }
        .task {
            // A chat that arrived loaded (ChatPreload) reloads after the push: re-rendering it mid-push holds the
            // main thread and the bar morph waits. The reload still catches earlier events and marks it noticed.
            if store.chat != nil {
                do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            }
            store.reload()
        }
        .onDisappear { store.isVisible = false }
    }

    private var replyTarget: ChatMessage? {
        if case .reply(let message) = composerMode { message } else { nil }
    }

    /// The closures live as long as the screen, so they hold bindings and a weak store, never the view: a view copy
    /// holds `actions` itself. Runs again when the theme changes, which the media viewer copies.
    private func bindActions() {
        let (mode, forwarding, quickLook, jump) = ($composerMode, $forwarding, $quickLookURL, $jumpTarget)
        actions.reply = { mode.wrappedValue = .reply($0) }
        actions.react = { [weak store] message, emoji in Task { await store?.react(message, emoji) } }
        actions.edit = { mode.wrappedValue = .edit($0) }
        actions.forward = {
            UIApplication.shared.dismissKeyboard(); forwarding.wrappedValue = $0
        }
        actions.copy = { MessageMarkup.copy($0.text) }
        actions.deleteForMe = { [weak store] message in Task { await store?.delete(message, forAll: false) } }
        actions.deleteForAll = { [weak store] message in Task { await store?.delete(message, forAll: true) } }
        // The viewer grows out of the bubble itself, so the cover must not slide up.
        actions.openMedia = { [weak store, theme] message in
            guard let store else { return }
            MediaViewerPresenter.present { close in
                MediaViewer(
                    messages: store.messages.filter(\.isViewerMedia), initialId: message.id,
                    source: .history, onClose: close
                )
                .environment(\.diguesTheme, theme)
            }
        }
        actions.openFile = { message in
            UIApplication.shared.dismissKeyboard()
            quickLook.wrappedValue = message.file.map(URL.init(fileURLWithPath:))
        }
        actions.jumpTo = { jump.wrappedValue = $0 }
        actions.download = { [weak store] message in Task { await store?.download(message) } }
        actions.pin = { [weak store] message, pinned in Task { await store?.setPinned(message, pinned) } }
        actions.isPinned = { [weak store] message in store?.pinned.contains { $0.id == message.id } == true }
        actions.hidesLinkPreview = { [weak store] message in
            guard let store else { return false }
            return LinkPreviewStore.isHidden(accountId: store.accountId, messageId: message.id, in: store.linkPreviewDefaults)
        }
    }

    private func historyEdgeEffects(insets: EdgeInsets) -> some View {
        let palette = theme.wallpaper
        return ZStack(alignment: .top) {
            Group {
                switch palette.kind {
                case .solid:
                    palette.baseBackground
                case .meshWithPattern where palette.patternIntensity < 0:
                    Color.black
                case .meshWithPattern:
                    ChatWallpaperView(wallpaper: withoutPattern(palette))
                case .gradient, .photo:
                    ChatWallpaperView(wallpaper: palette)
                }
            }
            .mask {
                ZStack {
                    edgeMask(extent: insets.top + 34, ramp: 80, top: true)
                    edgeMask(extent: insets.bottom + 20, ramp: 60, top: false)
                }
            }
            .opacity(palette.kind == .solid ? 0.85 : 0.75)

            // What scrolls under the top bar is blurred; a masked blur stands in for a variable
            // radius (UIKit's public materials don't expose one). The bottom has none: the material's
            // grey tint hid the wallpaper behind the composer, which only gets the gradient above.
            HistoryEdgeBlur(top: true).frame(height: insets.top + 34)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func withoutPattern(_ palette: DiguesTheme.WallpaperPalette) -> DiguesTheme.WallpaperPalette {
        var palette = palette
        palette.kind = .gradient
        return palette
    }

    private func edgeMask(extent: CGFloat, ramp: CGFloat, top: Bool) -> some View {
        let height = max(100, extent)
        let direction: CGFloat = top ? -1 : 1
        return LinearGradient(
            stops: [
                .init(color: .white, location: 0), .init(color: .white.opacity(0.94), location: 0.2),
                .init(color: .white.opacity(0.78), location: 0.35), .init(color: .white.opacity(0.48), location: 0.5),
                .init(color: .white.opacity(0.20), location: 0.65), .init(color: .white.opacity(0.05), location: 0.8),
                .init(color: .clear, location: 1),
            ], startPoint: top ? .top : .bottom, endPoint: top ? .bottom : .top
        )
        .frame(height: ramp)
        .frame(height: height, alignment: top ? .bottom : .top)
        .background(alignment: top ? .top : .bottom) { Color.white.frame(height: height - ramp) }
        .offset(y: direction * (height - extent))
        .frame(maxHeight: .infinity, alignment: top ? .top : .bottom)
    }

    /// The title and status sit in their own glass capsule between the back and avatar buttons.
    private var header: some View {
        Button {
            openInfo(expandAvatar: false)
        } label: {
            headerLabel
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the profile")
    }

    /// With photo access already granted, the grid's first screenful of thumbnails is decoded before the sheet
    /// rises, so no tile fills in while it slides up.
    private func openAttachments() {
        UIApplication.shared.dismissKeyboard()
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard PhotoLibrary.hasUsageDescription, status == .authorized || status == .limited,
            let screen = UIApplication.shared.activeWindow?.windowScene?.screen
        else {
            attachmentLibrary = nil
            showsAttachments = true
            return
        }
        let library = PhotoLibrary()
        attachmentLibrary = library
        // Three columns with 1pt gaps across the sheet's width; the camera tile takes the first two rows' first column.
        let side = (screen.bounds.width - 2) / 3
        Task {
            await ChatPreload.run { await library.prepare(count: 16, side: side, scale: screen.scale) }
            showsAttachments = true
        }
    }

    private func openInfo(expandAvatar: Bool) {
        guard let chat = store.chat, !chat.isDeviceChat, !loadingInfo else { return }
        if let infoStore {
            showInfo(infoStore, expandAvatar: expandAvatar)
            return
        }
        loadingInfo = true
        let info = PeerInfoStore(client: session.client, accountId: store.accountId, chatId: store.chatId)
        Task {
            await ChatPreload.run { await info.loadNow(isGroup: chat.chatType == "Group") }
            infoStore = info
            loadingInfo = false
            showInfo(info, expandAvatar: expandAvatar)
        }
    }

    private func showInfo(_ info: PeerInfoStore, expandAvatar: Bool) {
        tabRouter?.push(
            PeerInfoScreen(session: session, chatStore: store, store: info, expandAvatar: expandAvatar) { id in
                jumpTarget = id
                tabRouter?.returnHere()
            }.environment(\.chatActions, actions)
                .appearanceTheme(chat: AppearanceSettings.chatKey(accountId: store.accountId, chatId: store.chatId)))
    }

    private var headerLabel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text(store.chat?.name ?? seed?.name ?? "").font(DiguesTypography.navTitle).lineLimit(1)
                if store.chat?.isDeviceChat ?? seed?.isDeviceTalk == true { VerifiedBadgeView(kind: .deviceSystem, size: 15) }
            }
            if let subtitle {
                Text(subtitle).font(DiguesTypography.navSubtitle).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        // Title capsule: content at least 150pt wide, 14pt side insets, 44pt tall.
        .frame(minWidth: 150)
        .padding(.horizontal, 14)
        .frame(height: 44)
        .contentShape(Capsule())
        .diguesGlassPill(.panel, interactive: true)
        // The bar slides the title in from the trailing edge; it materializes on the way so it never sits
        // crisp over the previous screen's trailing button.
        .opacity(headerShown ? 1 : 0)
        .blur(radius: headerShown ? 0 : 6)
        .onAppear { withAnimation(.easeOut(duration: 0.16).delay(0.07)) { headerShown = true } }
    }

    private var subtitle: String? { store.chat.flatMap { PeerStatus.subtitle(chat: $0, peer: store.peer) } }

    /// The 38pt avatar sits 3pt inside a 44pt hit area.
    private var headerAvatar: some View {
        Button {
            openInfo(expandAvatar: true)
        } label: {
            avatar.frame(width: 44, height: 44).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Profile")
    }

    /// Bars docked under the header: voice playback, then the pinned message.
    @ViewBuilder private var topBars: some View {
        let playing = VoicePlayback.shared.messageID != nil && !VoicePlayback.shared.recording
        VStack(spacing: 8) {
            // Glass ignores the default fade, so the bars slide in from under the navigation bar instead of popping in.
            if playing { ChatVoiceBar(messages: store.messages).transition(.move(edge: .top).combined(with: .opacity)) }
            if let message = store.pinned.last {
                ChatPinnedBar(message: message, count: store.pinned.count) { jumpTarget = message.id }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, playing || !store.pinned.isEmpty ? 12 : 0)
        .animation(.spring(duration: 0.3, bounce: 0), value: store.pinned.last?.id)
        .animation(.spring(duration: 0.3, bounce: 0), value: VoicePlayback.shared.messageID)
    }

    @ViewBuilder private var avatar: some View {
        if let chat = store.chat {
            avatar(id: chat.id, name: chat.name, image: chat.profileImage, device: chat.isDeviceChat, saved: chat.isSelfTalk)
        } else if let seed {
            avatar(id: seed.id, name: seed.name, image: seed.avatarPath, device: seed.isDeviceTalk, saved: seed.isSelfTalk)
        }
    }

    @ViewBuilder private func avatar(id: Int, name: String, image: String?, device: Bool, saved: Bool) -> some View {
        if device {
            AvatarView(style: .deviceMessages, size: 38)
        } else if saved {
            AvatarView(style: .savedMessages, size: 38)
        } else {
            AvatarView(
                id: id, name: name,
                image: image.flatMap { UIImage.downsampled(contentsOfFile: $0, maxPixelSize: 300) }, size: 38)
        }
    }

    /// Device chat is read-only: a glass pill shows where the composer would be.
    @ViewBuilder private var bottomBar: some View {
        if store.chat?.isDeviceChat == true {
            Text("Messages from Digues about your profile")
                .font(DiguesTypography.servicePill)
                .foregroundStyle(.primary.opacity(0.85))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                // 40pt at the default text size; wraps and grows at large sizes.
                .frame(minHeight: 40)
                .diguesGlassPill()
                .padding(.bottom, 8)
        } else if store.chat?.canSend == true {
            ComposerBar(
                mode: $composerMode, draft: store.draft ?? "",
                onSendText: { text, mode, hidesLinkPreview in
                    await store.send(text, mode: mode, hidesLinkPreview: hidesLinkPreview)
                },
                onAttach: openAttachments,
                onSendVoice: { url in
                    let quoting = replyTarget
                    return await store.send(
                        [
                            OutgoingAttachment(
                                url: url, viewtype: "Voice",
                                filename: url.lastPathComponent)
                        ],
                        caption: nil, quoting: quoting
                    ).isEmpty
                },
                onSendInline: { result, kind in
                    let quoting = replyTarget
                    let file: URL
                    do { file = try await InlineSearch.download(result) } catch {
                        Log.warning("Inline result download failed: \(error.localizedDescription)")
                        return false
                    }
                    defer { try? FileManager.default.removeItem(at: file) }
                    return await store.send(
                        [
                            OutgoingAttachment(
                                url: file, viewtype: kind == .gif ? "Gif" : "Image", filename: file.lastPathComponent)
                        ],
                        caption: nil, quoting: quoting
                    ).isEmpty
                },
                newestMessageId: store.messages.last?.id,
                onLeave: { [store] text, mode in
                    let reply: ChatMessage? = if case .reply(let message) = mode { message } else { nil }
                    Task { await store.saveDraft(text, replyingTo: reply) }
                })
        }
    }
}

/// Pinned-message panel: a glass capsule with an accent rule, "Pinned Message" and the text.
private struct ChatPinnedBar: View {
    let message: ChatMessage
    let count: Int
    let onTap: () -> Void
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                Capsule().fill(theme.accent).frame(width: 2.5, height: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text(count > 1 ? "Pinned Message #\(count)" : "Pinned Message")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(theme.accent)
                    Text(summary)
                        .font(.system(size: 15))
                        .foregroundStyle(.primary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "pin")
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 18)
            .padding(.trailing, 16)
            .frame(height: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .diguesGlassPill(.panel, interactive: true)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityLabel("Pinned message: \(summary)")
    }

    private var summary: String {
        if !message.text.isEmpty { return message.text.replacingOccurrences(of: "\n", with: " ") }
        return message.kindName ?? message.fileName ?? String(localized: "Message")
    }
}

extension ChatMessage {
    /// What a message without text is called; nil for kinds better known by their file name.
    var kindName: String? {
        switch viewType {
        case "Image": String(localized: "Photo")
        case "Video": String(localized: "Video")
        case "Voice": String(localized: "Voice message")
        case "Gif": String(localized: "GIF")
        case "Sticker": String(localized: "Sticker")
        default: nil
        }
    }
}

/// Media playback panel: play/pause, who sent the voice message, close, and a progress line.
private struct ChatVoiceBar: View {
    let messages: [ChatMessage]
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        let playback = VoicePlayback.shared
        // Ids repeat across profiles, so a message only matches with the same file.
        let message = messages.first { $0.id == playback.messageID && $0.file.map(URL.init(fileURLWithPath:)) == playback.url }
        HStack(spacing: 0) {
            Button {
                if let url = playback.url { try? playback.toggle(url, messageID: playback.messageID) }
            } label: {
                Image(systemName: playback.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 17))
                    .frame(width: 44, height: 40)
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(playback.playing ? "Pause" : "Play")
            VStack(spacing: 0) {
                Text(playback.sender ?? message?.voiceSenderName ?? "")
                    .font(.system(size: 13, weight: .medium))
                Text("Voice Message").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            Button {
                playback.stop()
            } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .medium)).frame(width: 44, height: 40)
            }
            .accessibilityLabel("Stop")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .frame(height: 40)
        .overlay(alignment: .bottomLeading) {
            GeometryReader { geometry in
                Capsule().fill(theme.accent)
                    .frame(
                        width: geometry.size.width * (playback.duration > 0 ? playback.position / playback.duration : 0),
                        height: 2
                    )
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .padding(.horizontal, 20)
            .allowsHitTesting(false)
        }
        .diguesGlassPill(.panel)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// A blur that is full strength at the screen edge and fades out toward the content.
private struct HistoryEdgeBlur: UIViewRepresentable {
    let top: Bool

    final class View: UIVisualEffectView {
        let gradient = CAGradientLayer()
        override func layoutSubviews() {
            super.layoutSubviews()
            gradient.frame = bounds
        }
    }

    func makeUIView(context: Context) -> View {
        let view = View(effect: UIBlurEffect(style: .systemThinMaterial))
        view.gradient.colors = [
            UIColor.black.cgColor, UIColor.black.cgColor, UIColor.black.withAlphaComponent(0.5).cgColor, UIColor.clear.cgColor,
        ]
        view.gradient.locations = [0, 0.45, 0.75, 1]
        view.gradient.startPoint = CGPoint(x: 0.5, y: top ? 0 : 1)
        view.gradient.endPoint = CGPoint(x: 0.5, y: top ? 1 : 0)
        view.layer.mask = view.gradient
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: View, context: Context) {}
}

/// One row of the chat history, with the bubble merge rules already applied.
enum HistoryItem: Identifiable {
    case day(Date, firstMessageId: Int)
    case service(id: Int, text: String)
    /// `key` is the id the row was first shown with: a sent message keeps its pending row's id, so its cell stays.
    case message(ChatMessage, position: BubbleMergePosition, showsName: Bool, showsAvatar: Bool, groupColumn: Bool, key: Int)

    var id: String {
        switch self {
        // Core keeps send order, so the same day can appear twice; key by the message that opens the run.
        case .day(_, let firstMessageId): "day-\(firstMessageId)"
        case .service(let id, _): "msg-\(id)"
        case .message(_, _, _, _, _, let key): "msg-\(key)"
        }
    }

    static func build(
        _ messages: [ChatMessage], isGroup: Bool, rowKeys: [Int: Int] = [:],
        calendar: Calendar = .current
    ) -> [HistoryItem] {
        var items: [HistoryItem] = []
        for (index, message) in messages.enumerated() {
            let day = message.sortDate
            if index == 0 || !calendar.isDate(messages[index - 1].sortDate, inSameDayAs: day) {
                items.append(.day(calendar.startOfDay(for: day), firstMessageId: rowKeys[message.id] ?? message.id))
            }
            if message.isInfo {
                items.append(.service(id: message.id, text: message.text))
                continue
            }
            let above = index > 0 && merges(messages[index - 1], message, calendar)
            let below = index + 1 < messages.count && merges(message, messages[index + 1], calendar)
            let incomingGroup = isGroup && !message.isOutgoing
            items.append(
                .message(
                    message, position: .from(hasMergedAbove: above, hasMergedBelow: below),
                    showsName: incomingGroup && !above, showsAvatar: incomingGroup && !below,
                    groupColumn: incomingGroup, key: rowKeys[message.id] ?? message.id))
        }
        return items
    }

    /// Same sender, same day, both regular messages, and within a 10-minute window.
    private static func merges(_ a: ChatMessage, _ b: ChatMessage, _ calendar: Calendar) -> Bool {
        !a.isInfo && !b.isInfo && a.fromId == b.fromId && calendar.isDate(a.sortDate, inSameDayAs: b.sortDate)
            && abs(b.date.timeIntervalSince(a.date)) < DiguesMetrics.Bubble.mergeTimeWindow
    }
}

extension ChatMessage {
    /// Messages the full-screen viewer pages through.
    var isViewerMedia: Bool { ["Image", "Gif", "Video"].contains(viewType) && file != nil }
    var date: Date { Date(timeIntervalSince1970: Double(timestamp)) }
    /// Groups messages by day in the order core sorts them.
    var sortDate: Date { Date(timeIntervalSince1970: Double(sortTimestamp)) }
}
