import AppKit
import Chatmail

/// A sticker pack opened from a sticker or a pack message: its stickers to send, and adding, updating or removing it.
/// A sticker whose pack comes from a bot fetches it here, after one confirmation the first time.
@MainActor
final class StickerPackSheetController: NSViewController {
    enum Content {
        /// A pack on this device.
        case owned(StickerPack)
        /// A `.stickers.xdc` message already checked by `StickerPackInstall`.
        case packMessage(ChatMessage)
        /// A sticker whose `.tgs` names the bot that sends its pack.
        case bot(Bot)
        /// A sticker from a named pack this device lacks.
        case named(ChatMessage, pack: String)
    }

    struct Bot {
        let message: ChatMessage
        let ref: StickerPackRef
        let invite: StickerPackRef.BotInvite
        let packTitle: String
        let chat: (id: Int, name: String)?
    }

    private enum BotPhase {
        case confirm, connecting
        case fetching(chatId: Int)
        case timedOut(chatId: Int)
        case failed(String)
    }

    private static let fetchTimeout: Duration = .seconds(25)
    private static let size = NSSize(width: 440, height: 520)

    private let session: CoreSession
    private let accountId: Int
    private var content: Content
    /// Sends a sticker to the chat behind the sheet; nil when that chat can't send now.
    private let send: (URL, String) -> Task<Void, Never>?
    private let openChat: (Int) -> Void
    private let library = StickerLibrary.shared
    private let install = StickerPackInstall.shared

    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let separator = NSBox()
    private let grid = StickerGridView(columns: 5, inset: 10)
    private let single = LottieFramesPlayer()
    private let singlePicture = NSImageView()
    private let note = NSTextField(wrappingLabelWithString: "")
    private let closeButton = NSButton()
    private let secondaryButton = NSButton()
    private let primaryButton = NSButton()

    private var observation: ObservationLoop?
    /// The pack read when the sheet opened, so the grid stays whatever the state does.
    private var pack: StickerPackInstall.Pack?
    private var openedAsAdded = false
    private var installing: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var botPhase = BotPhase.confirm
    private var botName = ""
    private var requestTask: Task<Void, Never>?
    private var checkTask: Task<Void, Never>?
    private var eventToken: UUID?
    /// A bot joined from its invite: the command waits until its key arrives.
    private var joiningContact: Int?
    private var commandSent = false
    private var sendRetry: Task<Void, Never>?
    private var shownGridKey = ""
    private var addError: String?
    private var isClosed = false

    init(
        session: CoreSession, accountId: Int, content: Content, send: @escaping (URL, String) -> Task<Void, Never>?,
        openChat: @escaping (Int) -> Void
    ) {
        self.session = session
        self.accountId = accountId
        self.content = content
        self.send = send
        self.openChat = openChat
        super.init(nibName: nil, bundle: nil)
        if case .bot(let bot) = content {
            botName = bot.chat?.name ?? bot.invite.address
            botPhase = bot.chat.map { .fetching(chatId: $0.id) } ?? .confirm
        }
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = SheetBackgroundView(frame: NSRect(origin: .zero, size: Self.size))
        preferredContentSize = Self.size
        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setAccessibilityRole(.staticText)
        subtitleLabel.font = MacTypography.chatHeaderStatus
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.alignment = .center
        separator.boxType = .separator
        note.font = MacTypography.body
        note.textColor = .secondaryLabelColor
        note.alignment = .center
        single.showsSkeleton = true
        singlePicture.imageScaling = .scaleProportionallyUpOrDown
        single.setAccessibilityLabel(String(localized: "Sticker"))
        grid.onPick = { [weak self] item in self?.pick(item) }
        for (button, title) in [(closeButton, String(localized: "Close")), (secondaryButton, ""), (primaryButton, "")] {
            button.bezelStyle = .push
            button.title = title
            button.target = self
        }
        closeButton.keyEquivalent = "\u{1b}"
        closeButton.action = #selector(closeSheet)
        secondaryButton.action = #selector(secondaryAction)
        primaryButton.keyEquivalent = "\r"
        primaryButton.action = #selector(primaryAction)
        let children: [NSView] = [
            titleLabel, subtitleLabel, separator, grid, single, singlePicture, note, closeButton, secondaryButton, primaryButton,
        ]
        for child in children {
            root.addSubview(child)
        }
        view = root
        refresh()
    }

    /// Renders now and again whenever the pack state it read changes; a phase change re-arms what is observed.
    private func refresh() {
        guard !isClosed else { return }
        observation?.cancel()
        observation = ObservationLoop { [weak self] in self?.render() }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if case .bot = content, eventToken == nil {
            eventToken = session.macEvents.register { [weak self] event in self?.handle(event) }
            if case .fetching(let chatId) = botPhase { request(from: chatId) }
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        tearDown()
    }

    private func tearDown() {
        isClosed = true
        observation?.cancel()
        observation = nil
        requestTask?.cancel()
        checkTask?.cancel()
        sendRetry?.cancel()
        installing?.cancel()
        previewTask?.cancel()
        if let eventToken { session.macEvents.unregister(eventToken) }
        eventToken = nil
        single.clear()
        if case .packMessage(let message) = content {
            install.clearPreviews(accountId: accountId, messageId: message.id)
            LottieSticker.dropFrames(keysStartingWith: "\(accountId)/\(message.id)/")
        }
    }

    // MARK: Rendering

    private func render() {
        var subtitle = ""
        var gridSections: [StickerGridSection]?
        var gridKey = ""
        var singleFile: String?
        var message = ""
        var primary: (title: String, enabled: Bool, destructive: Bool)?
        var secondary: String?

        switch content {
        case .owned(let pack):
            titleLabel.stringValue = pack.name
            subtitle = String(localized: "\(pack.stickers.count) Stickers")
            gridKey = "owned-\(pack.name)-\(pack.stickers.count)"
            gridSections = [
                StickerGridSection(
                    id: pack.name, title: nil,
                    items: pack.stickers.map {
                        StickerGridItem(id: $0.fileName, content: .file(library.path($0)), emoji: $0.emoji)
                    })
            ]
            primary = (String(localized: "Remove \(pack.stickers.count) Stickers"), true, true)

        case .packMessage(let packMessage):
            let state = install.state(accountId: accountId, messageId: packMessage.id)
            if pack == nil, let read = state?.pack {
                pack = read
                if case .added = state { openedAsAdded = true }
                loadPreviews(packMessage, pack: read)
            }
            // The app name names the part of a split pack; the pack's own title is the one for all its parts.
            titleLabel.stringValue =
                WebxdcStore.shared.info(accountId: accountId, messageId: packMessage.id)?.title ?? pack?.name ?? ""
            subtitle = String(localized: "\(pack?.stickers.count ?? 0) Stickers")
            let previews = install.previews(accountId: accountId, messageId: packMessage.id)
            let byId = Dictionary((previews ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            gridKey = "message-\(packMessage.id)-\(previews == nil ? 0 : 1)"
            gridSections = [
                StickerGridSection(
                    id: "pack", title: nil,
                    items: (pack?.stickers ?? []).map { item in
                        guard let preview = byId[item.fileName] else {
                            return StickerGridItem(id: item.fileName, content: .placeholder, emoji: "")
                        }
                        switch preview.content {
                        case .lottie(let data):
                            return StickerGridItem(
                                id: item.fileName,
                                content: .packed(key: "\(accountId)/\(packMessage.id)/\(item.fileName)", data: data),
                                emoji: preview.emoji)
                        case .image(let image):
                            let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
                            return StickerGridItem(
                                id: item.fileName, content: picture.map { .image($0) } ?? .placeholder, emoji: preview.emoji)
                        }
                    })
            ]
            if install.isUnreadable(accountId: accountId, messageId: packMessage.id) {
                message = String(localized: "Couldn’t load these stickers. The pack may be damaged.")
            } else if case .addFailed = state {
                message = String(localized: "Couldn’t add these stickers. Make sure you have enough free storage.")
            }
            primary =
                openedAsAdded
                ? (String(localized: "Done"), true, false) : (Self.title(for: state), state?.canAdd == true, false)

        case .bot(let bot):
            titleLabel.stringValue = bot.packTitle
            secondary = String(localized: "Add This Sticker")
            switch botPhase {
            case .confirm:
                singleFile = bot.message.file
                message = String(localized: "To load the full pack, Digues will connect to \(bot.invite.address).")
                primary = (String(localized: "Get Full Pack"), true, false)
            case .connecting:
                singleFile = bot.message.file
                message = String(localized: "To load the full pack, Digues will connect to \(bot.invite.address).")
                primary = (String(localized: "Connecting…"), false, false)
            case .fetching:
                subtitle = String(localized: "Loading Pack…")
                gridKey = "fetching"
                gridSections = [
                    StickerGridSection(
                        id: "loading", title: nil,
                        items: (0..<15).map { StickerGridItem(id: "\($0)", content: .placeholder, emoji: "") })
                ]
                primary = (String(localized: "Loading Pack…"), false, false)
            case .timedOut:
                singleFile = bot.message.file
                message = String(localized: "This is taking a while. The pack will arrive in your chat with \(botName).")
                primary = (String(localized: "Open Bot Chat"), true, false)
            case .failed(let error):
                singleFile = bot.message.file
                message = error
                primary = (String(localized: "Try Again"), true, false)
            }

        case .named(let sticker, let packName):
            titleLabel.stringValue = packName
            singleFile = sticker.file
            primary = (String(localized: "Add to Stickers"), true, false)
        }

        if let addError { message = addError }
        subtitleLabel.stringValue = subtitle
        subtitleLabel.isHidden = subtitle.isEmpty
        note.stringValue = message
        note.isHidden = message.isEmpty
        grid.isHidden = gridSections == nil
        if let gridSections {
            if gridKey != shownGridKey {
                let replacesInPlace = shownGridKey.hasPrefix("message-") && gridKey.hasPrefix("message-")
                shownGridKey = gridKey
                replacesInPlace ? grid.update(gridSections) : grid.show(gridSections)
            }
        } else {
            shownGridKey = ""
        }
        showSingle(singleFile)
        primaryButton.isHidden = primary == nil
        if let primary {
            primaryButton.title = primary.title
            primaryButton.isEnabled = primary.enabled
            primaryButton.hasDestructiveAction = primary.destructive
            primaryButton.keyEquivalent = primary.destructive ? "" : "\r"
        }
        secondaryButton.isHidden = secondary == nil
        secondaryButton.title = secondary ?? ""
        view.needsLayout = true
    }

    private func showSingle(_ file: String?) {
        guard let file else {
            single.isHidden = true
            singlePicture.isHidden = true
            single.clear()
            return
        }
        if StickerPackInstall.isLottie(file) {
            singlePicture.isHidden = true
            single.isHidden = false
            if single.path != file {
                single.show(
                    path: file, playback: PowerSaving.shared.allows(.stickerAnimations) ? .loop : .once, tier: .chat)
            }
        } else {
            single.isHidden = true
            single.clear()
            singlePicture.isHidden = false
            if singlePicture.image == nil {
                singlePicture.image = ChatThumbnails.cached(file).map { NSImage(cgImage: $0, size: .zero) }
                Task { [weak self] in
                    let image = await ChatThumbnails.load(file, video: false)
                    guard let self, let image, self.singlePicture.image == nil else { return }
                    self.singlePicture.image = NSImage(cgImage: image, size: .zero)
                }
            }
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let bounds = view.bounds
        let width = bounds.width
        // Flipped math on an unflipped root: y grows upwards.
        let headerHeight: CGFloat = 64
        let top = bounds.height
        if subtitleLabel.isHidden {
            titleLabel.frame = CGRect(x: 20, y: top - headerHeight / 2 - 11, width: width - 40, height: 22)
        } else {
            titleLabel.frame = CGRect(x: 20, y: top - 34, width: width - 40, height: 22)
            subtitleLabel.frame = CGRect(x: 20, y: top - 52, width: width - 40, height: 16)
        }
        separator.frame = CGRect(x: 0, y: top - headerHeight, width: width, height: 1)

        let buttonY: CGFloat = 18
        let buttonHeight: CGFloat = 28
        closeButton.sizeToFit()
        closeButton.frame = CGRect(x: 20, y: buttonY, width: max(88, closeButton.frame.width), height: buttonHeight)
        var trailing = width - 20
        for button in [primaryButton, secondaryButton] where !button.isHidden {
            button.sizeToFit()
            let buttonWidth = max(88, button.frame.width)
            button.frame = CGRect(x: trailing - buttonWidth, y: buttonY, width: buttonWidth, height: buttonHeight)
            trailing -= buttonWidth + 12
        }

        var bodyBottom = buttonY + buttonHeight + 16
        if !note.isHidden {
            let noteWidth = width - 64
            let noteHeight = ceil(note.sizeThatFits(NSSize(width: noteWidth, height: 200)).height)
            if grid.isHidden {
                note.frame = CGRect(x: 32, y: bodyBottom + 8, width: noteWidth, height: noteHeight)
            } else {
                note.frame = CGRect(x: 32, y: bodyBottom, width: noteWidth, height: noteHeight)
            }
            bodyBottom = note.frame.maxY + 12
        }
        let body = CGRect(x: 0, y: bodyBottom, width: width, height: max(0, top - headerHeight - 1 - bodyBottom))
        grid.frame = body
        let side = min(180, body.height - 24)
        let sticker = CGRect(x: floor((width - side) / 2), y: floor(body.midY - side / 2), width: side, height: side)
        single.frame = sticker
        singlePicture.frame = sticker
    }

    // MARK: Actions

    private func loadPreviews(_ message: ChatMessage, pack: StickerPackInstall.Pack) {
        previewTask?.cancel()
        previewTask = Task { [install, accountId] in
            await install.loadPreviews(accountId: accountId, messageId: message.id, pack: pack, file: message.file)
        }
    }

    private func pick(_ item: StickerGridItem) {
        switch content {
        case .owned(let pack):
            guard let sticker = pack.stickers.first(where: { $0.fileName == item.id }),
                send(URL(fileURLWithPath: library.path(sticker)), sticker.fileName) != nil
            else { return NSSound.beep() }
            library.noteSent(sticker)
            closeSheet()
        case .packMessage(let message):
            guard let file = message.file, let entry = pack?.stickers.first(where: { $0.fileName == item.id }) else { return }
            closeSheet()
            let send = send
            Task {
                // shortcut: a failed extraction (full disk) sends nothing and says nothing; add an alert if it happens.
                guard let url = await StickerPackInstall.sticker(entry, file: file) else { return }
                let folder = url.deletingLastPathComponent()
                await send(url, entry.fileName)?.value
                // The core keeps its own copy once the message is created.
                try? FileManager.default.removeItem(at: folder)
            }
        case .bot, .named:
            break
        }
    }

    @objc private func primaryAction() {
        switch content {
        case .owned(let pack):
            Task { [library, install] in
                await library.remove(pack)
                install.removed(packNamed: pack.name)
            }
            closeSheet()
        case .packMessage(let message):
            if openedAsAdded { return closeSheet() }
            guard
                let task = install.install(
                    accountId: accountId, chatId: message.chatId, messageId: message.id, file: message.file, into: library)
            else { return }
            installing = Task { [weak self] in
                let outcome = await task.value
                guard !Task.isCancelled, let self else { return }
                switch outcome {
                case .added, .updated: self.closeSheet()
                case .failed: NSSound.beep()
                }
            }
        case .bot(let bot):
            switch botPhase {
            case .confirm: connect(bot)
            case .timedOut(let chatId):
                closeSheet()
                openChat(chatId)
            case .failed:
                if let chat = bot.chat {
                    botPhase = .fetching(chatId: chat.id)
                    addError = nil
                    refresh()
                    request(from: chat.id)
                } else {
                    connect(bot)
                }
            case .connecting, .fetching: break
            }
        case .named(let message, let packName):
            add(message, to: packName)
        }
    }

    @objc private func secondaryAction() {
        guard case .bot(let bot) = content else { return }
        add(bot.message, to: bot.packTitle)
    }

    private func add(_ message: ChatMessage, to packName: String) {
        guard let file = message.file else { return }
        Task { [weak self, library] in
            do {
                let added = try await library.add(file: file, to: packName)
                guard let self else { return }
                if added {
                    self.closeSheet()
                } else {
                    self.addError = String(localized: "This sticker is already in \(packName).")
                    self.refresh()
                }
            } catch {
                self?.addError = error.localizedDescription
                self?.refresh()
            }
        }
    }

    @objc private func closeSheet() {
        guard presentingViewController != nil else { return }
        presentingViewController?.dismiss(self)
    }

    // MARK: Bot

    private func connect(_ bot: Bot) {
        botPhase = .connecting
        addError = nil
        refresh()
        requestTask?.cancel()
        requestTask = Task { [weak self, session, accountId] in
            do {
                let chat = try await StickerOrigin.joinBot(bot.invite, accountId: accountId, client: session.client)
                guard !Task.isCancelled, let self else { return }
                if let name = chat.name { self.botName = name }
                self.joiningContact = chat.contactId
                self.botPhase = .fetching(chatId: chat.id)
                self.refresh()
                await self.sendCommandAndWait(chatId: chat.id, ref: bot.ref)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.botPhase = .failed(error.localizedDescription)
                self.refresh()
            }
        }
    }

    private func request(from chatId: Int) {
        guard case .bot(let bot) = content else { return }
        requestTask?.cancel()
        requestTask = Task { [weak self] in await self?.sendCommandAndWait(chatId: chatId, ref: bot.ref) }
    }

    private func sendCommandAndWait(chatId: Int, ref: StickerPackRef) async {
        commandSent = false
        await sendCommandIfReady(chatId: chatId, ref: ref)
        // The pack may have arrived before, from an earlier request.
        checkForArrivedPack(in: chatId)
        do { try await Task.sleep(for: Self.fetchTimeout) } catch { return }
        if case .fetching(let waiting) = botPhase, waiting == chatId {
            botPhase = .timedOut(chatId: chatId)
            refresh()
        }
    }

    /// Sends the pack command once; to a bot still being joined only after its key arrived, which an event retries.
    private func sendCommandIfReady(chatId: Int, ref: StickerPackRef) async {
        guard !commandSent else { return }
        if let contact = joiningContact,
            await !StickerOrigin.isReady(contactId: contact, accountId: accountId, client: session.client)
        {
            return
        }
        guard !commandSent, waitingChatId == chatId else { return }
        commandSent = true
        do {
            _ = try await session.client.sendMsg(accountId: accountId, chatId: chatId, data: MessageData(text: ref.command))
        } catch {
            commandSent = false
            guard !Task.isCancelled, waitingChatId == chatId else { return }
            botPhase = .failed(error.localizedDescription)
            refresh()
        }
    }

    private var waitingChatId: Int? {
        switch botPhase {
        case .fetching(let id), .timedOut(let id): id
        default: nil
        }
    }

    private func handle(_ event: CoreEvent) {
        guard let chatId = waitingChatId, event.contextId == accountId || event.kind == .overflow else { return }
        if !commandSent, sendRetry == nil, case .bot(let bot) = content {
            sendRetry = Task { [weak self] in
                await self?.sendCommandIfReady(chatId: chatId, ref: bot.ref)
                self?.sendRetry = nil
            }
        }
        switch event.kind {
        case .incomingMsg, .msgsChanged, .overflow:
            guard event.kind == .overflow || event.chatId == chatId || event.chatId == 0 else { return }
            checkForArrivedPack(in: chatId)
        default: break
        }
    }

    private func checkForArrivedPack(in chatId: Int) {
        guard case .bot(let bot) = content else { return }
        checkTask?.cancel()
        checkTask = Task { [weak self, session, accountId, library, install] in
            guard
                let found = await StickerPackInstall.findPackMessage(
                    accountId: accountId, chatId: chatId, ref: bot.ref, packTitle: bot.packTitle, client: session.client)
            else { return }
            await install.load(
                accountId: accountId, chatId: found.chatId, messageId: found.id, file: found.file, library: library)
            guard !Task.isCancelled, let self, self.waitingChatId == chatId,
                install.state(accountId: accountId, messageId: found.id)?.pack != nil
            else { return }
            self.requestTask?.cancel()
            if let eventToken = self.eventToken { self.session.macEvents.unregister(eventToken) }
            self.eventToken = nil
            self.content = .packMessage(found)
            self.addError = nil
            self.refresh()
        }
    }

    /// The pack button's title for a state, as the bubble shows it.
    static func title(for state: StickerPackInstall.State?) -> String {
        switch state {
        case .ready(let pack): String(localized: "Add \(pack.stickers.count) Stickers")
        case .adding: String(localized: "Adding…")
        case .added: String(localized: "Stickers Added")
        case .update(let pack): String(localized: "Update \(pack.stickers.count) Stickers")
        case .updating: String(localized: "Updating…")
        case .addFailed: String(localized: "Try Again")
        case .failed: String(localized: "Can't Add Stickers")
        case nil: String(localized: "Add Stickers")
        }
    }
}
