import AppKit
import Chatmail
import Testing

@testable import Digues

@MainActor @Suite(.serialized, .timeLimit(.minutes(1)))
struct ChatComposerViewTests {
    @MainActor private final class Chat {
        private let suite: String
        private let defaults: UserDefaults
        let store: ChatStore
        let composer: ChatComposerView
        let history: ChatHistoryView
        let pane: ChatPaneView
        let window: NSWindow

        init() async throws {
            let name = "ChatComposerViewTests-\(UUID().uuidString)"
            suite = name
            defaults = try #require(UserDefaults(suiteName: name))
            let core = FakeChatCore()
            core.setIds(Array(1...40))
            store = ChatStore(
                client: core, accountId: 721, chatId: 10, linkPreviewDefaults: defaults,
                draftDirectory: FileManager.default.temporaryDirectory.appending(path: name))
            await store.loadNow()
            composer = ChatComposerView(store: store)
            history = ChatHistoryView(store: store)
            let bounds = CGRect(x: 0, y: 0, width: 540, height: 360)
            pane = ChatPaneView(frame: bounds, history: history, composer: composer)
            window = DiguesWindow(contentRect: bounds, styleMask: [], backing: .buffered, defer: false)
            window.setFrameOrigin(CGPoint(x: (NSScreen.screens.map(\.frame.maxX).max() ?? 0) + 2000, y: 0))
            window.contentView = pane
            pane.addSubview(history)
            pane.addSubview(composer)
            pane.addSubview(composer.autocomplete)
            composer.onJump = { [history] in history.jump(to: $0) }
            composer.onResize = { [weak pane] in pane?.needsLayout = true }
            let confirmation = ChatConfirmationView()
            pane.arrange = { $0.layoutHistory(top: 52, confirmation: confirmation) }
            composer.bind()
            history.bind()
            pane.layoutSubtreeIfNeeded()
        }

        func type(_ text: String) {
            let editor = composer.editor
            editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
            pane.layoutSubtreeIfNeeded()
        }

        func arrow(up: Bool, command: Bool = false) throws -> Bool {
            let characters = up ? "\u{f700}" : "\u{f701}"
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero,
                    modifierFlags: command ? [.command, .numericPad, .function] : [.numericPad, .function],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: up ? 126 : 125))
            try #require(event.window === window)
            try #require(event.specialKey == (up ? .upArrow : .downArrow))
            return pane.handleChatKey(event)
        }

        func close() async {
            let buffer = composer.buffer
            composer.leave()
            await buffer?.save()?.value
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appending(path: suite))
            window.orderOut(nil)
        }
    }

    private func withChat(_ check: @MainActor (Chat) async throws -> Void) async throws {
        let chat = try await Chat()
        do {
            try await check(chat)
        } catch {
            await chat.close()
            throw error
        }
        await chat.close()
    }

    @Test func fieldClampsBeforeAddingTheQuoteAndPreservesTheHistoryAnchor() async throws {
        try await withChat { chat in
            let composer = chat.composer
            let editor = composer.editor
            let scroll = try #require(editor.enclosingScrollView)
            let historyScroll = try #require(chat.history.subviews.compactMap { $0 as? NSScrollView }.first)
            let table = try #require(historyScroll.documentView as? NSTableView)
            let field = try #require(
                sequence(first: editor as NSView, next: { $0.superview }).compactMap { $0 as? ChatComposerField }.first)
            let capsule = try #require(field.subviews.compactMap { $0 as? ChatComposerSendCapsule }.first)
            let initialField = field.bounds.width, wrap = editor.frame.width
            #expect(composer.frame.height == 40 + 12 && capsule.isHidden)
            chat.type("A\nB")
            let manager = try #require(editor.layoutManager)
            let line = manager.defaultLineHeight(for: try #require(editor.font))
            #expect(composer.frame.height == max(40, ceil(2 * line) + 10) + 12)
            #expect(!capsule.isHidden && capsule.frame.size == CGSize(width: 40, height: 32))
            #expect(field.bounds.width == initialField + 50 && editor.frame.width == wrap)
            #expect(field.bounds.maxX - capsule.frame.maxX == 4 && field.bounds.maxY - capsule.frame.maxY == 4)
            chat.type(String(repeating: "A\n", count: 60))
            let maximum = floor(chat.pane.bounds.height / 2) + 50
            #expect(composer.frame.height == maximum + 12 && scroll.hasVerticalScroller)
            let last = try #require(chat.store.messages.last)
            composer.reply(last)
            chat.pane.layoutSubtreeIfNeeded()
            #expect(composer.frame.height == maximum + 10 + ChatComposerAccessoryView.height + 12)
            #expect(abs(table.bounds.maxY - historyScroll.documentVisibleRect.maxY + historyScroll.contentInsets.bottom) <= 2)

            chat.history.jump(to: 18)
            let reading = historyScroll.documentVisibleRect.minY
            #expect(chat.history.lastVisibleEditableMessage == nil)
            chat.type("")
            #expect(abs(historyScroll.documentVisibleRect.minY - reading) <= 1)
            #expect(!scroll.hasVerticalScroller && capsule.isHidden && editor.frame.width == wrap)
        }
    }

    @Test(arguments: [":s", "https://sm", "time:sm"])
    func shortOrEmbeddedColonsLeaveAutocompleteHidden(_ text: String) {
        let selection = NSRange(location: text.utf16.count, length: 0)
        #expect(
            ChatAutocompleteView.Content.forInput(text, selection: selection, roster: MentionRoster(), allowsSearch: true) == nil)
    }

    @Test(arguments: [true, false])
    func matchingStickersShowOnlyWhereASearchCouldSend(_ allowsSearch: Bool) throws {
        let sticker = try #require(Sticker(fileName: "Cats__👍__a.webp"))
        let selection = NSRange(location: "👍".utf16.count, length: 0)
        let content = ChatAutocompleteView.Content.forInput(
            "👍", selection: selection, roster: MentionRoster(), allowsSearch: allowsSearch, stickers: [sticker])
        #expect(content == (allowsSearch ? .stickers([sticker]) : nil))
    }

    @Test func emojiCompletionReplacesOnlyTheColonTokenAtTheCaret() async throws {
        try await withChat { chat in
            chat.composer.focus()
            let editor = chat.composer.editor
            chat.type("👋 :sm tomorrow")
            editor.setSelectedRange(NSRange(location: "👋 :sm".utf16.count, length: 0))
            try #require(!chat.composer.autocomplete.isHidden)
            editor.doCommand(by: #selector(NSResponder.moveRight(_:)))
            editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
            let choices = EmojiCatalog.search("sm")
            try #require(choices.count > 1)
            #expect(editor.string == "👋 \(choices[1]) tomorrow")
            #expect(chat.composer.buffer?.input == editor.string && chat.composer.autocomplete.isHidden)
        }
    }

    @Test func mentionCompletionUsesTheCaretAndEscapeKeepsTheDraft() async throws {
        try await withChat { chat in
            let composer = chat.composer
            let editor = composer.editor
            composer.mentions = MentionRoster(members: [
                .init(id: 5, name: "Anna", address: "anna@example.org", color: nil, avatarPath: nil),
                .init(id: 6, name: "Joanna", address: "jo@example.org", color: nil, avatarPath: nil),
            ])
            composer.focus()
            chat.type("👋 @an later")
            editor.setSelectedRange(NSRange(location: "👋 @an".utf16.count, length: 0))
            try #require(!composer.autocomplete.isHidden)
            editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
            editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
            #expect(editor.string == "👋 @Joanna later")
            #expect(composer.buffer?.input == editor.string && composer.autocomplete.isHidden)
            chat.type("@gi")
            try #require(!composer.autocomplete.isHidden)
            #expect(composer.escape())
            composer.mentions = MentionRoster()
            #expect(composer.autocomplete.isHidden && editor.string == "@gi")
            chat.type("@pi")
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            #expect(editor.string == "@pic " && !composer.autocomplete.isHidden)
        }
    }

    @Test func inlineSearchAcceptsOnlyTheCurrentPageByKeyboardOrClick() async throws {
        let core = FakeChatCore()
        core.hold("cats#1")
        let bytes = Data()
        let url = URL(filePath: "/fixture.png")
        let view = ChatAutocompleteView(
            search: { query, _ in
                await core.checkpoint(query.query)
                let results = ["one", "two"].map {
                    InlineResult(id: query.query + $0, preview: url, file: url, size: .zero)
                }
                return InlinePage(results: results, next: nil)
            }, preview: { _ in bytes })
        var picked: [String] = []
        view.onResult = { _, result in picked.append(result.id) }
        let cats = InlineQuery(kind: .pic, query: "cats")
        let dogs = InlineQuery(kind: .pic, query: "dogs")
        view.update(.inline(cats))
        try await core.waitUntilHeld("cats#1")
        let updates = AsyncStream<Void>.makeStream()
        view.onResize = { updates.continuation.yield(()) }
        view.update(.inline(dogs))
        #expect(view.handle(#selector(NSResponder.insertNewline(_:))) && picked.isEmpty)
        core.release("cats#1")
        for await _ in updates.stream {
            _ = view.handle(#selector(NSResponder.moveRight(_:)))
            _ = view.handle(#selector(NSResponder.insertNewline(_:)))
            if !picked.isEmpty { break }
        }
        updates.continuation.finish()
        let strip = try #require(
            view.subviews.compactMap { ($0 as? NSBox)?.contentView }.first?.subviews
                .compactMap { $0 as? NSScrollView }.first?.documentView)
        let first = try #require(strip.subviews.compactMap { $0 as? NSButton }.first)
        first.performClick(nil)
        #expect(picked == ["dogstwo", "dogsone"])
        view.update(nil)
    }

    @Test func windowArrowsUseTheFocusedChatAndRespectTextAndMarkedInput() async throws {
        try await withChat { chat in
            let composer = chat.composer
            #expect(chat.window.makeFirstResponder(chat.pane))
            #expect(try chat.arrow(up: true))
            #expect(composer.buffer?.edit?.id == 40 && chat.window.firstResponder === composer.editor)
            #expect(composer.escape() && composer.buffer?.edit == nil)
            #expect(try chat.arrow(up: true, command: true))
            #expect(try chat.arrow(up: true, command: true))
            #expect(composer.buffer?.reply?.id == 39)
            #expect(try chat.arrow(up: false, command: true))
            #expect(composer.buffer?.reply?.id == 40)
            chat.type("draft")
            #expect(try !chat.arrow(up: true))
            #expect(!composer.escape() && composer.buffer?.reply?.id == 40)
            chat.type("")
            composer.editor.setMarkedText(
                "あ", selectedRange: NSRange(location: 1, length: 0), replacementRange: composer.editor.selectedRange())
            #expect(try !chat.arrow(up: true, command: true))
            #expect(!composer.escape())
            composer.editor.unmarkText()
            chat.type("")
            #expect(composer.escape() && composer.buffer?.reply == nil)

            chat.history.jump(to: 18)
            let scroll = try #require(chat.history.subviews.compactMap { $0 as? NSScrollView }.first)
            let y = scroll.documentVisibleRect.minY
            #expect(try chat.arrow(up: true))
            #expect(scroll.documentVisibleRect.minY < y && composer.buffer?.edit == nil)
            #expect(try chat.arrow(up: false))
            #expect(scroll.documentVisibleRect.minY == y)
            let otherInput = NSTextView()
            chat.pane.addSubview(otherInput)
            #expect(chat.window.makeFirstResponder(otherInput))
            #expect(try !chat.arrow(up: true, command: true))
        }
    }

    @Test func animatedReplyKeepsTheLastRowPinnedOnEveryLayoutPass() async throws {
        try await withChat { chat in
            chat.window.orderBack(nil)
            let scroll = try #require(chat.history.subviews.compactMap { $0 as? NSScrollView }.first)
            let table = try #require(scroll.documentView as? NSTableView)
            let start = chat.composer.frame.height
            let end = start + ChatComposerAccessoryView.height + 10
            let layouts = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
            chat.composer.onResize = { [weak pane = chat.pane] in
                pane?.needsLayout = true
                layouts.continuation.yield(())
            }
            chat.composer.reply(try #require(chat.store.messages.last))
            var sawIntermediateHeight = false
            for await _ in layouts.stream {
                chat.pane.layoutSubtreeIfNeeded()
                let height = chat.composer.frame.height
                #expect(abs(scroll.contentInsets.bottom - height) < 1)
                #expect(abs(table.bounds.maxY - scroll.documentVisibleRect.maxY + height) <= 2)
                if height == end { break }
                if height > start { sawIntermediateHeight = true }
            }
            layouts.continuation.finish()
            #expect(sawIntermediateHeight || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
    }

    @Test func mediaCardShowsWarmPixelsAndSeparatesJumpFromDismiss() async throws {
        try await withChat { chat in
            let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).tiff")
            let picture = NSImage(size: CGSize(width: 8, height: 8), flipped: false) { rect in
                NSColor.red.setFill()
                rect.fill()
                return true
            }
            try #require(picture.tiffRepresentation).write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            _ = try #require(await ChatThumbnails.load(file.path, video: false))
            let photo = try #require(ChatMessage.pending(id: 12, chatId: 10, text: "", replyingTo: nil, image: (file, 8, 8)))
            var jumped: Int?
            chat.composer.onJump = { jumped = $0 }
            chat.composer.reply(photo)
            chat.type("my draft")
            let field = try #require(
                sequence(first: chat.composer.editor as NSView, next: { $0.superview }).compactMap { $0 as? ChatComposerField }
                    .first)
            let card = try #require(field.subviews.flatMap(\.subviews).compactMap { $0 as? ChatComposerAccessoryView }.first)
            let thumb = try #require(card.subviews.first { $0.frame.size == CGSize(width: 30, height: 30) })
            let bitmap = try #require(thumb.bitmapImageRepForCachingDisplay(in: thumb.bounds))
            let graphics = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
            thumb.layer?.render(in: graphics.cgContext)
            let center = try #require(bitmap.colorAt(x: 15, y: 15)?.usingColorSpace(.deviceRGB))
            #expect(!thumb.isHidden && center.alphaComponent > 0.9)
            #expect(center.redComponent > max(center.greenComponent, center.blueComponent) + 0.5)
            let buttons = card.subviews.compactMap { $0 as? NSButton }
            let open = try #require(buttons.first { $0.isTransparent })
            let close = try #require(buttons.first { $0.toolTip == String(localized: "Cancel reply") })
            open.performClick(nil)
            #expect(jumped == photo.id && chat.composer.buffer?.reply?.id == photo.id)
            close.performClick(nil)
            #expect(chat.composer.buffer?.reply == nil && chat.composer.editor.string == "my draft")
        }
    }

    @Test func escapeAsksBeforeDiscardingAnEditedMessageAndRestoresTheDraft() async throws {
        try await withChat { chat in
            chat.type("my draft")
            let message = try #require(chat.store.messages.last)
            chat.composer.edit(message)
            chat.type("changed")
            chat.window.orderBack(nil)
            #expect(chat.composer.escape())
            let sheet = try #require(chat.window.attachedSheet)
            #expect(chat.composer.buffer?.input == "changed")
            #expect(try !chat.arrow(up: true))
            let discarded = AsyncStream<Void>.makeStream()
            chat.composer.onResize = { [weak composer = chat.composer] in
                if composer?.buffer?.edit == nil { discarded.continuation.finish() }
            }
            chat.window.endSheet(sheet, returnCode: .alertSecondButtonReturn)
            for await _ in discarded.stream {}
            #expect(chat.composer.editor.string == "my draft")
        }
    }
}
