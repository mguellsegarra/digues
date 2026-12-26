import Chatmail
import SwiftUI
import Testing
import UIKit

@testable import Digues

@MainActor
struct HistoryMessageMenuTests {
    @Test func liftingTheMessageDismissesTheKeyboardAndRestoresTheHistoryOnDismissal() async throws {
        try await KeyWindowTestLock.withLock {
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            let host = UIViewController()
            window.rootViewController = host
            let previousKeyWindow = scene.keyWindow
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                previousKeyWindow?.makeKey()
            }

            let data = Data(
                #"""
                {"id":1,"chatId":10,"fromId":12,"text":"See you soon","state":10,"timestamp":1,"sortTimestamp":1,
                 "receivedTimestamp":1,"sender":{"id":12,"displayName":"Peer","address":"peer@example.org","color":"#876492"},
                 "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
                """#.utf8)
            let message = try JSONDecoder().decode(ChatMessage.self, from: data)
            let source = UIView(frame: CGRect(x: 10, y: 230, width: 108, height: 35))
            source.backgroundColor = .red
            host.view.addSubview(source)
            let editor = UITextField(frame: CGRect(x: 10, y: 340, width: 160, height: 40))
            host.view.addSubview(editor)
            try #require(editor.becomeFirstResponder())
            let snapshot = UIGraphicsImageRenderer(size: source.bounds.size).image { source.layer.render(in: $0.cgContext) }
            let menu = HistoryMessageMenu(
                message: message, actions: ChatActions(), snapshot: snapshot,
                originalFrame: { source.convert(source.bounds, to: window) },
                setExtracted: { source.isHidden = $0 })

            // Preparing the overlay must neither obscure the conversation nor extract its source.
            menu.view.frame = window.bounds
            menu.view.layoutIfNeeded()
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            format.preferredRange = .standard
            let overlay = UIGraphicsImageRenderer(bounds: menu.view.bounds, format: format).image {
                menu.view.layer.render(in: $0.cgContext)
            }
            let pixels = try #require(overlay.cgImage?.dataProvider?.data) as Data
            #expect(!source.isHidden)
            #expect(pixels.allSatisfy { $0 == 0 }, "The menu must be transparent before the lift starts")

            menu.show(over: host)
            #expect(!editor.isFirstResponder)
            #expect(source.isHidden == !UIAccessibility.isReduceMotionEnabled)
            await withCheckedContinuation { done in menu.close { done.resume() } }
            #expect(!source.isHidden)
            #expect(menu.view.window == nil)
            #expect(!editor.isFirstResponder)
        }
    }

    @Test func aFailedMessageLeadsWithNotSentThatClosesTheMenuIntoMessageInfo() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }

        let data = Data(
            #"""
            {"id":2,"chatId":10,"fromId":1,"text":"Lost","state":24,"timestamp":1,"sortTimestamp":1,
             "receivedTimestamp":0,"sender":{"id":1,"displayName":"Me","address":"me@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown",
             "error":"Relay refused the message"}
            """#.utf8)
        let message = try JSONDecoder().decode(ChatMessage.self, from: data)
        let source = UIView(frame: CGRect(x: 200, y: 230, width: 108, height: 35))
        host.view.addSubview(source)
        let snapshot = UIGraphicsImageRenderer(size: source.bounds.size).image { source.layer.render(in: $0.cgContext) }
        let actions = ChatActions()
        let (opened, openedInfo) = AsyncStream<Int>.makeStream()
        actions.info = { openedInfo.yield($0.id) }
        let menu = HistoryMessageMenu(
            message: message, actions: actions, snapshot: snapshot,
            originalFrame: { source.convert(source.bounds, to: window) },
            setExtracted: { source.isHidden = $0 })
        await KeyWindowTestLock.withLock {
            menu.show(over: host)
        }
        menu.view.layoutIfNeeded()

        func buttons(in view: UIView) -> [UIButton] {
            view.subviews.flatMap { ($0 as? UIButton).map { [$0] } ?? buttons(in: $0) }
        }
        let rows = buttons(in: menu.view).filter { $0.bounds.height >= 44 }
        #expect(
            rows.prefix(2).map(\.accessibilityLabel) == [MessageDeliveryStatus.failed.label, String(localized: "Resend")])
        let status = try #require(rows.first)
        status.sendActions(for: .touchUpInside)
        var iterator = opened.makeAsyncIterator()
        #expect(await iterator.next() == 2)
        #expect(menu.view.window == nil)
    }

    @Test func selectIsSeparatedFromDeleteByAnInsetLine() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }

        let data = Data(
            #"""
            {"id":4,"chatId":10,"fromId":1,"text":"Hi","state":26,"timestamp":1,"sortTimestamp":1,
             "receivedTimestamp":0,"sender":{"id":1,"displayName":"Me","address":"me@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
            """#.utf8)
        let message = try JSONDecoder().decode(ChatMessage.self, from: data)
        let source = UIView(frame: CGRect(x: 200, y: 230, width: 108, height: 35))
        host.view.addSubview(source)
        let menu = HistoryMessageMenu(
            message: message, actions: ChatActions(), snapshot: UIImage(),
            originalFrame: { source.convert(source.bounds, to: window) }, setExtracted: { source.isHidden = $0 })
        await KeyWindowTestLock.withLock {
            menu.show(over: host)
        }
        menu.view.layoutIfNeeded()
        defer { menu.removeFromConversation() }

        func stackViews(in view: UIView) -> [UIStackView] {
            let own = (view as? UIStackView).map { [$0] } ?? []
            return own + view.subviews.flatMap(stackViews(in:))
        }
        let rows = try #require(stackViews(in: menu.view).first { $0.axis == .vertical })
        let arranged = rows.arrangedSubviews
        let deleteIndex = try #require(arranged.firstIndex { $0.accessibilityLabel == String(localized: "Delete") })
        let selectIndex = try #require(arranged.firstIndex { $0.accessibilityLabel == String(localized: "Select") })
        #expect(selectIndex == deleteIndex + 2)

        let container = arranged[deleteIndex + 1]
        #expect(!(container is UIButton))
        let line = try #require(container.subviews.first)
        #expect(abs(line.frame.height - 1) < 0.01)
        #expect(abs(line.frame.minX - 18) < 0.01)
        #expect(abs((container.bounds.width - line.frame.maxX) - 18) < 0.01)
        #expect(abs(arranged[selectIndex].bounds.height - 44) < 0.01)
    }

    @Test func trackReleaseUsesHoveredItemAndCancelRestoresEmoji() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }

        let data = Data(
            #"""
            {"id":5,"chatId":10,"fromId":12,"text":"Hello","state":10,"timestamp":1,"sortTimestamp":1,
             "receivedTimestamp":1,"sender":{"id":12,"displayName":"Peer","address":"peer@example.org","color":"#876492"},
             "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
            """#.utf8)
        let message = try JSONDecoder().decode(ChatMessage.self, from: data)
        let source = UIView(frame: CGRect(x: 10, y: 230, width: 108, height: 35))
        host.view.addSubview(source)
        let actions = ChatActions()
        let (reactedStream, reactedContinuation) = AsyncStream<String?>.makeStream()
        var reactedCount = 0
        actions.react = { _, emoji in
            reactedCount += 1
            reactedContinuation.yield(emoji)
        }
        let menu = HistoryMessageMenu(
            message: message, actions: actions, snapshot: UIImage(),
            originalFrame: { source.convert(source.bounds, to: window) }, setExtracted: { source.isHidden = $0 })
        await KeyWindowTestLock.withLock {
            menu.show(over: host)
        }
        menu.view.layoutIfNeeded()
        defer { menu.removeFromConversation() }

        func buttons(in view: UIView) -> [UIButton] {
            view.subviews.flatMap { ($0 as? UIButton).map { [$0] } ?? buttons(in: $0) }
        }
        let emojiButton = try #require(buttons(in: menu.view).first { !($0.currentTitle ?? "").isEmpty })
        let emoji = try #require(emojiButton.currentTitle)
        let emojiCenter = emojiButton.convert(
            CGPoint(x: emojiButton.bounds.midX, y: emojiButton.bounds.midY), to: menu.view)

        // Lifting without a prior hover leaves the menu open and sends no reaction.
        menu.track(emojiCenter, state: .ended)
        #expect(reactedCount == 0)
        #expect(menu.view.window != nil)

        // Cancelling after hovering clears the emoji scale and sends nothing.
        menu.track(emojiCenter, state: .changed)
        menu.track(.zero, state: .cancelled)
        #expect(reactedCount == 0)
        #expect(emojiButton.transform == .identity)

        // Hovering an emoji and lifting elsewhere still triggers the hovered emoji.
        menu.track(emojiCenter, state: .changed)
        menu.track(.zero, state: .ended)
        var iterator = reactedStream.makeAsyncIterator()
        #expect(await iterator.next() == emoji)
        #expect(reactedCount == 1)
    }

    @Test func extractedFrameIncludesOutsideReactionsWhileBubbleFrameStaysTight() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }

        func measureFrames(
            text: String, isOutgoing: Bool, hidesBurstFooter: Bool, reactionsJSON: String?
        ) throws -> (bubble: CGRect, extracted: CGRect) {
            let fromId = isOutgoing ? 1 : 12
            let state = isOutgoing ? 28 : 10
            let reactionsField = reactionsJSON.map { #","reactions":\#($0)"# } ?? ""
            let data = Data(
                #"""
                {"id":6,"chatId":10,"fromId":\#(fromId),"text":"\#(text)","state":\#(state),"timestamp":1,"sortTimestamp":1,
                 "receivedTimestamp":0,"sender":{"id":\#(fromId),"displayName":"Peer","address":"peer@example.org","color":"#876492"},
                 "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"\#(reactionsField)}
                """#.utf8)
            let message = try JSONDecoder().decode(ChatMessage.self, from: data)
            let cell = HistoryMessageCell(frame: CGRect(x: 0, y: 0, width: 393, height: 180))
            cell.contentConfiguration = UIHostingConfiguration {
                MessageRow(
                    message: message, position: .standalone, showsName: false, showsAvatar: false,
                    reservesAvatarColumn: false, containerWidth: 393, regularWidth: false, album: [],
                    burstPosition: nil, hidesBurstFooter: hidesBurstFooter
                )
                .environment(\.chatActions, ChatActions())
            }
            .margins(.all, 0)
            host.view.addSubview(cell)
            defer { cell.removeFromSuperview() }
            cell.setNeedsLayout()
            cell.layoutIfNeeded()
            cell.contentView.layoutIfNeeded()
            let bubble = try #require(cell.bubbleFrame)
            let extracted = try #require(cell.extractedFrame)
            return (bubble, extracted)
        }

        let singleReaction = #"{"reactions":[{"emoji":"👍","count":2,"isFromSelf":false}]}"#
        let wideReaction = #"{"reactions":[{"emoji":"👍","count":123,"isFromSelf":false}]}"#

        for isOutgoing in [true, false] {
            let plain = try measureFrames(
                text: "See you soon", isOutgoing: isOutgoing, hidesBurstFooter: false, reactionsJSON: nil)
            #expect(abs(plain.extracted.height - plain.bubble.height) < 0.5)
            #expect(abs(plain.extracted.width - plain.bubble.width) < 0.5)

            let reacted = try measureFrames(
                text: "See you soon", isOutgoing: isOutgoing, hidesBurstFooter: false, reactionsJSON: singleReaction)
            #expect(reacted.extracted.height > reacted.bubble.height + 10)
            #expect(reacted.extracted.insetBy(dx: -0.5, dy: -0.5).contains(reacted.bubble))

            // A narrow mid-burst bubble with a wider reaction pill expands extractedFrame horizontally
            // without shifting the bubble's outer edge.
            let narrowPlain = try measureFrames(
                text: "ok", isOutgoing: isOutgoing, hidesBurstFooter: true, reactionsJSON: nil)
            let narrowReacted = try measureFrames(
                text: "ok", isOutgoing: isOutgoing, hidesBurstFooter: true, reactionsJSON: wideReaction)
            #expect(narrowReacted.extracted.width > narrowReacted.bubble.width)
            #expect(narrowReacted.extracted.insetBy(dx: -0.5, dy: -0.5).contains(narrowReacted.bubble))
            if isOutgoing {
                #expect(abs(narrowReacted.bubble.maxX - narrowPlain.bubble.maxX) < 0.5)
            } else {
                #expect(abs(narrowReacted.bubble.minX - narrowPlain.bubble.minX) < 0.5)
            }
        }
    }
}
