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
    @State private var choosingPack: PackChoice?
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
                    } else if let file {
                        choosingPack = PackChoice(message: message, file: file)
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
            .sheet(item: $choosingPack) { StickerPackPickerSheet(choice: $0, actions: actions) }
            .alert("Stickers", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: {
                Text(error ?? "")
            }
    }

    private func add(_ message: ChatMessage, to pack: String) {
        guard let file = message.file else { return }
        Task {
            do {
                if try await library.add(file: file, to: pack) {
                    actions.showStickerToast(
                        .sticker(file: file, pack: pack, accountId: actions.accountId, messageId: message.id))
                } else {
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

private struct PackChoice: Identifiable {
    let message: ChatMessage
    let file: String
    var id: Int { message.id }
}

/// Keeps a received sticker in one of the local packs, or in a new one named in the same sheet.
private struct StickerPackPickerSheet: View {
    let choice: PackChoice
    let actions: ChatActions
    @State private var naming: Bool
    @State private var name = ""
    @State private var error: String?
    @State private var isAdding = false
    @State private var isClosed = false
    @State private var detent: PresentationDetent
    /// The size the list had before New Pack, restored by Back.
    @State private var listDetent = PresentationDetent.medium
    @FocusState private var nameFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    private let library = StickerLibrary.shared
    /// False when the sheet opened on naming because there were no packs: no list to go back to.
    private let canGoBack: Bool

    private static let rowIconSize: CGFloat = 36
    private static let cardRadius: CGFloat = 24

    init(choice: PackChoice, actions: ChatActions) {
        self.choice = choice
        self.actions = actions
        let startsNaming = StickerLibrary.shared.packs.isEmpty
        canGoBack = !startsNaming
        _naming = State(initialValue: startsNaming)
        _detent = State(initialValue: startsNaming ? .large : .medium)
    }

    // A dark sheet sits on a black chat, so it steps up one level, as grouped lists do in system sheets.
    private var sheetBackground: Color { colorScheme == .dark ? theme.list.blockCardBackground : theme.list.blocksBackground }
    private var cardBackground: Color { colorScheme == .dark ? theme.list.modalCardBackground : theme.list.blockCardBackground }

    /// The name the new pack would get; nil while it is empty.
    private var newPack: String? { Sticker.sanitizedPack(name) }
    /// A local pack with the typed name, which the sticker joins instead of a new pack.
    private var existingPack: String? { newPack.flatMap { name in library.packs.first { $0.name == name }?.name } }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 20) {
                    StickerThumbnail(path: choice.file, motion: .chat)
                        .frame(width: 120, height: 120)
                        .accessibilityLabel(Text("Sticker"))
                        .accessibilityAddTraits(.isImage)
                    // Above the list, so it shows even when the tapped pack sits below the fold.
                    if let error {
                        Text(error)
                            .font(DiguesTypography.listSectionFooter)
                            .foregroundStyle(theme.list.destructive)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    }
                    if naming { nameField } else { packList }
                }
                .padding(EdgeInsets(top: 20, leading: 16, bottom: 16, trailing: 16))
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.never)
        }
        .stickerSheetFooter {
            if naming {
                Button(action: create) {
                    if let existingPack { Text("Add to \(existingPack)") } else { Text("Create Pack") }
                }
                .buttonStyle(StickerActionButtonStyle(isBusy: isAdding))
                .disabled(newPack == nil || isAdding)
            }
        }
        // Naming keeps the large size: at medium the keyboard leaves no room for the field and its button.
        .presentationDetents(naming ? [.large] : [.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        // Opaque, so the chat and its stickers don't show through the pack rows.
        .presentationBackground(sheetBackground)
        .onDisappear { isClosed = true }
    }

    private var header: some View {
        Text(naming ? LocalizedStringKey("New Pack") : "Add to Stickers")
            .font(DiguesTypography.navTitle)
            .lineLimit(1)
            .padding(EdgeInsets(top: 20, leading: 56, bottom: 12, trailing: 56))
            .frame(maxWidth: .infinity)
            .accessibilityAddTraits(.isHeader)
            .overlay(alignment: .leading) {
                if naming, canGoBack {
                    Button {
                        nameFocused = false
                        error = nil
                        naming = false
                        detent = listDetent
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.pressDim)
                    .foregroundStyle(theme.accent)
                    .padding(.leading, 6)
                    .padding(.top, 8)
                    .accessibilityLabel(Text("Back"))
                    .disabled(isAdding)
                }
            }
            .overlay(alignment: .bottom) { Divider() }
    }

    private var packList: some View {
        LazyVStack(spacing: 0) {
            Button {
                error = nil
                name = ""
                listDetent = detent
                naming = true
                detent = .large
            } label: {
                row {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .frame(width: Self.rowIconSize, height: Self.rowIconSize)
                        .background(theme.accent.opacity(0.15), in: Circle())
                        .accessibilityHidden(true)
                } text: {
                    Text("New Pack").font(DiguesTypography.listRowTitle).foregroundStyle(theme.accent)
                }
            }
            ForEach(library.packs) { pack in
                Divider().padding(.leading, 16 + Self.rowIconSize + 12)
                Button {
                    add(to: pack.name)
                } label: {
                    row {
                        StickerThumbnail(path: pack.stickers.first.map(library.path))
                            .frame(width: Self.rowIconSize, height: Self.rowIconSize)
                            .accessibilityHidden(true)
                    } text: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: pack.name)
                                .font(DiguesTypography.listRowTitle)
                                .foregroundStyle(theme.list.primaryText)
                            Text("^[\(pack.stickers.count) sticker](inflect: true)")
                                .font(DiguesTypography.contactSubtitle)
                                .foregroundStyle(theme.list.secondaryText)
                        }
                        .lineLimit(1)
                    }
                }
            }
        }
        .buttonStyle(.pressDim)
        .disabled(isAdding)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: Self.cardRadius))
    }

    private func row(@ViewBuilder icon: () -> some View, @ViewBuilder text: () -> some View) -> some View {
        HStack(spacing: 12) {
            icon()
            text().frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Pack name", text: $name)
                .font(DiguesTypography.listRowTitle)
                .foregroundStyle(theme.list.primaryText)
                .focused($nameFocused)
                // Set here, not with the step change: focus asked for before the field exists is dropped.
                .onAppear { nameFocused = true }
                .onChange(of: name) { error = nil }
                .submitLabel(.done)
                .onSubmit(create)
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .background(cardBackground, in: RoundedRectangle(cornerRadius: Self.cardRadius))
            Text("You already have a pack with this name.")
                .font(DiguesTypography.listSectionFooter)
                .foregroundStyle(theme.list.secondaryText)
                .padding(.horizontal, 16)
                // Kept in the layout so the field doesn't jump when the name starts or stops matching.
                .opacity(existingPack == nil ? 0 : 1)
                .accessibilityHidden(existingPack == nil)
        }
    }

    private func fail(_ message: String) {
        DiguesHaptics.error()
        error = message
        AccessibilityNotification.Announcement(message).post()
    }

    private func create() {
        guard let newPack else { return }
        add(to: newPack)
    }

    private func add(to pack: String) {
        guard !isAdding else { return }
        isAdding = true
        error = nil
        Task {
            defer { isAdding = false }
            do {
                let added = try await library.add(file: choice.file, to: pack)
                // Swiped away meanwhile: a success still gets its toast, a failure has nowhere to show.
                guard added || !isClosed else { return }
                if added {
                    actions.showStickerToast(
                        .sticker(file: choice.file, pack: pack, accountId: actions.accountId, messageId: choice.message.id))
                    dismiss()
                } else {
                    fail(String(localized: "This sticker is already in \(pack)."))
                }
            } catch {
                guard !isClosed else { return }
                // The sheet stays open so the user can try again or pick another pack.
                fail(error.localizedDescription)
            }
        }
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
                .padding(12)
            }
            .scrollIndicators(.hidden)
        }
        .onDisappear { peek.close() }
        .stickerSheetFooter {
            Button(role: .destructive) {
                Task {
                    await library.remove(pack)
                    StickerPackInstall.shared.removed(packNamed: pack.name)
                    dismiss()
                }
            } label: {
                Text("Remove \(pack.stickers.count) Stickers").foregroundStyle(.red)
            }
            .buttonStyle(StickerActionButtonStyle(kind: .secondary))
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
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
    @Environment(\.dismiss) private var dismiss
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
    }

    private var fetchingBody: some View {
        VStack(spacing: 0) {
            Text(target.packTitle).font(DiguesTypography.navTitle).lineLimit(1)
                .padding(EdgeInsets(top: 20, leading: 16, bottom: 12, trailing: 16))
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottom) { Divider() }
                .accessibilityAddTraits(.isHeader)

            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 5), spacing: 0) {
                    ForEach(0..<Self.placeholderCount, id: \.self) { _ in
                        Color.clear.aspectRatio(1, contentMode: .fit).overlay { StickerSkeletonView().padding(4) }
                    }
                }
                .padding(12)
            }
            .scrollIndicators(.hidden)
            .accessibilityHidden(true)
        }
        .stickerSheetFooter {
            VStack(spacing: 8) {
                Button {
                } label: {
                    Text("Loading Pack…")
                }
                .buttonStyle(StickerActionButtonStyle(isBusy: true))
                .disabled(true)

                Button {
                    addSingle()
                    dismiss()
                } label: {
                    Text("Add This Sticker")
                }
                .buttonStyle(StickerActionButtonStyle(kind: .secondary))
            }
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
                            .font(DiguesFont(size: 15))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    case .timedOut:
                        Text("This is taking a while. The pack will arrive in your chat with \(botName).")
                            .font(DiguesFont(size: 15))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    case .failed(let message):
                        Text(message)
                            .font(DiguesFont(size: 15))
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
        .stickerSheetFooter {
            VStack(spacing: 8) {
                switch phase {
                case .confirmBot:
                    Button {
                        connectAndRequest()
                    } label: {
                        Text("Get Full Pack")
                    }
                    .buttonStyle(StickerActionButtonStyle())
                case .connecting:
                    Button {
                    } label: {
                        Text("Connecting…")
                    }
                    .buttonStyle(StickerActionButtonStyle(isBusy: true))
                    .disabled(true)
                case .timedOut(let botChatId):
                    Button {
                        let accountId = actions.accountId
                        dismiss()
                        Task { await model.openChat(accountId: accountId, chatId: botChatId) }
                    } label: {
                        Text("Open Bot Chat")
                    }
                    .buttonStyle(StickerActionButtonStyle())
                case .failed:
                    Button {
                        connectAndRequest()
                    } label: {
                        Text("Try Again")
                    }
                    .buttonStyle(StickerActionButtonStyle())
                case .fetching, .ready:
                    EmptyView()
                }

                Button {
                    addSingle()
                    dismiss()
                } label: {
                    Text("Add This Sticker")
                }
                .buttonStyle(StickerActionButtonStyle(kind: .secondary))
            }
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
        .stickerSheetFooter {
            Button {
                add()
                dismiss()
            } label: {
                Text("Add to Stickers")
            }
            .buttonStyle(StickerActionButtonStyle())
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}
