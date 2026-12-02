import AppKit
import Testing

@testable import Digues

@MainActor @Suite
struct ChatRowLayoutTests {
    @Test(arguments: [CGFloat(500), 900])
    func groupMarginsQuoteThumbnailAndUnreadBarUseTheAvailablePane(_ pane: CGFloat) throws {
        var style = ChatRowStyle()
        style.peerNames = MacPalette.reference(isDark: true).peerNames
        let quote: [String: Any] = [
            "kind": "WithMessage", "text": "Short quote", "authorDisplayColor": "#895DD5", "authorDisplayName": "Guest",
            "messageId": 15, "chatId": 10, "image": "/fixture/photo.jpg",
        ]
        let message = try ChatHistoryFixture.message(
            16, text: String(repeating: "A few words. ", count: 15), from: 12,
            fields: ["quote": quote])
        let item = HistoryItem.message(
            message, position: .standalone, showsName: true, showsAvatar: true, groupColumn: true, key: 16)
        let width = ChatRowLayout.textWidth(pane: pane, group: true)
        let layout = ChatRowLayout(entry: .item(item), width: width, style: style, options: ChatRowOptions())
        #expect(width == (pane == 500 ? 367 : 450))
        #expect(layout.origin(in: pane).x == 49)
        let view = ChatRowView(frame: CGRect(x: 0, y: 0, width: pane, height: layout.height))
        view.show(layout)
        view.layoutSubtreeIfNeeded()
        let avatar = try #require(view.subviews.compactMap { $0 as? AvatarView }.first)
        #expect(avatar.frame.minX == 13 && avatar.frame.size == CGSize(width: 36, height: 36))
        let panel = try #require(layout.quote)
        #expect(panel.rect.height >= 38 && panel.rect.width == layout.size.width - 28)
        #expect(layout.quoteImage?.rect.size == CGSize(width: 30, height: 30))
        #expect(layout.parts[0].layout.text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == panel.tint)
        for part in layout.parts.prefix(3) {
            #expect((part.layout.text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == 13)
        }
        #expect(
            layout.targets.contains { box, action in
                if case .quote(15) = action { return box == panel.rect }
                return false
            })
        let unread = ChatRowLayout(entry: .unread, width: width, style: style, options: ChatRowOptions())
        #expect(unread.height == 32)
        #expect(
            CGRect(origin: unread.origin(in: pane), size: unread.backgroundSize(in: pane))
                == CGRect(x: 10, y: 6, width: pane - 20, height: 20))
    }

    @Test(arguments: [false, true])
    func reactionCapsulesWrapAndOnlyTheOwnReactionUsesTheFilledColor(outgoing: Bool) throws {
        let palette = MacPalette.reference(isDark: true)
        var style = ChatRowStyle()
        style.accent = palette.accent
        style.outgoing = palette.outgoing
        style.outgoingMeta = palette.outgoingMeta
        let reactions: [[String: Any]] = ["👍", "🌲", "❤️"].enumerated().map {
            ["emoji": $0.element, "count": 2, "isFromSelf": $0.offset == 1]
        }
        let message = try ChatHistoryFixture.message(10, from: outgoing ? 1 : 12, fields: ["reactions": ["reactions": reactions]])
        let item = HistoryItem.message(
            message, position: .standalone, showsName: false, showsAvatar: false, groupColumn: false, key: 10)
        let layout = ChatRowLayout(entry: .item(item), width: 108, style: style, options: ChatRowOptions())
        let tint = outgoing ? palette.outgoingMeta : palette.accent
        try #require(layout.panels.count == 3)
        let first = layout.panels[0], own = layout.panels[1], wrapped = layout.panels[2]
        #expect(own.rect.height == 26 && own.radius == 13 && own.rect.width >= 34)
        #expect(own.color == tint && first.color == tint.withAlphaComponent(0.15))
        #expect(own.rect.minX == first.rect.maxX + 5 && own.rect.minY == first.rect.minY)
        #expect(wrapped.rect.minX == first.rect.minX && wrapped.rect.minY == first.rect.maxY + 5)
        #expect(
            layout.targets.contains { rect, action in
                if case .react(nil) = action { return rect == own.rect }
                return false
            })
    }
}
