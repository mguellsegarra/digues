import AppKit
import Testing

@testable import Digues

@MainActor
struct ChatMessageInfoTests {
    @Test func incomingFilesShowReceiptAndSizeAndOutgoingMessagesShowTheirStatus() throws {
        let incoming = try ChatHistoryFixture.message(
            1, from: 5,
            fields: [
                "fileBytes": 2048, "receivedTimestamp": 1_798_000_060,
                "sender": ["id": 5, "displayName": "Ada", "address": "ada@example.org", "color": "#895DD5"],
            ])
        let lines = ChatMessageInfo.summary(incoming)
        #expect(lines.count == 4)
        #expect(lines[2] == String(localized: "From: \("Ada") <\("ada@example.org")>"))
        #expect(lines[3] == String(localized: "Size: \(ByteCountFormatter.string(fromByteCount: 2048, countStyle: .file))"))
        let outgoing = ChatMessageInfo.summary(try ChatHistoryFixture.message(2))
        #expect(outgoing.count == 3)
        #expect(outgoing.last == String(localized: "Status: \(MessageDeliveryStatus.read.label)"))
    }

    @Test func translateIsOfferedOnlyForAnotherLanguage() throws {
        let app = try #require(Bundle.main.preferredLocalizations.first)
        try #require(app.hasPrefix("en"))
        #expect(ChatMessageTranslation.foreignLanguage(of: "See you at the station tomorrow morning.") == nil)
        let foreign = ChatMessageTranslation.foreignLanguage(of: "Ens veiem demà al matí a l'estació de tren, d'acord?")
        #expect(foreign?.languageCode == "ca")
    }

    @Test func pinnedListListsNewestFirstJumpsAndUnpins() throws {
        let pins = try [ChatHistoryFixture.message(1, text: "Old"), ChatHistoryFixture.message(2, text: "New")]
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 400, height: 200), styleMask: [], backing: .buffered, defer: true)
        let bar = ChatPinnedBar(frame: CGRect(x: 0, y: 0, width: 400, height: ChatPinnedBar.height))
        window.contentView?.addSubview(bar)
        var jumps: [Int] = [], unpinned: [Int] = []
        bar.onJump = { jumps.append($0) }
        bar.onUnpin = { unpinned.append($0.id) }
        bar.show(pins)
        bar.showList()
        let scroll = try #require(bar.list.contentViewController?.view as? NSScrollView)
        let list = try #require(scroll.documentView?.subviews)
        #expect(list.map { $0.accessibilityLabel() } == ["Guest: New", "Guest: Old"])
        try #require(list[1] as? NSButton).performClick(nil)
        let unpin = try #require(list[0].subviews.compactMap { $0 as? NSButton }.first)
        unpin.performClick(nil)
        #expect(jumps == [1])
        #expect(unpinned == [2])
    }
}
