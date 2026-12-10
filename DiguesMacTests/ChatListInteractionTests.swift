import AppKit
import Chatmail
import Testing

@testable import Digues

@MainActor
struct ChatListInteractionTests {
    private func withAccount(_ body: @MainActor (CoreSession, Int, UserDefaults) async throws -> Void) async throws {
        let name = "DiguesChatListTests-\(UUID().uuidString)"
        let directory = FileManager.default.temporaryDirectory.appending(path: name)
        let defaults = try #require(UserDefaults(suiteName: name))
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: directory)
        }
        let session = try CoreSession(directory: directory)
        let account = try await session.client.addAccount()
        _ = try await session.client.request("add_pseudo_transport", [account, "user@example.invalid"], as: CoreNull.self)
        try await body(session, account, defaults)
    }

    private func withList(_ body: @MainActor (ChatListViewController, SidebarTableView, NSWindow) throws -> Void) async throws {
        try await withAccount { session, account, defaults in
            _ = try await session.client.addDeviceMessage(accountId: account, label: "local", text: "One unread")
            let archived = try await session.client.request("create_group_chat", [account, "Earlier", true], as: Int.self)
            _ = try await session.client.request("set_chat_visibility", [account, archived, "Archived"], as: CoreNull.self)
            let list = ChatListViewController(session: session, accountId: account, defaults: defaults)
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 320, height: 600), styleMask: [], backing: .buffered, defer: true)
            window.contentViewController = list
            await withCheckedContinuation { continuation in list.whenLoaded { continuation.resume() } }
            list.view.layoutSubtreeIfNeeded()
            let scroll = try #require(list.view.subviews.compactMap { $0 as? NSScrollView }.first)
            let table = try #require(scroll.documentView as? SidebarTableView)
            try body(list, table, window)
        }
    }

    private func choose(_ title: String, from menu: NSMenu) throws {
        let item = try #require(menu.item(withTitle: title))
        let action = try #require(item.action)
        #expect(NSApp.sendAction(action, to: item.target, from: item))
    }

    @Test func droppingFilesOpensTheChatUnderThePointer() async throws {
        try await withAccount { session, account, defaults in
            let client = session.client
            let first = try await client.request("create_group_chat", [account, "First", true], as: Int.self)
            let second = try await client.request("create_group_chat", [account, "Second", true], as: Int.self)
            _ = try await client.miscSendTextMessage(accountId: account, chatId: first, text: "First")
            _ = try await client.miscSendTextMessage(accountId: account, chatId: second, text: "Second")
            let list = ChatListViewController(session: session, accountId: account, defaults: defaults)
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 320, height: 600), styleMask: [], backing: .buffered, defer: true)
            window.contentViewController = list
            await withCheckedContinuation { continuation in list.whenLoaded { continuation.resume() } }
            let scroll = try #require(list.view.subviews.compactMap { $0 as? NSScrollView }.first)
            let table = try #require(scroll.documentView as? SidebarTableView)
            list.selectChat(id: second, notify: false)
            let target = table.selectedRow
            list.selectChat(id: first, notify: false)
            let board = NSPasteboard(name: .init(UUID().uuidString))
            defer { board.releaseGlobally() }
            let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".txt")
            try #require(board.writeObjects([url as NSURL]))
            var received: [Int] = []
            list.onDropFiles = { item, files in
                received.append(item.id)
                guard case .file(let picked)? = files.first else { Issue.record("Missing dropped file"); return }
                #expect(picked == url && files.count == 1)
            }
            #expect(!list.acceptFiles(from: board, at: -1))
            #expect(list.acceptFiles(from: board, at: target))
            #expect(received == [second] && list.selectedChatId == second)
        }
    }

    @Test func clearingHistoryPreservesTheChatAndMessagesInOtherChats() async throws {
        try await withAccount { session, account, _ in
            let client = session.client
            let target = try await client.request("create_chat_by_contact_id", [account, 1], as: Int.self)
            let other = try await client.request("create_group_chat", [account, "Other", true], as: Int.self)
            _ = try await client.miscSendTextMessage(accountId: account, chatId: target, text: "First")
            _ = try await client.miscSendTextMessage(accountId: account, chatId: target, text: "Second")
            _ = try await client.miscSendTextMessage(accountId: account, chatId: other, text: "Keep")
            let before = try await client.getMessageIds(accountId: account, chatId: other)
            try #require(!before.isEmpty)
            let store = ChatListStore(client: client, accountId: account)
            try await store.clearHistory(target)
            #expect(try await client.getMessageIds(accountId: account, chatId: target).isEmpty)
            #expect(try await client.getBasicChatInfo(accountId: account, chatId: target).id == target)
            #expect(try await client.getMessageIds(accountId: account, chatId: other) == before)
        }
    }

    @Test func archiveCanBeCollapsedAndPulledBackInAShortList() async throws {
        try await withList { list, table, _ in
            @MainActor func archiveMenu() -> NSMenu {
                let menu = NSMenu()
                list.populateRowMenu(menu, at: 0)
                return menu
            }
            let count = table.numberOfRows
            let cell = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? ArchiveRowCellView)
            #expect(cell.accessibilityLabel()?.contains("Earlier") == true)
            #expect(table.rect(ofRow: 0).height == 70)
            try choose(String(localized: "Collapse"), from: archiveMenu())
            #expect(table.rect(ofRow: 0).height == 35)
            #expect(table.view(atColumn: 0, row: 0, makeIfNecessary: true) is ArchiveLinkCellView)
            try choose(String(localized: "Hide from Chat List"), from: archiveMenu())
            #expect(table.numberOfRows == count - 1)
            let clip = try #require(table.enclosingScrollView?.contentView)
            clip.setBoundsOrigin(NSPoint(x: 0, y: -70))
            #expect(table.numberOfRows == count)
            #expect(table.view(atColumn: 0, row: 0, makeIfNecessary: true) is ArchiveRowCellView)
            clip.setBoundsOrigin(NSPoint(x: 0, y: 70))
            #expect(table.numberOfRows == count - 1)
        }
    }

    @Test func swipeLocksToOneRowAndCancellationCannotCommit() async throws {
        try await withList { _, table, window in
            let reveal = try #require(table.reveal)
            let row = try #require(table.rowView(atRow: 1, makeIfNecessary: true) as? ChatListRowView)
            let center = row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
            let options = try #require(reveal.actions(1))
            #expect(
                options.trailing.map(\.title) == [
                    String(localized: "Archive"), String(localized: "Delete"), String(localized: "Pin"),
                ])
            var performed: [String] = []
            reveal.actions = { _ in
                RevealSet(
                    leading: options.leading,
                    trailing: options.trailing.map { option in
                        RevealAction(title: option.title, symbol: option.symbol, tone: option.tone) {
                            performed.append(option.title)
                        }
                    })
            }
            #expect(!reveal.scroll(phase: .began, dx: -4, dy: 8, at: center))
            #expect(!reveal.scroll(phase: .changed, dx: -200, dy: 0, at: center))
            #expect(row.revealOffset == 0)
            #expect(reveal.scroll(phase: .began, dx: -100, dy: 0, at: center))
            #expect(reveal.scroll(phase: .ended, dx: 0, dy: 0, at: center))
            #expect(row.revealOffset == -192)
            let tap = row.convert(NSPoint(x: row.bounds.maxX - 96, y: row.bounds.midY), to: nil)
            let click = try #require(
                NSEvent.mouseEvent(
                    with: .leftMouseDown, location: tap, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            #expect(reveal.mouseDown(click))
            #expect(performed == [String(localized: "Delete")])
            #expect(reveal.scroll(phase: .began, dx: -192, dy: 0, at: center))
            let plates = try #require(row.subviews.compactMap { $0 as? RevealPlatesView }.first)
            let cell = try #require(table.view(atColumn: 0, row: 1, makeIfNecessary: false))
            #expect(cell.frame.maxX == plates.frame.minX)
            #expect(reveal.scroll(phase: .changed, dx: -row.bounds.width, dy: 0, at: center))
            #expect(reveal.scroll(phase: .cancelled, dx: 0, dy: 0, at: center))
            #expect(performed.count == 1)
            #expect(reveal.scroll(phase: .began, dx: -row.bounds.width, dy: 0, at: center))
            #expect(reveal.scroll(phase: .ended, dx: 0, dy: 0, at: center))
            #expect(performed == [String(localized: "Delete"), String(localized: "Archive")])
        }
    }

    @Test func typingFromTheListStartsWithTheTypedCharacterAndEscapeRestoresFocus() async throws {
        try await withList { list, table, window in
            let header = try #require(list.view.subviews.compactMap { $0 as? SidebarHeader }.first)
            #expect(window.makeFirstResponder(table))
            let down = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                    isARepeat: false, keyCode: 125))
            table.keyDown(with: down)
            #expect(list.selectedChatId == nil)
            #expect((table.rowView(atRow: 0, makeIfNecessary: true) as? ChatListRowView)?.isKeyboardHighlighted == true)
            let letter = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "D", charactersIgnoringModifiers: "D",
                    isARepeat: false, keyCode: 2))
            table.keyDown(with: letter)
            let editor = try #require(header.search.currentEditor() as? NSTextView)
            #expect(header.search.stringValue == "D")
            let glyph = try #require(header.subviews.compactMap { $0 as? NSImageView }.first)
            let editingLine = header.convert(editor.visibleRect, from: editor)
            #expect(editingLine.minX >= glyph.frame.maxX)
            #expect(abs(editingLine.midY - glyph.frame.midY) <= 2)
            #expect(list.control(header.search, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
            #expect(header.search.stringValue.isEmpty)
            #expect(window.firstResponder === table)
            let escape = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                    isARepeat: false, keyCode: 53))
            table.keyDown(with: escape)
            #expect(header.search.currentEditor() != nil)
        }
    }

    @Test func removingAProfileForgetsItsChatStylesAndArchiveMode() throws {
        let name = "DiguesProfileScreensTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        let photos = FileManager.default.temporaryDirectory.appending(path: name)
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: photos)
        }
        let screens = ProfileScreens()
        screens.appearance = AppearanceStore(defaults: defaults, photoDirectory: photos)
        screens.appearance.settings.setChatAccent("blue", chat: "1:10")
        screens.appearance.settings.setChatAccent("blue", chat: "11:10")
        for account in [1, 11] { defaults.set(ArchiveMode.hidden.rawValue, forKey: ArchiveMode.key(account)) }

        screens.forget(accountId: 1, files: nil, in: defaults)

        #expect(screens.appearance.settings.chats.keys.sorted() == ["11:10"])
        #expect(defaults.object(forKey: ArchiveMode.key(1)) == nil)
        #expect(defaults.string(forKey: ArchiveMode.key(11)) == ArchiveMode.hidden.rawValue)
    }
}
