import AppKit
import Chatmail
import Testing

@testable import Digues

enum ChatHistoryFixture {
    static func message(_ id: Int, text: String = "Message", from: Int = 1, fields: [String: Any] = [:]) throws -> ChatMessage {
        var source: [String: Any] = [
            "id": id, "chatId": 10, "fromId": from, "text": text, "state": from == 1 ? 28 : 16,
            "timestamp": 1_798_000_000, "sortTimestamp": 1_798_000_000, "receivedTimestamp": 1_798_000_000,
            "sender": ["id": from, "displayName": "Guest", "address": "", "color": "#895DD5"] as [String: Any],
            "viewType": "Text", "isInfo": false, "systemMessageType": "Unknown", "dimensionsWidth": 0, "dimensionsHeight": 0,
        ]
        source.merge(fields) { _, replacement in replacement }
        return try JSONDecoder().decode(ChatMessage.self, from: JSONSerialization.data(withJSONObject: source))
    }
}

private struct HistoryCore: CoreClient {
    let base = FakeChatCore()
    let messages: [Int: ChatMessage]
    let unread: Int

    init(_ messages: [ChatMessage]) {
        self.messages = Dictionary(uniqueKeysWithValues: messages.map { ($0.id, $0) })
        unread = messages.filter { !$0.isOutgoing && $0.state == 10 }.count
        base.setIds(messages.map(\.id))
    }

    func request<R: Decodable & Sendable>(_ method: String, _ params: [any Encodable & Sendable], as: R.Type) async throws -> R {
        switch method {
        case "get_messages":
            // Core's answer as JSON: each message with its "kind", as ChatStore decodes it.
            let ids = try #require(params[1] as? [Int])
            var result: [String: Any] = [:]
            for id in ids {
                guard let message = messages[id] else { continue }
                var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(message)) as? [String: Any])
                fields["kind"] = "message"
                result[String(id)] = fields
            }
            return try JSONDecoder().decode(R.self, from: JSONSerialization.data(withJSONObject: result))
        case "get_full_chat_by_id":
            let baseChat = try await base.getFullChatById(accountId: 1, chatId: 10)
            let data = try JSONEncoder().encode(baseChat)
            var chat = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            chat["freshMessageCounter"] = unread
            return try JSONDecoder().decode(R.self, from: JSONSerialization.data(withJSONObject: chat))
        default: return try await base.request(method, params, as: R.self)
        }
    }
}

@MainActor @Suite
struct ChatHistoryViewTests {
    @MainActor private struct Pane {
        let window: NSWindow
        let history: ChatHistoryView
        let store: ChatStore
        let scroll: NSScrollView
        let table: NSTableView

        var top: CGFloat { scroll.documentVisibleRect.minY + scroll.contentInsets.top }
        var height: CGFloat { scroll.contentSize.height - scroll.contentInsets.top - scroll.contentInsets.bottom }

        func cell(_ index: Int) throws -> ChatRowView {
            try #require(table.view(atColumn: 0, row: index, makeIfNecessary: true) as? ChatRowView)
        }

        func present() throws {
            history.wantsLayer = true
            let right = NSScreen.screens.map(\.frame.maxX).max() ?? 0
            window.setFrameOrigin(CGPoint(x: right + window.frame.width, y: 0))
            if window.contentView !== history { window.contentView = history }
            let clock = try #require(history.layer)
            // Hold the presentation clock so the assertions inspect the first frame even on a busy host.
            let now = clock.convertTime(CACurrentMediaTime(), from: nil)
            clock.speed = 0
            clock.timeOffset = now
            window.orderBack(nil)
            window.displayIfNeeded()
        }

        func displayedCell(_ index: Int) throws -> ChatRowView {
            window.displayIfNeeded()
            CATransaction.flush()
            let row = try #require(table.rowView(atRow: index, makeIfNecessary: false))
            return try #require(row.view(atColumn: 0) as? ChatRowView)
        }
    }

    private func pane(_ core: any CoreClient, including id: Int? = nil, attached: Bool = true) async throws -> Pane {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let store = ChatStore(
            client: core, accountId: 1, chatId: 10, including: id, prepareMedia: { _ in },
            linkPreviewDefaults: defaults,
            draftDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        await store.loadNow()
        let frame = CGRect(x: 0, y: 0, width: 500, height: 360)
        let window = NSWindow(contentRect: frame, styleMask: [], backing: .buffered, defer: true)
        let history = ChatHistoryView(store: store)
        history.selfName = { "Marta" }
        history.frame = frame
        if attached { window.contentView = history }
        history.setInsets(top: 42, bottom: 60)
        history.bind()
        history.layoutSubtreeIfNeeded()
        let scroll = try #require(history.subviews.compactMap { $0 as? NSScrollView }.first)
        let table = try #require(scroll.documentView as? NSTableView)
        return Pane(window: window, history: history, store: store, scroll: scroll, table: table)
    }

    @Test func aPictureWithoutDimensionsTakesItsRealShapeOnceDecoded() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        let context = try #require(
            CGContext(
                data: nil, width: 100, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let picture = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, picture, nil)
        try #require(CGImageDestinationFinalize(destination))
        let message = try ChatHistoryFixture.message(1, text: "", from: 12, fields: ["viewType": "Image", "file": file.path])
        let pane = try await pane(HistoryCore([message]))
        let row = pane.table.numberOfRows - 1
        let fallback = pane.table.rect(ofRow: row).height
        let cell = try pane.cell(row)
        let decoded = AsyncStream<Void>.makeStream()
        let remeasure = cell.onPictureSize
        cell.onPictureSize = {
            remeasure?()
            decoded.continuation.finish()
        }
        for await _ in decoded.stream {}
        // 100×400 is taller than the 300×200 the row was reserved with.
        #expect(pane.table.rect(ofRow: row).height > fallback)
    }

    @Test func albumUsesItsFirstQuoteAndRoutesTheMiddleTileToTheViewerAndMenu() async throws {
        let original = try ChatHistoryFixture.message(1, text: "Which photos?")
        let quote: [String: Any] = ["kind": "WithMessage", "text": original.text, "authorDisplayName": "Me", "messageId": 1]
        let album = try (2...4).map { id in
            var fields: [String: Any] = [
                "viewType": "Image", "file": "/fixture/photo-\(id).jpg", "dimensionsWidth": 300, "dimensionsHeight": 200,
            ]
            if id == 2 { fields["quote"] = quote }
            return try ChatHistoryFixture.message(id, text: id == 4 ? "Our photos" : "", from: 12, fields: fields)
        }
        let pane = try await pane(HistoryCore([original] + album))
        let cell = try pane.cell(pane.table.numberOfRows - 1)
        let layout = try #require(cell.row)
        #expect(layout.mediaTiles.map(\.message.id) == [2, 3, 4])
        let panel = try #require(layout.quote)
        #expect(layout.parts.first { panel.rect.contains($0.origin) }?.layout.text.string == "Marta")
        #expect(layout.bodyText == "Our photos")
        let middle = try #require(layout.mediaTiles.first { $0.message.id == 3 })
        let origin = layout.origin(in: cell.bounds.width)
        let point = cell.convert(CGPoint(x: origin.x + middle.rect.midX, y: origin.y + middle.rect.midY), to: nil)
        func click(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: pane.window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        var opened: Int?, menuOwner: Int?
        cell.onAction = { message, action in if case .media = action { opened = message.id } }
        cell.contextMenu = { message, _, _ in menuOwner = message.id }
        cell.mouseDown(with: try click(.leftMouseDown))
        cell.mouseUp(with: try click(.leftMouseUp))
        #expect(opened == 3)
        cell.rightMouseDown(with: try click(.rightMouseDown))
        #expect(menuOwner == 3)
        #expect(pane.history.mediaFrame(for: 3) == cell.screenFrame(for: middle.rect))
    }

    @Test func arrowKeysEditOnlyAVisibleOwnTextAtTheLatestEndAndOtherwiseScrollOneLine() async throws {
        var messages = try (1...30).map { try ChatHistoryFixture.message($0) }
        messages += [
            try ChatHistoryFixture.message(31, from: 12),
            try ChatHistoryFixture.message(32, fields: ["viewType": "File"]),
            try ChatHistoryFixture.message(33, fields: ["isInfo": true]),
            try ChatHistoryFixture.message(34, fields: ["systemMessageType": "GroupNameChanged"]),
            try ChatHistoryFixture.message(-1),
        ]
        let pane = try await pane(HistoryCore(messages))
        let bottom = pane.top
        #expect(pane.history.lastVisibleEditableMessage?.id == 30)
        pane.history.scrollLine(older: true)
        #expect(abs(pane.top - (bottom - 30)) < 1)
        #expect(pane.history.lastVisibleEditableMessage == nil)
        pane.history.scrollLine(older: false)
        #expect(pane.top == bottom)
        #expect(pane.history.lastVisibleEditableMessage?.id == 30)
    }

    @Test func theLastEditableTextMustBeOnScreenAndThePageMustIncludeTheNewestMessage() async throws {
        let messages = try (1...150).map { try ChatHistoryFixture.message($0, from: $0 <= 120 ? 1 : 12) }
        let core = HistoryCore(messages)
        let newest = try await pane(core)
        #expect(newest.history.lastVisibleEditableMessage == nil)
        let older = try await pane(core, including: 20)
        try #require(older.store.hasNewer)
        #expect(older.history.lastVisibleEditableMessage == nil)
    }

    @Test(arguments: [60, 160])
    func theFirstUnreadBarOpensBelowTheHeaderEvenOutsideTheNewestPage(count: Int) async throws {
        let messages = try (1...count).map {
            try ChatHistoryFixture.message($0, from: 12, fields: ["state": $0 < 24 ? 16 : 10])
        }
        let pane = try await pane(HistoryCore(messages))
        await pane.history.prepareWallpaper()
        let index = pane.table.row(at: CGPoint(x: 20, y: pane.top + 1))
        try #require(index >= 0)
        #expect(try pane.cell(index).row?.entry == .unread)
        #expect(try pane.cell(index + 1).row?.entry.messageId == 24)
        #expect(abs(pane.table.rect(ofRow: index).minY - pane.top) < 1)
        let offset = pane.top
        pane.history.markEditing(48)
        #expect(pane.top == offset)
    }

    @Test func showingAndHidingAPinnedBarKeepsTheHistoryAtItsWindowPosition() async throws {
        let core = FakeChatCore()
        core.setIds(Array(1...60))
        let pane = try await pane(core)
        pane.history.jump(to: 30)
        let origin = pane.scroll.documentVisibleRect.minY
        let inset = pane.scroll.contentInsets
        pane.history.setInsets(top: inset.top + ChatPinnedBar.height + 8, bottom: inset.bottom)
        pane.history.layoutSubtreeIfNeeded()
        #expect(abs(pane.scroll.documentVisibleRect.minY - origin) < 1)
        pane.history.setInsets(top: inset.top, bottom: inset.bottom)
        pane.history.layoutSubtreeIfNeeded()
        #expect(abs(pane.scroll.documentVisibleRect.minY - origin) < 1)
    }

    @Test func jumpingToAnUnloadedMessageCentersAndHighlightsOnlyItsRow() async throws {
        let core = FakeChatCore()
        core.setIds(Array(1...180))
        let pane = try await pane(core)
        try pane.present()
        defer { pane.window.orderOut(nil) }
        try #require(!pane.store.messages.contains { $0.id == 32 })
        pane.history.jump(to: 32)
        await pane.store.loadNow()
        let center = pane.top + pane.height / 2
        let index = pane.table.row(at: CGPoint(x: 20, y: center))
        try #require(index > 0)
        let target = try pane.displayedCell(index)
        #expect(target.row?.entry.messageId == 32)
        #expect(abs(pane.table.rect(ofRow: index).midY - center) < 1)
        #expect(target.layer?.sublayers?.contains { $0.animation(forKey: "flash") != nil } == true)
        #expect(try pane.displayedCell(index - 1).layer?.sublayers?.contains { $0.animation(forKey: "flash") != nil } != true)
        #expect(target.layer?.animation(forKey: "arrival") == nil)
    }

    @Test(arguments: [false, true], [false, true])
    func anAppendAnimatesOnlyTheNewBubbleAndLeavesTheTableAtItsFinalGeometry(alreadyPresented: Bool, incoming: Bool) async throws
    {
        let core = FakeChatCore()
        core.setIds(Array(1...30))
        if incoming { core.setIncoming([31]) }
        let pane = try await pane(core)
        pane.history.composerField = { CGRect(x: 10, y: 5, width: 300, height: 36) }
        if alreadyPresented { try pane.present() }
        defer { pane.window.orderOut(nil) }
        let previous = pane.table.numberOfRows - 1
        let before = pane.table.rect(ofRow: previous)
        core.setIds(Array(1...31))
        await pane.store.loadNow()
        if !alreadyPresented {
            CATransaction.flush()
            try pane.present()
        }
        let last = try pane.displayedCell(previous + 1)
        #expect(last.row?.entry.messageId == 31)
        #expect(pane.table.rect(ofRow: previous).minY == before.minY)
        #expect(try pane.displayedCell(previous).layer?.animation(forKey: "arrival") == nil)
        // A received message can't be edited, so the last editable one stays the previous sent message.
        #expect(pane.history.lastVisibleEditableMessage?.id == (incoming ? 30 : 31))
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // A sent bubble flies from the composer field on the send curve; a received one rises on the list spring.
            let rise = try #require(last.layer?.animation(forKey: "displacement") as? CABasicAnimation)
            #expect((rise is CASpringAnimation) == incoming)
            #expect((last.layer?.animation(forKey: "arrival") != nil) == !incoming)
            if !incoming { #expect(rise.duration == DiguesHistoryMotion.sendDuration) }
        }
    }

    @Test func aDeletionGlidesTheRowsAboveIntoTheGap() async throws {
        let core = FakeChatCore()
        core.setIds(Array(1...30))
        let pane = try await pane(core)
        try pane.present()
        defer { pane.window.orderOut(nil) }
        core.setIds(Array(1...28) + [30])
        await pane.store.loadNow()
        let index = try #require(
            (0..<pane.table.numberOfRows).last { row in
                (pane.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ChatRowView)?.row?.entry.messageId == 28
            })
        let above = try pane.displayedCell(index)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            #expect(above.layer?.animation(forKey: "displacement") is CASpringAnimation)
        }
    }

    @Test func aJumpDuringPreloadHighlightsItsTargetWhenTheChatIsPresented() async throws {
        let core = FakeChatCore()
        core.setIds(Array(1...60))
        let pane = try await pane(core, attached: false)
        pane.history.jump(to: 30)
        CATransaction.flush()
        try pane.present()
        defer { pane.window.orderOut(nil) }
        let index = pane.table.row(at: CGPoint(x: 20, y: pane.top + pane.height / 2))
        let cell = try pane.displayedCell(index)
        #expect(cell.row?.entry.messageId == 30)
        #expect(cell.layer?.sublayers?.contains { $0.animation(forKey: "flash") != nil } == true)
    }
}
