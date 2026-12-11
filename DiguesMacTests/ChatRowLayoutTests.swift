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
    func meActionIsAThoughtCloudBesideTheSendersAvatarWithReactionsInside(outgoing: Bool) throws {
        let reactions: [[String: Any]] = [["emoji": "👍", "count": 1, "isFromSelf": false]]
        let message = try ChatHistoryFixture.message(
            10, text: "/me waves from the **Pyrenees**", from: outgoing ? 1 : 12,
            fields: ["reactions": ["reactions": reactions]])
        let item = HistoryItem.message(
            message, position: .standalone, showsName: true, showsAvatar: false, groupColumn: false, key: 10)
        var options = ChatRowOptions()
        options.selfName = "Marta"
        let layout = ChatRowLayout(entry: .item(item), width: 450, style: ChatRowStyle(), options: options)
        #expect(layout.isCloud && !layout.isPill && layout.avatar?.id == message.sender.id)
        #expect(layout.bodyText == (outgoing ? "Marta" : "Guest") + " waves from the Pyrenees")
        #expect((layout.receipt != nil) == outgoing)
        // The cloud holds its text and the reaction chip; the row adds the 20 pt lift and 6 above and below.
        let bounds = CGRect(origin: .zero, size: layout.size)
        let chip = try #require(layout.panels.last)
        #expect(bounds.insetBy(dx: 22, dy: 15).contains(chip.rect))
        #expect(layout.height == 6 + layout.size.height + 20 + 6)
        let x = layout.origin(in: 900).x
        #expect(outgoing ? x + layout.size.width == 900 - 13 - 36 - 24 : x == 13 + 36 + 24)
        // The small dot sits by the avatar, the big one by the cloud, both beside the avatar's top.
        let dots = layout.thoughtDots
        #expect(dots.map(\.width) == [4.5, 7.5])
        #expect(
            outgoing
                ? dots[0].minX > dots[1].maxX && dots[1].minX > layout.size.width
                : dots[0].maxX < dots[1].minX && dots[1].maxX < 0)
        let view = ChatRowView(frame: CGRect(x: 0, y: 0, width: 900, height: layout.height))
        view.show(layout)
        view.layoutSubtreeIfNeeded()
        let avatar = try #require(view.subviews.compactMap { $0 as? AvatarView }.first)
        #expect(avatar.frame.maxY == layout.gap + layout.size.height + 20)
        #expect(outgoing ? avatar.frame.maxX == 900 - 13 : avatar.frame.minX == 13)
    }

    @Test func captionlessPictureCarriesItsTimeInAPillAndHangsItsReactionsUnderTheBubble() throws {
        let fields: [String: Any] = [
            "viewType": "Image", "file": "/fixture/photo.jpg", "dimensionsWidth": 600, "dimensionsHeight": 400,
        ]
        let plain = try ChatHistoryFixture.message(10, text: "", from: 12, fields: fields)
        var reacted = fields
        reacted["reactions"] = ["reactions": [["emoji": "👍", "count": 2, "isFromSelf": true]]]
        let withReactions = try ChatHistoryFixture.message(11, text: "", from: 12, fields: reacted)
        func layout(_ message: ChatMessage) -> ChatRowLayout {
            let item = HistoryItem.message(
                message, position: .standalone, showsName: false, showsAvatar: false, groupColumn: false, key: message.id)
            return ChatRowLayout(entry: .item(item), width: 450, style: ChatRowStyle(), options: ChatRowOptions())
        }
        let first = layout(plain)
        let media = try #require(first.mediaTiles.first?.rect)
        let pill = try #require(first.timePill?.rect)
        #expect(pill.maxX == media.maxX - 6 && pill.maxY == media.maxY - 6 && pill.height == 17)
        #expect(first.size.height == media.maxY + 3 && first.backgroundHeight == nil && first.position == .standalone)
        let second = layout(withReactions)
        let bubble = try #require(second.backgroundHeight)
        let chip = try #require(second.panels.last)
        #expect(second.timePill != nil && bubble == (second.mediaTiles.first?.rect.maxY ?? 0) + 3)
        #expect(chip.rect.minY == bubble + 4 && chip.rect.minX == 7 && second.size.height == chip.rect.maxY + 4)
        #expect(second.position == .first)
        #expect(second.backgroundSize(in: 900).height == bubble)
    }

    @Test func callBubbleShowsItsDirectionAndCallsBackOnClick() throws {
        let message = try ChatHistoryFixture.message(10, text: "Outgoing call", fields: ["viewType": "Call"])
        let item = HistoryItem.message(
            message, position: .standalone, showsName: false, showsAvatar: false, groupColumn: false, key: 10)
        let layout = ChatRowLayout(entry: .item(item), width: 450, style: ChatRowStyle(), options: ChatRowOptions())
        let arrow = try #require(layout.callArrow)
        let icon = try #require(layout.symbol)
        #expect(arrow.name == "arrow.up.right" && icon.name == "phone")
        #expect(icon.rect.minX > (layout.parts.map { $0.origin.x + $0.layout.size.width }.max() ?? 0))
        #expect(layout.parts.count == 2)  // title and subtitle, no separate time
        let target = try #require(layout.targets.first)
        guard case .call = target.action else { Issue.record("no call target"); return }
        #expect(target.rect.contains(icon.rect))
    }

    @Test func serviceMessageWrapsCentredLines() throws {
        let text = "Marta added Guest, Alice Rivera, Bob Chen and Clara Soler to the group"
        let layout = ChatRowLayout(
            entry: .item(.service(id: 3, text: text)), width: 200, style: ChatRowStyle(), options: ChatRowOptions())
        let label = try #require(layout.parts.first?.layout)
        #expect(label.lines.count > 1 && label.size.width <= 200)
        let centres = label.lines.map { $0.x + $0.width / 2 }
        #expect(centres.allSatisfy { abs($0 - label.size.width / 2) <= 3 })
        #expect((label.text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont) == MacTypography.servicePill)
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

    @Test func failedSendDrawsTheMarkerBesideTheBubbleInsteadOfAReceipt() throws {
        let text = String(repeating: "A few words. ", count: 40)
        func layout(state: Int) throws -> ChatRowLayout {
            let message = try ChatHistoryFixture.message(20, text: text, fields: ["state": state])
            let item = HistoryItem.message(
                message, position: .standalone, showsName: false, showsAvatar: false, groupColumn: false, key: 20)
            return ChatRowLayout(entry: .item(item), width: 400, style: ChatRowStyle(), options: ChatRowOptions())
        }
        let sent = try layout(state: 28)
        let failed = try layout(state: 24)
        #expect(sent.failedMarker == nil && sent.receipt != nil)
        #expect(failed.receipt == nil)
        let marker = try #require(failed.failedMarker)
        #expect(marker.rect == CGRect(x: failed.size.width + 2, y: failed.size.height - 22, width: 22, height: 22))
        #expect(failed.size.width <= sent.size.width - 24)
        #expect(failed.origin(in: 700).x == 700 - 13 - failed.size.width - 24)
        let view = ChatRowView(frame: CGRect(x: 0, y: 0, width: 700, height: failed.height))
        view.show(failed)
        #expect(view.accessibilityLabel()?.hasSuffix(", " + String(localized: "Failed to send")) == true)
    }

    @Test func linkPreviewCardFillsTheBubbleAndReservesItsPicture() throws {
        let url = try #require(URL(string: "https://example.org/page"))
        let message = try ChatHistoryFixture.message(21, text: "Look https://example.org/page", from: 12)
        let item = HistoryItem.message(
            message, position: .standalone, showsName: false, showsAvatar: false, groupColumn: false, key: 21)
        func layout(_ preview: LinkPreview?) -> ChatRowLayout {
            var options = ChatRowOptions()
            options.preview = url
            options.linkPreview = preview
            return ChatRowLayout(entry: .item(item), width: 400, style: ChatRowStyle(), options: options)
        }
        let pending = layout(nil)
        let card = try #require(pending.linkCard)
        #expect(card.rect.minX == 17 && card.rect.width == 400 && pending.size.width == 428)
        #expect(card.image == nil && card.preview == nil)
        #expect(pending.targets.contains { if case .url(url) = $0.action { $0.rect == card.rect } else { false } })

        let page = LinkPreview(
            url: url, site: "Example", title: "A page", description: "What it is about", imageFile: "a.jpg",
            imageWidth: 64, imageHeight: 64)
        let small = try #require(layout(page).linkCard)
        #expect(small.image == CGRect(x: card.rect.maxX - 60, y: small.rect.minY + 6, width: 54, height: 54))
        #expect(small.rect.height >= 66 && small.rect.width == 400)

        let wide = LinkPreview(
            url: url, site: "Example", title: "A page", imageFile: "b.jpg", imageWidth: 1200, imageHeight: 600)
        let large = try #require(layout(wide).linkCard)
        let image = try #require(large.image)
        #expect(image.minX == large.rect.minX + 9 && image.width == 385 && image.height == floor(385 / 2))
        #expect(large.rect.maxY == image.maxY + 6)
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
