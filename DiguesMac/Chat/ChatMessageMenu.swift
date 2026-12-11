import AppKit
import Chatmail
import UniformTypeIdentifiers

@MainActor
private final class ChatMenuItem: NSMenuItem {
    private let perform: @MainActor () -> Void
    init(_ title: String, symbol: String, action: @escaping @MainActor () -> Void) {
        perform = action
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        if #available(macOS 27, *) { preferredImageVisibility = .visible }
    }

    required init(coder: NSCoder) { perform = {}; super.init(coder: coder) }
    @objc private func invoke() { perform() }
}

@MainActor
extension ChatViewController {
    func showMessageMenu(for message: ChatMessage, link: URL?, at point: CGPoint) {
        guard let host = view.window?.contentView else { return }
        messageMenu?.dismiss(animated: false)
        let canSend = store.chat?.canSend == true && !history.isSelectingMessages
        let stamp = message.date.formatted(date: .abbreviated, time: .shortened)
        var groups: [[MessageMenuAction]] = []
        var rows: [MessageMenuAction] = []
        func add(_ title: String, _ symbol: String, key: String = "", _ action: @escaping @MainActor () -> Void) {
            rows.append(MessageMenuAction(title: title, symbol: symbol, key: key, perform: action))
        }
        let row = view.window?.firstResponder as? ChatRowView
        let fragment = row?.isDescendant(of: view) == true && row?.row?.entry.message?.id == message.id ? row?.selectedText : nil
        if canSend {
            add(String(localized: "Reply"), "arrowshape.turn.up.left", key: "r") { [weak self] in
                self?.composer.reply(message, fragment: fragment)
            }
            if message.isOutgoing && message.viewType == "Text" {
                add(String(localized: "Edit"), "pencil", key: "e") { [weak self] in self?.composer.edit(message) }
            }
            groups.append(rows)
            rows = []
        }
        if let fragment {
            add(String(localized: "Copy Selected Text"), "doc.on.doc", key: "c") { SystemActions.copy(fragment) }
        } else if !message.text.isEmpty {
            add(String(localized: "Copy"), "doc.on.doc", key: "c") { SystemActions.copy(MessageMarkup.plainText(message.text)) }
        }
        if message.viewType == "Text" {
            let text = MessageSpeech.spokenText(message.text)
            if !text.isEmpty {
                add(String(localized: "Read Aloud"), "speaker.wave.2") { MessageSpeech.shared.read(text) }
            }
        }
        if !message.text.isEmpty, case let text = fragment ?? MessageMarkup.plainText(message.text),
            let source = ChatMessageTranslation.foreignLanguage(of: text)
        {
            add(String(localized: "Translate"), "translate") { [weak self] in
                guard let window = self?.view.window else { return }
                Task { await ChatMessageTranslation.translate(text, from: source, in: window) }
            }
        }
        if let link {
            let original: URL? =
                switch MessageTextAction(link) {
                case .confirm(let url): url
                case .copy, .mention: nil
                case nil: MessageLinks.isAllowedExternal(link) ? link : nil
                }
            if let original { add(String(localized: "Copy Link"), "link") { SystemActions.copy(original.absoluteString) } }
        }
        add(String(localized: "Forward…"), "arrowshape.turn.up.right") { [weak self] in self?.chooseRecipient(for: [message]) }
        let pinned = store.pinned.contains { $0.id == message.id }
        add(pinned ? String(localized: "Unpin") : String(localized: "Pin"), pinned ? "pin.slash" : "pin") { [store] in
            Task { await store.setPinned(message, !pinned) }
        }
        if let file = message.file, message.downloadState ?? "Done" == "Done" {
            if message.viewType == "Sticker" {
                add(String(localized: "Add to Stickers"), "plus.square.on.square") { [weak self] in
                    Task {
                        do { _ = try await StickerLibrary.shared.add(file: file, to: String(localized: "My Stickers")) } catch {
                            self?.showError(error)
                        }
                    }
                }
            }
            let url = URL(fileURLWithPath: file)
            add(String(localized: "Save As…"), "square.and.arrow.down") { [weak self] in self?.export(url, name: message.fileName)
            }
            add(String(localized: "Show in Finder"), "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        add(String(localized: "Info"), "info.circle") { [weak self] in self?.showInfo(for: message) }
        groups.append(rows)
        rows = []
        add(String(localized: "Select"), "checkmark.circle") { [weak self] in self?.history.select(message) }
        add(String(localized: "Delete"), "trash") { [weak self] in self?.confirmDelete([message]) }
        groups.append(rows)
        let owned = message.reactions?.reactions.filter(\.isFromSelf).map(\.emoji) ?? []
        let menu = ChatMessageMenuView(
            stamp: String(localized: "Sent at \(stamp)"), groups: groups,
            reactions: canSend ? MessageMenuReactions(owned: owned) : nil
        ) { [weak self] emoji in
            self?.react(to: message, with: emoji)
        }
        menu.accent = composer.accent
        messageMenu = menu
        menu.present(in: host, at: point)
    }

    private func showInfo(for message: ChatMessage) {
        guard let window = view.window else { return }
        Task { [weak self, client = session.client, account = store.accountId] in
            do {
                let details = try await client.request("get_message_info", [account, message.id], as: String.self)
                guard self?.view.window === window, window.attachedSheet == nil else { return }
                ChatMessageInfo.present(message, details: details, in: window)
            } catch {
                self?.showError(error)
            }
        }
    }

    func react(to message: ChatMessage, with emoji: String?) {
        if let emoji { ReactionUsage.noteUsed(emoji) }
        Task { await store.react(message, emoji) }
    }

    func confirmDelete(_ messages: [ChatMessage]) {
        guard !messages.isEmpty, let window = view.window else { return }
        let ids = messages.map(\.id)
        deleteOptionsTask?.cancel()
        deleteOptionsTask = Task { [weak self, store, client = session.client] in
            var everyone = false
            if messages.allSatisfy(\.isOutgoing),
                let records = try? await client.request(
                    "get_messages", [store.accountId, ids], as: [Int: ChatDeletePermission].self)
            {
                everyone = ChatDeletePermission.allowsEveryone(ids, chatId: store.chatId, records: records)
            }
            guard !Task.isCancelled, let self, view.window === window, !view.isHiddenOrHasHiddenAncestor,
                window.attachedSheet == nil
            else { return }
            let alert = NSAlert()
            alert.messageText =
                ids.count == 1 ? String(localized: "Delete message?") : String(localized: "Delete selected messages?")
            alert.addButton(withTitle: String(localized: "Delete for me")).hasDestructiveAction = true
            if everyone { alert.addButton(withTitle: String(localized: "Delete for everyone")).hasDestructiveAction = true }
            let cancel = alert.addButton(withTitle: String(localized: "Cancel"))
            alert.window.defaultButtonCell = cancel.cell as? NSButtonCell
            alert.beginSheetModal(for: window) { [weak self] response in
                let forAll = everyone && response == .alertSecondButtonReturn
                guard response == .alertFirstButtonReturn || forAll else { return }
                Task {
                    let done = await store.delete(ids, forAll: forAll)
                    self?.finishMessageAction(done, ids: ids)
                }
            }
        }
    }

    private func finishMessageAction(_ success: Bool, ids: [Int]) {
        if success {
            history.deselectMessages(ids)
        } else if let error = store.error, let window = view.window {
            let alert = NSAlert()
            alert.messageText = error
            alert.beginSheetModal(for: window)
        }
    }

    func chatOptionsMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, to menu: NSMenu = menu, _ action: @escaping @MainActor () -> Void) {
            menu.addItem(ChatMenuItem(title, symbol: symbol, action: action))
        }
        add(String(localized: "Search in chat"), "magnifyingglass") { [weak self] in self?.findInChat() }
        if let chat = store.chat {
            if chat.isMuted {
                add(String(localized: "Unmute"), "speaker.wave.2") { [weak self] in self?.performChatChange(.mute(0)) }
            } else {
                let mute = NSMenuItem(title: String(localized: "Mute"), action: nil, keyEquivalent: "")
                mute.image = NSImage(systemSymbolName: "speaker.slash", accessibilityDescription: nil)
                if #available(macOS 27, *) { mute.preferredImageVisibility = .visible }
                let durations = NSMenu(title: String(localized: "Mute"))
                for (title, seconds) in [
                    (String(localized: "Mute for 1 Hour"), 3600), (String(localized: "Mute for 8 Hours"), 8 * 3600),
                    (String(localized: "Mute for 3 Days"), 3 * 86400),
                ] as [(String, Int64)] {
                    add(title, "clock", to: durations) { [weak self] in self?.performChatChange(.mute(seconds)) }
                }
                durations.addItem(.separator())
                add(String(localized: "Mute Forever"), "infinity", to: durations) { [weak self] in
                    self?.performChatChange(.mute(nil))
                }
                mute.submenu = durations
                menu.addItem(mute)
            }
        }
        if !store.pinned.isEmpty {
            add(String(localized: "Pinned Messages"), "pin") { [weak self] in self?.pinnedBar.showList() }
        }
        if store.chat?.canSend == true || LocationSharing.shared.until(accountId: store.accountId, chatId: store.chatId) != nil {
            add(String(localized: "Location"), "location") { [weak self] in self?.shareLocation() }
        }
        if onShowInfo != nil { add(String(localized: "Chat Info"), "info.circle") { [weak self] in self?.onShowInfo?() } }
        guard let chat = store.chat else { return menu }
        menu.addItem(.separator())
        if chat.chatType == "Single", !chat.isSelfTalk, !chat.isDeviceChat, let peer = store.peer {
            if peer.isBlocked {
                add(String(localized: "Unblock User"), "hand.raised.slash") { [weak self] in
                    self?.performChatChange(.block(peer.id, false))
                }
            } else {
                add(String(localized: "Block Contact…"), "hand.raised") { [weak self] in
                    self?.confirmChatChange(
                        .block(peer.id, true), question: String(localized: "Block \(peer.displayName)?"),
                        action: String(localized: "Block User"))
                }
            }
        }
        add(String(localized: "Clear History…"), "eraser") { [weak self] in
            self?.confirmChatChange(
                .clear, question: String(localized: "Delete all messages in this chat?"),
                action: String(localized: "Clear Messages"))
        }
        if chat.chatType == "Group", chat.canSend == true {
            add(String(localized: "Leave Group…"), "rectangle.portrait.and.arrow.right") { [weak self] in
                self?.confirmChatChange(
                    .leave, question: String(localized: "Leave this group?"), action: String(localized: "Leave Group"))
            }
        }
        add(String(localized: "Delete Chat…"), "trash") { [weak self] in
            self?.confirmChatChange(
                .delete, question: String(localized: "Delete this chat and its messages from all your devices?"),
                action: String(localized: "Delete Chat"))
        }
        return menu
    }

    private enum ChatChange { case clear, leave, delete, mute(Int64?), block(Int, Bool) }

    private func confirmChatChange(_ change: ChatChange, question: String, action: String) {
        history.cancelSelection()
        confirmation.show(question, action: action) { [weak self] in self?.performChatChange(change) }
    }

    private func performChatChange(_ change: ChatChange) {
        let account = store.accountId, chat = store.chatId, client = session.client
        Task { [weak self] in
            do {
                switch change {
                case .clear:
                    let ids = try await client.getMessageIds(accountId: account, chatId: chat)
                    if !ids.isEmpty { try await client.deleteMessages(accountId: account, messageIds: ids) }
                case .mute(let seconds):
                    _ = try await client.request(
                        "set_chat_mute_duration", [account, chat, ChatListStore.MuteDuration(seconds: seconds)],
                        as: CoreNull.self)
                case .block(let contact, let blocked):
                    _ = try await client.request(
                        blocked ? "block_contact" : "unblock_contact", [account, contact], as: CoreNull.self)
                case .leave:
                    _ = try await client.request("leave_group", [account, chat], as: CoreNull.self)
                case .delete:
                    _ = try await client.request("delete_chat", [account, chat], as: CoreNull.self)
                    self?.onDeleted?(chat)
                    return
                }
                self?.store.reload()
            } catch {
                if self?.view.window != nil { self?.showError(error) }
            }
        }
    }

    func chooseRecipient(for messages: [ChatMessage]) {
        guard !messages.isEmpty else { return }
        let ids = messages.map(\.id)
        recipientTask?.cancel()
        recipientTask = Task { [weak self, store, client = session.client] in
            do {
                let chats = try await ChatRecipientPicker.choices(client: client, accountId: store.accountId)
                guard !Task.isCancelled, let window = self?.view.window else { return }
                let choices = ChatRecipientChoices(client: client, accountId: store.accountId, chats: chats)
                ChatRecipientPicker.present(choices, profiles: self?.profiles() ?? [], in: window) { [weak self] account, to in
                    Task {
                        let done = await store.forward(ids, to: to, in: account)
                        self?.finishMessageAction(done, ids: ids)
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.showError(error)
            }
        }
    }

    private func export(_ source: URL, name: String?) {
        guard let window = view.window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ((name ?? source.lastPathComponent) as NSString).lastPathComponent
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                do { try await Self.copy(source, to: url) } catch { self?.showError(error) }
            }
        }
    }

    @concurrent private static func copy(_ source: URL, to destination: URL) async throws {
        let scoped = destination.startAccessingSecurityScopedResource()
        defer { if scoped { destination.stopAccessingSecurityScopedResource() } }
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path) {
            let directory = try manager.url(
                for: .itemReplacementDirectory, in: .userDomainMask,
                appropriateFor: destination, create: true)
            defer { try? manager.removeItem(at: directory) }
            let copy = directory.appending(path: destination.lastPathComponent)
            try manager.copyItem(at: source, to: copy)
            _ = try manager.replaceItemAt(destination, withItemAt: copy)
        } else {
            try manager.copyItem(at: source, to: destination)
        }
    }

    private func showError(_ error: any Error) {
        guard let window = view.window else { return }
        NSAlert(error: error).beginSheetModal(for: window)
    }
}
