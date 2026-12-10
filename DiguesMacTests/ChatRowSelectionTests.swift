import AppKit
import Chatmail
import Testing

@testable import Digues

@MainActor @Suite
struct ChatRowSelectionTests {
    private let text = "Roba neta! La rentadora ha acabat"

    private func row(text custom: String? = nil, width: CGFloat = 500) throws
        -> (ChatRowView, NSWindow, ChatRowLayout.TextPart, CGPoint)
    {
        let message = try #require(ChatMessage.pending(id: 1, chatId: 10, text: custom ?? text, replyingTo: nil))
        let item = HistoryItem.message(
            message, position: .standalone, showsName: false, showsAvatar: false, groupColumn: false, key: 1)
        let layout = ChatRowLayout(entry: .item(item), width: width, style: ChatRowStyle(), options: ChatRowOptions())
        let body = try #require(layout.body)
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 500, height: layout.height), styleMask: [],
            backing: .buffered, defer: true)
        let view = ChatRowView(frame: CGRect(x: 0, y: 0, width: 500, height: layout.height))
        window.contentView?.addSubview(view)
        view.show(layout)
        return (view, window, body, layout.origin(in: 500))
    }

    private func event(
        _ type: NSEvent.EventType, at point: CGPoint, in view: NSView, clicks: Int = 1, flags: NSEvent.ModifierFlags = []
    ) -> NSEvent? {
        NSEvent.mouseEvent(
            with: type, location: view.convert(point, to: nil), modifierFlags: flags, timestamp: 0,
            windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)
    }

    @Test func wordDragsAndShiftClicksExtendInEitherDirectionAndTripleClickSelectsTheWrappedParagraph() throws {
        let paragraph = "A pear and a plum from the garden."
        let (view, window, body, origin) = try row(text: "First line.\n\(paragraph)\nLast line.", width: 105)
        func point(_ word: String, trailing: Bool = false) throws -> CGPoint {
            let range = (body.layout.text.string as NSString).range(of: word)
            let rect = try #require(body.layout.rects(for: range).last)
            return CGPoint(
                x: origin.x + body.origin.x + (trailing ? rect.maxX - 0.1 : rect.midX),
                y: origin.y + body.origin.y + rect.midY)
        }
        let pear = try point("pear", trailing: true), plum = try point("plum"), first = try point("First")
        view.mouseDown(with: try #require(event(.leftMouseDown, at: plum, in: view, clicks: 2)))
        view.mouseDragged(with: try #require(event(.leftMouseDragged, at: pear, in: view, clicks: 2)))
        view.mouseUp(with: try #require(event(.leftMouseUp, at: pear, in: view, clicks: 2)))
        #expect(view.selectedText == "pear and a plum")

        view.mouseDown(with: try #require(event(.leftMouseDown, at: pear, in: view, clicks: 2)))
        view.mouseDragged(with: try #require(event(.leftMouseDragged, at: plum, in: view, clicks: 2)))
        view.mouseUp(with: try #require(event(.leftMouseUp, at: plum, in: view, clicks: 2)))
        #expect(view.selectedText == "pear and a plum")
        let end = try point("garden.", trailing: true)
        view.mouseDown(with: try #require(event(.leftMouseDown, at: end, in: view, flags: .shift)))
        #expect(view.selectedText == "pear and a plum from the garden.")

        view.mouseDown(with: try #require(event(.leftMouseDown, at: plum, in: view, clicks: 3)))
        #expect(view.selectedText == paragraph)
        view.mouseDown(with: try #require(event(.leftMouseDown, at: first, in: view, clicks: 3)))
        #expect(view.selectedText == "First line.")
        #expect(window.firstResponder === view)
    }

    @Test func draggingAcrossTheMessageSelectsItsText() throws {
        let (view, window, body, origin) = try row()
        let line = CGPoint(x: origin.x + body.origin.x, y: origin.y + body.origin.y + body.layout.size.height / 2)
        view.mouseDown(with: try #require(event(.leftMouseDown, at: CGPoint(x: line.x + 1, y: line.y), in: view)))
        view.mouseDragged(with: try #require(event(.leftMouseDragged, at: CGPoint(x: line.x + 2000, y: line.y), in: view)))
        view.mouseUp(with: try #require(event(.leftMouseUp, at: CGPoint(x: line.x + 2000, y: line.y), in: view)))
        #expect(view.selectedText == text)
        #expect(window.firstResponder === view)

        view.mouseDown(with: try #require(event(.leftMouseDown, at: CGPoint(x: line.x + 2, y: line.y), in: view, clicks: 2)))
        #expect(view.selectedText == "Roba")

        #expect(window.makeFirstResponder(nil))
        #expect(view.selectedText == nil)
    }

    @Test func theMessageMenuUsesTheSelectedWordOnlyOnItsOwnRow() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = try CoreSession(directory: directory)
        let client = session.client, account = try await client.addAccount()
        _ = try await client.request("add_pseudo_transport", [account, "user@example.invalid"], as: CoreNull.self)
        let chat = try await client.request("create_chat_by_contact_id", [account, 1], as: Int.self)
        let first = try await client.miscSendTextMessage(accountId: account, chatId: chat, text: "See you Saturday")
        let url = "https://example.org/garden"
        let second = try await client.miscSendTextMessage(accountId: account, chatId: chat, text: url)
        let controller = ChatViewController(session: session, accountId: account, chatId: chat, item: nil, messageId: nil)
        let frame = CGRect(x: 0, y: 0, width: 500, height: 500)
        await controller.preload(in: frame.size)
        defer { controller.abandonPreload() }
        let window = NSWindow(contentRect: frame, styleMask: [], backing: .buffered, defer: true)
        window.contentViewController = controller
        controller.view.layoutSubtreeIfNeeded()
        let history = try #require(controller.view.subviews.compactMap { $0 as? ChatHistoryView }.first)
        let scroll = try #require(history.subviews.compactMap { $0 as? NSScrollView }.first)
        let table = try #require(scroll.documentView as? NSTableView)
        let rows = (0..<table.numberOfRows).compactMap { table.view(atColumn: 0, row: $0, makeIfNecessary: true) as? ChatRowView }
        let row = try #require(rows.first { $0.row?.entry.messageId == first })
        let other = try #require(rows.first { $0.row?.entry.messageId == second })
        let layout = try #require(row.row), body = try #require(layout.body)
        let range = (body.layout.text.string as NSString).range(of: "Saturday")
        let rect = try #require(body.layout.rects(for: range).first)
        let origin = layout.origin(in: row.bounds.width)
        let point = CGPoint(x: origin.x + body.origin.x + rect.midX, y: origin.y + body.origin.y + rect.midY)
        row.mouseDown(with: try #require(event(.leftMouseDown, at: point, in: row, clicks: 2)))
        row.mouseUp(with: try #require(event(.leftMouseUp, at: point, in: row, clicks: 2)))
        try #require(row.selectedText == "Saturday")
        let click = try #require(event(.rightMouseDown, at: point, in: row))
        row.rightMouseDown(with: click)
        let menu = try #require(controller.messageMenu)
        let message = try #require(layout.entry.message)
        let stamp = message.date.formatted(date: .abbreviated, time: .shortened)
        let controls = menu.subviews.flatMap(\.subviews)
        #expect(controls.compactMap { $0 as? NSTextField }.contains { $0.stringValue == String(localized: "Sent at \(stamp)") })
        #expect(row.selectedText == "Saturday")
        for (command, key) in [
            (String(localized: "Reply"), "r"), (String(localized: "Edit"), "e"), (String(localized: "Copy Selected Text"), "c"),
        ] {
            let item = try #require(controls.compactMap { $0 as? NSButton }.first { $0.title == command })
            #expect(item.keyEquivalent == key && item.keyEquivalentModifierMask == .command)
        }
        let reply = try #require(controls.compactMap { $0 as? NSButton }.first { $0.title == String(localized: "Reply") })
        reply.performClick(nil)
        #expect(controller.composer.buffer?.reply?.id == first)
        #expect(controller.composer.buffer?.replyFragment == "Saturday")
        controller.composer.buffer?.setReply(nil)

        let otherLayout = try #require(other.row), link = try #require(otherLayout.body)
        let linkBox = try #require(link.layout.rects(for: NSRange(location: 0, length: 1)).first)
        let linkOrigin = otherLayout.origin(in: other.bounds.width)
        let linkPoint = CGPoint(x: linkOrigin.x + link.origin.x + linkBox.midX, y: linkOrigin.y + link.origin.y + linkBox.midY)
        let otherClick = try #require(event(.rightMouseDown, at: linkPoint, in: other))
        other.rightMouseDown(with: otherClick)
        let otherMenu = try #require(controller.messageMenu)
        let buttons = otherMenu.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }
        #expect(buttons.first { $0.title == String(localized: "Copy") }?.keyEquivalent == "c")
        #expect(!buttons.contains { $0.title == String(localized: "Copy Selected Text") })
        #expect(buttons.contains { $0.title == String(localized: "Copy Link") })
        otherMenu.dismiss(animated: false)
    }
}
