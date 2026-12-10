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
    }

    required init(coder: NSCoder) { perform = {}; super.init(coder: coder) }
    @objc private func invoke() { perform() }
}

@MainActor
extension ChatViewController {
    func showMessageMenu(for message: ChatMessage, link: URL?, at point: CGPoint) {
        guard let host = view.window?.contentView else { return }
        messageMenu?.dismiss(animated: false)
        let canSend = store.chat?.canSend == true
        let stamp = message.date.formatted(date: .abbreviated, time: .shortened)
        var groups: [[MessageMenuAction]] = []
        var rows: [MessageMenuAction] = []
        func add(_ title: String, _ symbol: String, key: String = "", _ action: @escaping @MainActor () -> Void) {
            rows.append(MessageMenuAction(title: title, symbol: symbol, key: key, perform: action))
        }
        if canSend {
            add(String(localized: "Reply"), "arrowshape.turn.up.left", key: "r") { [weak self] in self?.composer.reply(message) }
            if message.isOutgoing && message.viewType == "Text" {
                add(String(localized: "Edit"), "pencil", key: "e") { [weak self] in self?.composer.edit(message) }
            }
            groups.append(rows)
            rows = []
        }
        if let row = view.window?.firstResponder as? ChatRowView, row.isDescendant(of: view),
            row.row?.entry.message?.id == message.id, let selected = row.selectedText
        {
            add(String(localized: "Copy Selected Text"), "doc.on.doc", key: "c") { SystemActions.copy(selected) }
        } else if !message.text.isEmpty {
            add(String(localized: "Copy"), "doc.on.doc", key: "c") { SystemActions.copy(MessageMarkup.plainText(message.text)) }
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
        add(String(localized: "Forward…"), "arrowshape.turn.up.right") { [weak self] in self?.chooseRecipient(for: message) }
        let pinned = store.pinned.contains { $0.id == message.id }
        add(pinned ? String(localized: "Unpin") : String(localized: "Pin"), pinned ? "pin.slash" : "pin") { [store] in
            Task { await store.setPinned(message, !pinned) }
        }
        if let file = message.file, message.downloadState ?? "Done" == "Done" {
            let url = URL(fileURLWithPath: file)
            add(String(localized: "Save As…"), "square.and.arrow.down") { [weak self] in self?.export(url, name: message.fileName)
            }
            add(String(localized: "Show in Finder"), "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        groups.append(rows)
        rows = []
        add(String(localized: "Delete for me"), "trash") { [weak self] in self?.confirmDelete(message, forAll: false) }
        if message.isOutgoing {
            add(String(localized: "Delete for everyone"), "trash") { [weak self] in self?.confirmDelete(message, forAll: true) }
        }
        groups.append(rows)
        let owned = message.reactions?.reactions.filter(\.isFromSelf).map(\.emoji) ?? []
        let menu = ChatMessageMenuView(
            stamp: String(localized: "Sent at \(stamp)"), groups: groups,
            reactions: canSend ? MessageMenuReactions(owned: owned) : nil
        ) { [weak self] emoji in
            self?.react(to: message, with: emoji)
        }
        messageMenu = menu
        menu.present(in: host, at: point)
    }

    func react(to message: ChatMessage, with emoji: String?) {
        if let emoji { ReactionUsage.noteUsed(emoji) }
        Task { await store.react(message, emoji) }
    }

    private func confirmDelete(_ message: ChatMessage, forAll: Bool) {
        let title = forAll ? String(localized: "Delete for everyone") : String(localized: "Delete for me")
        let text = MessageMarkup.preview(message.text).trimmingCharacters(in: .whitespacesAndNewlines)
        let content = text.isEmpty ? message.fileName ?? "" : text
        let singleLine = content.split(whereSeparator: \.isNewline).joined(separator: " ")
        let preview = singleLine.count > 60 ? String(singleLine.prefix(59)) + "…" : singleLine
        let question = preview.isEmpty ? String(localized: "Delete message?") : String(localized: "Delete “\(preview)”?")
        confirmation.show(question, action: title) { [store] in
            Task { await store.delete(message, forAll: forAll) }
        }
    }

    func chatOptionsMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ symbol: String, _ action: @escaping @MainActor () -> Void) {
            menu.addItem(ChatMenuItem(title, symbol: symbol, action: action))
        }
        if let chat = store.chat {
            add(
                chat.isMuted ? String(localized: "Unmute") : String(localized: "Mute"),
                chat.isMuted ? "bell" : "bell.slash"
            ) { [weak self] in self?.performChatChange(.mute(!chat.isMuted)) }
        }
        add(String(localized: "Search in chat"), "magnifyingglass") { [weak self] in self?.findInChat() }
        if store.chat?.canSend == true || LocationSharing.shared.until(accountId: store.accountId, chatId: store.chatId) != nil {
            add(String(localized: "Location"), "location") { [weak self] in self?.shareLocation() }
        }
        if onShowInfo != nil { add(String(localized: "Chat Info"), "info.circle") { [weak self] in self?.onShowInfo?() } }
        guard let chat = store.chat else { return menu }
        menu.addItem(.separator())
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

    private enum ChatChange { case clear, leave, delete, mute(Bool) }

    private func confirmChatChange(_ change: ChatChange, question: String, action: String) {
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
                case .mute(let muted):
                    _ = try await client.request(
                        "set_chat_mute_duration", [account, chat, ["kind": muted ? "Forever" : "NotMuted"]], as: CoreNull.self)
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

    private func chooseRecipient(for message: ChatMessage) {
        recipientTask?.cancel()
        recipientTask = Task { [weak self, store, client = session.client] in
            do {
                let chats = try await ChatRecipientPicker.choices(client: client, accountId: store.accountId)
                guard !Task.isCancelled, let window = self?.view.window else { return }
                ChatRecipientPicker.present(chats, in: window) { to in
                    Task { await store.forward(message, to: to) }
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
