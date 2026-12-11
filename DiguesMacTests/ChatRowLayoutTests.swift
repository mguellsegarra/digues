import AppKit
import Chatmail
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
            layout.targets.contains { target in
                if case .quote(15) = target.action { return target.rect == panel.rect }
                return false
            })
        let unread = ChatRowLayout(entry: .unread, width: width, style: style, options: ChatRowOptions())
        #expect(unread.height == 32)
        #expect(
            CGRect(origin: unread.origin(in: pane), size: unread.backgroundSize(in: pane))
                == CGRect(x: 10, y: 6, width: pane - 20, height: 20))
    }

    @Test func addingMyReactionPopsItsChipOnlyWhenMotionIsEnabled() throws {
        func layout(own: Bool) throws -> ChatRowLayout {
            let reaction: [String: Any] = ["emoji": "👍", "count": own ? 2 : 1, "isFromSelf": own]
            let message = try ChatHistoryFixture.message(10, fields: ["reactions": ["reactions": [reaction]]])
            let item = HistoryItem.message(
                message, position: .standalone, showsName: false, showsAvatar: false, groupColumn: false, key: 10)
            return ChatRowLayout(entry: .item(item), width: 300, style: ChatRowStyle(), options: ChatRowOptions())
        }
        let rect = CGRect(x: 0, y: 0, width: 420, height: 100)
        let window = NSWindow(contentRect: rect, styleMask: [], backing: .buffered, defer: true)
        let cell = ChatRowView(frame: rect)
        window.contentView = cell
        cell.show(try layout(own: false))
        func poppingChip() -> CALayer? {
            cell.layer?.sublayers?.first { $0.animation(forKey: "reactionPop") != nil }
        }
        #expect(poppingChip() == nil)
        let selected = try layout(own: true)
        cell.show(selected)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            #expect(poppingChip() == nil)
        } else {
            let chip = try #require(poppingChip())
            let target = try #require(selected.targets.first { $0.ownReaction == "👍" })
            let origin = selected.origin(in: rect.width)
            #expect(chip.frame == target.rect.offsetBy(dx: origin.x, dy: origin.y))
            cell.show(selected)
            #expect(poppingChip() === chip)
        }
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
            layout.targets.contains { target in
                if case .react(nil) = target.action { return target.rect == own.rect }
                return false
            })
    }

    @Test(arguments: [false, true])
    func meActionIsACentredPillNamedAfterTheSenderWithReactionsBelow(outgoing: Bool) throws {
        var style = ChatRowStyle()
        style.pill = .black
        style.pillText = .white
        let reactions: [[String: Any]] = [["emoji": "👍", "count": 1, "isFromSelf": false]]
        let message = try ChatHistoryFixture.message(
            10, text: "/me waves from the **Pyrenees**", from: outgoing ? 1 : 12,
            fields: ["reactions": ["reactions": reactions]])
        let item = HistoryItem.message(
            message, position: .standalone, showsName: true, showsAvatar: true, groupColumn: true, key: 10)
        var options = ChatRowOptions()
        options.selfName = "Marta"
        let layout = ChatRowLayout(entry: .item(item), width: 450, style: style, options: options)
        #expect(layout.isPill && layout.fill == nil && layout.avatar == nil)
        #expect(layout.bodyText == (outgoing ? "Marta" : "Guest") + " waves from the Pyrenees")
        #expect((layout.receipt != nil) == outgoing)
        let pill = try #require(layout.panels.first)
        let chip = try #require(layout.panels.last)
        #expect(pill.color == .black && pill.rect.minY == 0)
        #expect(chip.rect.minY == pill.rect.maxY + 4 && abs(chip.rect.midX - pill.rect.midX) <= 1)
        #expect(layout.height == layout.gap + layout.size.height + 4 && layout.size.height == chip.rect.maxY)
        #expect(layout.origin(in: 900).x == floor((900 - layout.size.width) / 2))
    }

    @Test func fewReactorsShowTheirAvatarsInPlaceOfTheCount() throws {
        let layout = try ReactorChipFixture.layout()
        #expect(layout.reactorAvatars.map(\.contact.id) == [5, 7])
        #expect(layout.reactorAvatars.map(\.rect.size) == Array(repeating: CGSize(width: 18, height: 18), count: 2))
        #expect(layout.reactorAvatars[1].rect.minX - layout.reactorAvatars[0].rect.minX == 12)
        let counts = layout.parts.map { String($0.layout.text.string) }
        #expect(counts.contains("4") && !counts.contains("2"))  // four reactors keep the count
        let chips = layout.targets.filter { if case .react = $0.action { true } else { false } }
        #expect(chips.map(\.reactors) == ["👍 from Ann and Ben", nil])
        let first = try #require(chips.first)
        #expect(first.rect.width == 65)  // 10 + emoji 16 + 5 + two avatars 18 + 12 + 4
    }
}

/// A two-reactor 👍 chip and a four-reactor ❤️ chip.
@MainActor
enum ReactorChipFixture {
    static func layout(style: ChatRowStyle = ChatRowStyle()) throws -> ChatRowLayout {
        let reactions: [String: Any] = [
            "reactions": [
                ["emoji": "👍", "count": 2, "isFromSelf": false], ["emoji": "❤️", "count": 4, "isFromSelf": true],
            ]
        ]
        let message = try ChatHistoryFixture.message(10, text: "Lunch at one?", from: 12, fields: ["reactions": reactions])
        let contacts = try JSONDecoder().decode(
            [ContactInfo].self,
            from: Data(
                (##"[{"id":5,"displayName":"Ann","address":"a@example.org","color":"#C94C4C"},"##
                    + ##"{"id":7,"displayName":"Ben","address":"b@example.org","color":"#4C7BC9"}]"##).utf8))
        var options = ChatRowOptions()
        options.reactors[10] = MessageReactors(
            reactions: try #require(message.reactions), byEmoji: ["👍": contacts, "❤️": contacts])
        let item = HistoryItem.message(
            message, position: .standalone, showsName: false, showsAvatar: false, groupColumn: false, key: 10)
        return ChatRowLayout(entry: .item(item), width: 300, style: style, options: options)
    }
}
