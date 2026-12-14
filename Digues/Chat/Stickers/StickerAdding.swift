import Chatmail
import SwiftUI

extension View {
    /// Keeps a received sticker: opens its local or history pack, requests it from its bot, or picks/names a pack,
    /// and hosts the chat's sticker pack and catalog sheets outside `ChatScreenContent.body`.
    func addingSticker(
        _ message: Binding<ChatMessage?>,
        previewingPack: Binding<ChatMessage?> = .constant(nil),
        browsingCatalog: Binding<StickerCatalogTarget?> = .constant(nil),
        session: CoreSession,
        actions: ChatActions
    ) -> some View {
        modifier(
            StickerAdding(
                message: message, previewingPack: previewingPack, browsingCatalog: browsingCatalog, session: session,
                actions: actions))
    }
}

private struct StickerAdding: ViewModifier {
    @Binding var message: ChatMessage?
    @Binding var previewingPack: ChatMessage?
    @Binding var browsingCatalog: StickerCatalogTarget?
    let session: CoreSession
    let actions: ChatActions
    @State private var choosingPack: ChatMessage?
    @State private var namingPack: ChatMessage?
    @State private var newPack = ""
    @State private var error: String?
    /// A pack already holding the tapped sticker: shown with its remove button instead of the add menu.
    @State private var ownedPack: StickerPack?
    /// A `.stickers.xdc` message already in this profile's chat history that holds the tapped sticker's pack.
    @State private var historyPack: ChatMessage?
    /// A sticker whose `.tgs` carries a bot/pack reference not yet present locally: fetches the pack from its bot.
    @State private var remotePack: RemotePackTarget?
    /// A sticker sent from a named pack the receiver lacks: added to a pack of that name in one tap.
    @State private var namedSticker: NamedSticker?
    @State private var lookup: Task<Void, Never>?
    private let library = StickerLibrary.shared

    func body(content: Content) -> some View {
        content
            .onChange(of: message?.id) { _, _ in
                guard let message else { return }
                self.message = nil
                lookup?.cancel()
                lookup = Task {
                    // The library may not have been read yet in this chat.
                    await library.reload().value
                    let pack = if let file = message.file { await library.pack(holding: file) } else { StickerPack?.none }
                    guard !Task.isCancelled else { return }
                    if let pack {
                        ownedPack = pack
                        return
                    }
                    let file = message.file
                    let ref =
                        if let file, message.isLottieSticker {
                            await LottieSticker.packRef(in: file)
                        } else {
                            StickerPackRef?.none
                        }
                    let packTitle = message.fileName.flatMap(Sticker.init(fileName:)).flatMap {
                        StickerPackInstall.packName($0.pack)
                    }
                    guard !Task.isCancelled else { return }

                    if ref != nil || packTitle != nil,
                        let found = await StickerPackInstall.findPackMessage(
                            accountId: actions.accountId, ref: ref, packTitle: packTitle, client: session.client)
                    {
                        await StickerPackInstall.shared.load(
                            accountId: actions.accountId, chatId: found.chatId, messageId: found.id, file: found.file,
                            library: library)
                        guard !Task.isCancelled else { return }
                        if StickerPackInstall.shared.state(accountId: actions.accountId, messageId: found.id)?.pack != nil {
                            historyPack = found
                            return
                        }
                    }

                    if let file, let ref, let botInvite = ref.botInvite {
                        let knownBotName = await Self.existingBotName(
                            accountId: actions.accountId, address: botInvite.address, client: session.client)
                        guard !Task.isCancelled else { return }
                        remotePack = RemotePackTarget(
                            message: message, file: file, packTitle: packTitle ?? ref.pack, ref: ref, botInvite: botInvite,
                            knownBotName: knownBotName)
                    } else if let file, let packTitle {
                        namedSticker = NamedSticker(message: message, file: file, pack: packTitle)
                    } else if library.packs.isEmpty {
                        name(message)
                    } else {
                        choosingPack = message
                    }
                }
            }
            .onDisappear { lookup?.cancel() }
            .sheet(item: $ownedPack) { OwnedStickerPackSheet(pack: $0, actions: actions) }
            .sheet(item: $historyPack) { StickerPackSheet(message: $0, actions: actions) }
            .sheet(item: $previewingPack) { StickerPackSheet(message: $0, actions: actions) }
            .sheet(item: $browsingCatalog) { target in
                StickerCatalogSheet(message: target.message, catalog: target.catalog, session: session, actions: actions)
            }
            .sheet(item: $remotePack) { target in
                RemoteStickerPackSheet(target: target, session: session, actions: actions) {
                    add(target.message, to: target.packTitle)
                }
            }
            .sheet(item: $namedSticker) { named in
                NamedStickerSheet(sticker: named) { add(named.message, to: named.pack) }
            }
            .diguesAlert(item: $choosingPack) { message in
                var actions = library.packs.map { pack in
                    DiguesAlertAction(verbatim: pack.name, id: "pack-\(pack.name)") { add(message, to: pack.name) }
                }
                actions.append(DiguesAlertAction("New Pack…", style: .default) { name(message) })
                actions.append(.cancel())
                return DiguesAlertModel(
                    title: String(localized: "Add to Stickers"),
                    message: nil,
                    layout: .vertical,
                    actions: actions
                )
            }
            .alert(
                "New Pack", isPresented: Binding(get: { namingPack != nil }, set: { if !$0 { namingPack = nil } }),
                presenting: namingPack
            ) { message in
                TextField("Pack name", text: $newPack)
                Button("Cancel", role: .cancel) {}
                Button("Add") {
                    if let pack = Sticker.sanitizedPack(newPack) { add(message, to: pack) }
                }
            }
            .alert("Stickers", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: {
                Text(error ?? "")
            }
    }

    private func name(_ message: ChatMessage) {
        newPack = ""
        namingPack = message
    }

    private func add(_ message: ChatMessage, to pack: String) {
        guard let file = message.file else { return }
        Task {
            do {
                if try await library.add(file: file, to: pack) == false {
                    error = String(localized: "This sticker is already in \(pack).")
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// Returns the display name of an existing non-blocked bot contact for `address`, or nil when not yet known.
    private static func existingBotName(
        accountId: Int, address: String, client: any CoreClient
    ) async -> String? {
        guard let contactId = try? await client.request("lookup_contact_id_by_addr", [accountId, address], as: Int?.self),
            let contact = try? await client.request("get_contact", [accountId, contactId], as: PeerContact.self),
            !contact.isBlocked, contact.isBot
        else { return nil }
        return contact.displayName.isEmpty ? address : contact.displayName
    }
}

/// A pack on this device, opened from one of its stickers in a chat or from the sticker catalog.
struct OwnedStickerPackSheet: View {
    let pack: StickerPack
    let actions: ChatActions
    @State private var peek = StickerPeek()
    @Environment(\.dismiss) private var dismiss
    private let library = StickerLibrary.shared

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                Text(pack.name).font(DiguesTypography.navTitle)
                Text("\(pack.stickers.count) Stickers").font(DiguesTypography.navSubtitle).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .padding(EdgeInsets(top: 20, leading: 16, bottom: 12, trailing: 16))
            .frame(maxWidth: .infinity)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 5), spacing: 0) {
                    ForEach(pack.stickers) { sticker in
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay { StickerThumbnail(path: library.path(sticker)).padding(4) }
                            .accessibilityElement()
                            .accessibilityLabel(sticker.emoji.isEmpty ? String(localized: "Sticker") : sticker.emoji)
                            .accessibilityAddTraits(.isImage)
                            .stickerPeek(peek, id: sticker.id) { peeked(sticker) }
                    }
                }
                .padding(.horizontal, 8)
            }
            .scrollIndicators(.hidden)
        }
        .onDisappear { peek.close() }
        .safeAreaInset(edge: .bottom) {
            Button(role: .destructive) {
                Task {
                    await library.remove(pack)
                    StickerPackInstall.shared.removed(packNamed: pack.name)
                    dismiss()
                }
            } label: {
                Text("Remove \(pack.stickers.count) Stickers").frame(maxWidth: .infinity).foregroundStyle(.red)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .padding(EdgeInsets(top: 8, leading: 30, bottom: 8, trailing: 30))
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(.regularMaterial)
    }

    private func peeked(_ sticker: Sticker) -> StickerPeek.Sticker {
        let path = library.path(sticker)
        let view =
            StickerPackInstall.isLottie(sticker.fileName)
            ? AnyView(LottieStickerView(path: path)) : AnyView(StickerThumbnail(path: path))
        return StickerPeek.Sticker(id: sticker.id, emoji: sticker.emoji, view: view) {
            library.noteSent(sticker)
            Task { _ = await actions.sendSticker(URL(fileURLWithPath: path), sticker.fileName) }
            dismiss()
        }
    }
}

private struct RemotePackTarget: Identifiable {
    let message: ChatMessage
    let file: String
    let packTitle: String
    let ref: StickerPackRef
    let botInvite: StickerPackRef.BotInvite
    let knownBotName: String?
    var id: Int { message.id }
}

/// Tracks a `/pack` message sent by Digues itself so it is deleted for everyone once the pack arrives or the user
/// retries, without ever touching messages the user typed. Deleting a message still queued cancels its send, so a
/// timeout or a dismissal keeps it: the pack can still arrive later.
struct StickerPackCommandCleanup: Equatable, Sendable {
    struct Sent: Equatable, Sendable {
        let accountId: Int
        let messageId: Int
    }

    private(set) var sent: Sent?

    /// Records the id returned by Digues's own `sendMsg` for `/pack`, with its profile; ignores non-positive ids.
    mutating func recordSent(accountId: Int, messageId: Int) {
        guard messageId > 0 else { return }
        sent = Sent(accountId: accountId, messageId: messageId)
    }

    /// Returns the Digues-sent message to delete once the pack arrives or the user retries.
    mutating func takeMessageToDelete() -> Sent? {
        defer { sent = nil }
        return sent
    }
}

/// Fetches a sticker pack from the bot named in the `.tgs` metadata after one explicit confirmation naming the bot's address.
private struct RemoteStickerPackSheet: View {
    enum Phase {
        case confirmBot
        case connecting
        case fetching(botChatId: Int)
        case ready(ChatMessage)
        case timedOut(botChatId: Int)
        case failed(String)
    }

    let target: RemotePackTarget
    let session: CoreSession
    let actions: ChatActions
    let addSingle: () -> Void

    @State private var phase: Phase
    @State private var requestTask: Task<Void, Never>?
    @State private var checkTask: Task<Void, Never>?
    @State private var commandCleanup = StickerPackCommandCleanup()
    @State private var botName: String
    @State private var shimmerPhase = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model

    private static let placeholderCount = 15
    private static let fetchTimeout: Duration = .seconds(25)

    init(target: RemotePackTarget, session: CoreSession, actions: ChatActions, addSingle: @escaping () -> Void) {
        self.target = target
        self.session = session
        self.actions = actions
        self.addSingle = addSingle
        _phase = State(initialValue: .confirmBot)
        _botName = State(initialValue: target.knownBotName ?? target.botInvite.address)
    }

    var body: some View {
        Group {
            switch phase {
            case .ready(let packMessage):
                StickerPackSheet(message: packMessage, actions: actions)
            case .fetching:
                fetchingBody
            case .confirmBot, .connecting, .timedOut, .failed:
                singleStickerBody
            }
        }
        .coreEvents(session.events) { event in
            handleEvent(event)
        }
        .onDisappear {
            requestTask?.cancel()
            checkTask?.cancel()
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(.regularMaterial)
    }

    private var fetchingBody: some View {
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                Text(target.packTitle).font(DiguesTypography.navTitle)
                Text("Loading Pack…").font(DiguesTypography.navSubtitle).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .padding(EdgeInsets(top: 20, leading: 16, bottom: 12, trailing: 16))
            .frame(maxWidth: .infinity)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 5), spacing: 0) {
                    ForEach(0..<Self.placeholderCount, id: \.self) { _ in
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.secondary.opacity(shimmerPhase ? 0.16 : 0.08))
                                    .padding(8)
                            }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 4)
            }
            .scrollIndicators(.hidden)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    shimmerPhase = true
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Button {
                } label: {
                    Text("Loading Pack…")
                }
                .buttonStyle(.primary)
                .disabled(true)

                Button {
                    addSingle()
                    dismiss()
                } label: {
                    Text("Add This Sticker").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
            .padding(EdgeInsets(top: 8, leading: 30, bottom: 8, trailing: 30))
        }
    }

    private var singleStickerBody: some View {
        VStack(spacing: 0) {
            Text(target.packTitle).font(DiguesTypography.navTitle).lineLimit(1)
                .padding(EdgeInsets(top: 20, leading: 16, bottom: 12, trailing: 16))
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottom) { Divider() }
                .accessibilityAddTraits(.isHeader)

            ScrollView {
                VStack(spacing: 12) {
                    LottieStickerView(path: target.file, motion: .chat)
                        .frame(width: 180, height: 180)
                        .accessibilityLabel(Text("Sticker"))

                    switch phase {
                    case .confirmBot, .connecting:
                        Text("To load the full pack, Digues will connect to \(target.botInvite.address).")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    case .timedOut:
                        Text("This is taking a while. The pack will arrive in your chat with \(botName).")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    case .failed(let message):
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    case .fetching, .ready:
                        EmptyView()
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            }
            .scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                switch phase {
                case .confirmBot:
                    Button {
                        connectAndRequest()
                    } label: {
                        Text("Get Full Pack")
                    }
                    .buttonStyle(.primary)
                case .connecting:
                    Button {
                    } label: {
                        Text("Connecting…")
                    }
                    .buttonStyle(.primary)
                    .disabled(true)
                case .timedOut(let botChatId):
                    Button {
                        let accountId = actions.accountId
                        dismiss()
                        Task { await model.openChat(accountId: accountId, chatId: botChatId) }
                    } label: {
                        Text("Open Bot Chat")
                    }
                    .buttonStyle(.primary)
                case .failed:
                    Button {
                        connectAndRequest()
                    } label: {
                        Text("Try Again")
                    }
                    .buttonStyle(.primary)
                case .fetching, .ready:
                    EmptyView()
                }

                Button {
                    addSingle()
                    dismiss()
                } label: {
                    Text("Add This Sticker").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
            .padding(EdgeInsets(top: 8, leading: 30, bottom: 8, trailing: 30))
        }
    }

    private func connectAndRequest() {
        deleteSentCommandIfNeeded()
        phase = .connecting
        requestTask?.cancel()
        requestTask = Task {
            let accountId = actions.accountId
            do {
                let scan = try await session.client.request("check_qr", [accountId, target.botInvite.qr], as: QRScan.self)
                guard !Task.isCancelled else { return }
                guard scan.kind == "askVerifyContact" else {
                    phase = .failed(String(localized: "Couldn’t connect to the sticker bot."))
                    return
                }
                if let contactId = scan.contactId {
                    let contact = try await session.client.request(
                        "get_contact", [accountId, contactId], as: PeerContact.self)
                    guard !Task.isCancelled else { return }
                    let addressMatches =
                        contact.address.isEmpty
                        || contact.address.caseInsensitiveCompare(target.botInvite.address) == .orderedSame
                    guard !contact.isBlocked, addressMatches else {
                        phase = .failed(String(localized: "Couldn’t connect to the sticker bot."))
                        return
                    }
                }
                guard !Task.isCancelled else { return }
                let chatId = try await session.client.request("secure_join", [accountId, target.botInvite.qr], as: Int.self)
                guard !Task.isCancelled else { return }
                if let chat = try? await session.client.getBasicChatInfo(accountId: accountId, chatId: chatId),
                    !chat.name.isEmpty
                {
                    guard !Task.isCancelled else { return }
                    botName = chat.name
                }
                guard !Task.isCancelled else { return }
                await waitUntilCanSend(accountId: accountId, chatId: chatId)
                guard !Task.isCancelled else { return }
                phase = .fetching(botChatId: chatId)
                await sendCommandAndWait(chatId: chatId)
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(String(localized: "Couldn’t connect to the sticker bot. Please try again."))
            }
        }
    }

    /// Waits for the SecureJoin key exchange to finish before sending `/pack`, avoiding transient "key is missing" errors.
    private func waitUntilCanSend(accountId: Int, chatId: Int) async {
        let deadline = ContinuousClock.now + .seconds(20)
        while !Task.isCancelled, ContinuousClock.now < deadline {
            if let full = try? await session.client.getFullChatById(accountId: accountId, chatId: chatId),
                full.canSend == true
            {
                if !full.name.isEmpty { botName = full.name }
                return
            }
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
        }
    }

    private func sendCommandAndWait(chatId: Int) async {
        guard !Task.isCancelled else { return }
        let accountId = actions.accountId
        var lastError: (any Error)?
        for attempt in 0..<2 {
            do {
                let sentId = try await session.client.sendMsg(
                    accountId: accountId, chatId: chatId, data: MessageData(text: target.ref.command))
                commandCleanup.recordSent(accountId: accountId, messageId: sentId)
                if Task.isCancelled { return }
                lastError = nil
                break
            } catch {
                guard !Task.isCancelled else { return }
                lastError = error
                if attempt == 0 {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                }
            }
        }
        if lastError != nil {
            phase = .failed(String(localized: "Couldn’t load the sticker pack. Please try again."))
            return
        }
        do {
            try await Task.sleep(for: Self.fetchTimeout)
        } catch {
            return
        }
        if case .fetching(let waitingChatId) = phase, waitingChatId == chatId {
            phase = .timedOut(botChatId: chatId)
        }
    }

    private func deleteSentCommandIfNeeded() {
        guard let sent = commandCleanup.takeMessageToDelete() else { return }
        let client = session.client
        Task {
            // Best-effort cleanup of Digues's own `/pack` message; leave it if the core rejects deletion.
            try? await client.deleteMessagesForAll(accountId: sent.accountId, messageIds: [sent.messageId])
        }
    }

    private var waitingBotChatId: Int? {
        switch phase {
        case .fetching(let id), .timedOut(let id): id
        default: nil
        }
    }

    private func handleEvent(_ event: CoreEvent) {
        guard let botChatId = waitingBotChatId else { return }
        guard event.contextId == actions.accountId || event.kind == .overflow else { return }
        switch event.kind {
        case .incomingMsg, .msgsChanged, .overflow:
            guard event.kind == .overflow || event.chatId == botChatId || event.chatId == 0 else { return }
            checkForArrivedPack(in: botChatId)
        default:
            break
        }
    }

    private func checkForArrivedPack(in botChatId: Int) {
        checkTask?.cancel()
        checkTask = Task {
            let accountId = actions.accountId
            guard
                let found = await StickerPackInstall.findPackMessage(
                    accountId: accountId, chatId: botChatId, ref: target.ref, packTitle: target.packTitle,
                    client: session.client)
            else { return }
            await StickerPackInstall.shared.load(
                accountId: accountId, chatId: found.chatId, messageId: found.id, file: found.file, library: .shared)
            guard !Task.isCancelled, waitingBotChatId == botChatId,
                StickerPackInstall.shared.state(accountId: accountId, messageId: found.id)?.pack != nil
            else { return }
            requestTask?.cancel()
            deleteSentCommandIfNeeded()
            phase = .ready(found)
        }
    }
}

private struct NamedSticker: Identifiable {
    let message: ChatMessage
    let file: String
    let pack: String
    var id: Int { message.id }
}

/// A received sticker from a pack this device lacks, with one button that keeps it in a pack of the same name.
private struct NamedStickerSheet: View {
    let sticker: NamedSticker
    let add: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Text(sticker.pack).font(DiguesTypography.navTitle).lineLimit(1)
                .padding(EdgeInsets(top: 20, leading: 16, bottom: 12, trailing: 16))
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottom) { Divider() }
                .accessibilityAddTraits(.isHeader)
            StickerThumbnail(path: sticker.file).frame(width: 180, height: 180)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(Text("Sticker"))
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                add()
                dismiss()
            } label: {
                Text("Add to Stickers")
            }
            .buttonStyle(.primary)
            .padding(EdgeInsets(top: 8, leading: 30, bottom: 8, trailing: 30))
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}
