import Chatmail
import SwiftUI
import Testing

@testable import Digues

@MainActor struct StickerFlightTests {
    @Test func repeatedTapsKeepTheirOwnOriginsAndOtherChatsCannotConsumeThem() {
        let flight = StickerFlight()
        let first = CGRect(x: 10, y: 120, width: 60, height: 60)
        let second = first.offsetBy(dx: 80, dy: 80)
        flight.launch(path: "/pack/a.tgs", frame: first)
        flight.launch(path: "/pack/b.tgs", frame: second)
        flight.launch(path: "/pack/a.tgs", frame: second)
        #expect(StickerFlight().takeOrigin(named: "a.tgs") == nil)
        #expect(flight.takeOrigin(named: "b.tgs")?.frame == second)
        #expect(flight.takeOrigin(named: "a.tgs")?.frame == first)
        #expect(flight.takeOrigin(named: "a.tgs")?.frame == second)
        #expect(flight.takeOrigin(named: "a.tgs") == nil)
    }

    @Test func failedSendDoesNotStealTheNextTap() throws {
        let flight = StickerFlight()
        let frame = CGRect(x: 12, y: 120, width: 60, height: 60)
        flight.launch(path: "/pack/a.tgs", frame: frame)
        let first = try #require(flight.latestLaunch(for: "/pack/a.tgs"))
        flight.launch(path: "/pack/a.tgs", frame: frame.offsetBy(dx: 80, dy: 0))
        flight.cancel(first)
        #expect(flight.takeOrigin(named: "a.tgs")?.frame.minX == 92)
    }

    @Test func aColdAnimationHasAPosterBeforeTheRowAppears() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).tgs")
        defer { try? FileManager.default.removeItem(at: file) }
        try LottieStickerTests.redSquare.write(to: file)
        await LottieSticker.prepareForChat(file.path)
        #expect(LottieSticker.poster(file.path) != nil)
    }

    @Test func sentStickerFliesAStandInWhileHidingTheRowAndResetRestoresIt() async throws {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = ChatHistoryViewController()
        window.rootViewController = controller
        window.isHidden = false
        defer {
            controller.actions.stickerFlight.reset()
            window.isHidden = true
        }
        window.layoutIfNeeded()
        controller.setInsets(top: 80, bottom: 350)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: file) }
        let size = CGSize(width: 80, height: 40)
        try UIGraphicsImageRenderer(size: size).pngData { ctx in
            UIColor.orange.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }.write(to: file)
        _ = await BubbleImageCache.load(file.path, isVideo: false)
        let messages = try [1, 2].map { id in
            let json = """
                {"id":\(id),"chatId":10,"fromId":1,"text":"","state":26,"timestamp":1,"sortTimestamp":1,"receivedTimestamp":1,
                 "sender":{"id":1,"displayName":"Test","address":"u@example.org","color":"#876492"},
                 "file":"\(file.path)","fileName":"\(file.lastPathComponent)","viewType":"Sticker","dimensionsWidth":80,
                 "dimensionsHeight":40,"isInfo":false,"systemMessageType":"Unknown"}
                """
            return try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        }
        controller.apply(HistoryItem.build([messages[0]], isGroup: false), jumpTarget: .constant(nil))
        window.layoutIfNeeded()
        let beforeSubviews = window.subviews.count
        controller.actions.stickerFlight.launch(path: file.path, frame: CGRect(x: 12, y: 680, width: 60, height: 60))
        controller.apply(HistoryItem.build(messages, isGroup: false), jumpTarget: .constant(nil))
        let list = try #require(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        let cell = try #require(list.visibleCells.compactMap { $0 as? HistoryMessageCell }.first { $0.message?.id == 2 })
        let cellKeys = try #require(cell.layer.animationKeys())
        #expect(cellKeys.contains("sticker.hidden"))
        #expect(!cellKeys.contains { $0.hasSuffix(".scale") })
        #expect(cell.entrance.metaHidden)
        #expect(window.subviews.count == beforeSubviews + 1)
        let standIn = try #require(window.subviews.last)
        let standInScale = try #require((standIn.layer.animation(forKey: "scale") as? CABasicAnimation)?.fromValue as? CGFloat)
        #expect(abs(standInScale - 60 / MediaSizing.stickerMaxSide) < 0.001)
        #expect(standIn.layer.animation(forKey: "fade") == nil)
        #expect(standIn.layer.animation(forKey: "scale")?.isRemovedOnCompletion == false)
        #expect(standIn.layer.animation(forKey: "scale")?.fillMode == .both)

        // Re-binding the flight to another cell restores the old cell so reuse cannot leave it hidden.
        let replacement = HistoryMessageCell()
        controller.actions.stickerFlight.configure(replacement, id: try #require(cell.item?.id))
        #expect(cell.layer.animation(forKey: "sticker.hidden") == nil)
        #expect(!cell.entrance.metaHidden)
        #expect(replacement.layer.animation(forKey: "sticker.hidden") != nil)
        #expect(replacement.entrance.metaHidden)

        // Configuring a cell for an unrelated row clears both the held opacity animation and metaHidden.
        let other = HistoryMessageCell()
        other.entrance.metaHidden = true
        controller.actions.stickerFlight.configure(other, id: "other-row")
        #expect(other.layer.animation(forKey: "sticker.hidden") == nil)
        #expect(!other.entrance.metaHidden)

        controller.actions.stickerFlight.reset()
        #expect(window.subviews.count == beforeSubviews)
        #expect(replacement.layer.animation(forKey: "sticker.hidden") == nil)
        #expect(!replacement.entrance.metaHidden)
    }

    @Test func incomingStickerInMixedBatchUsesIncomingSpringInsteadOfComposerFlight() async throws {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = ChatHistoryViewController()
        window.rootViewController = controller
        window.isHidden = false
        defer {
            controller.actions.stickerFlight.reset()
            window.isHidden = true
        }
        window.layoutIfNeeded()
        controller.setInsets(top: 80, bottom: 350)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80)).pngData { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
        }.write(to: file)
        _ = await BubbleImageCache.load(file.path, isVideo: false)
        func decode(_ id: Int, fromId: Int) throws -> ChatMessage {
            let json = """
                {"id":\(id),"chatId":10,"fromId":\(fromId),"text":"","state":26,"timestamp":\(id),"sortTimestamp":\(id),
                 "receivedTimestamp":\(id),
                 "sender":{"id":\(fromId),"displayName":"Test","address":"u\(fromId)@example.org","color":"#876492"},
                 "file":"\(file.path)","fileName":"\(file.lastPathComponent)","viewType":"Sticker","dimensionsWidth":80,
                 "dimensionsHeight":80,"isInfo":false,"systemMessageType":"Unknown"}
                """
            return try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        }
        let initial = try decode(1, fromId: 1)
        let outgoing = try decode(2, fromId: 1)
        let incoming = try decode(3, fromId: 2)
        controller.apply(HistoryItem.build([initial], isGroup: false), jumpTarget: .constant(nil))
        window.layoutIfNeeded()
        controller.apply(HistoryItem.build([initial, outgoing, incoming], isGroup: false), jumpTarget: .constant(nil))
        let list = try #require(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        let incomingCell = try #require(list.visibleCells.compactMap { $0 as? HistoryMessageCell }.first { $0.message?.id == 3 })
        let keys = try #require(incomingCell.layer.animationKeys())
        #expect(keys.contains { $0.hasSuffix(".alpha") })
        #expect(!keys.contains { $0.hasSuffix(".x") })
        #expect(!keys.contains("sticker.hidden"))
        #expect(!incomingCell.entrance.metaHidden)
    }

    @Test(arguments: [(1, 94.0), (2, 78.0), (3, 64.0)])
    func standaloneEmojiSize(count: Int, size: CGFloat) {
        #expect(DiguesTypography.standaloneEmoji(count: count) == Font.system(size: size))
    }

    @Test func cacheAliasingBridgesLibraryPathToSentBlobPath() async throws {
        let dir = FileManager.default.temporaryDirectory
        let sourceTgs = dir.appendingPathComponent("\(UUID()).tgs")
        let destTgs = dir.appendingPathComponent("\(UUID()).tgs")
        defer {
            try? FileManager.default.removeItem(at: sourceTgs)
            try? FileManager.default.removeItem(at: destTgs)
        }
        try LottieStickerTests.redSquare.write(to: sourceTgs)
        await LottieSticker.prepareForChat(sourceTgs.path)
        #expect(LottieSticker.cached(destTgs.path) == nil)
        #expect(LottieSticker.poster(destTgs.path) == nil)

        LottieSticker.alias(from: sourceTgs.path, to: destTgs.path)
        LottieSticker.aliasPoster(from: sourceTgs.path, to: destTgs.path)
        #expect(LottieSticker.cached(destTgs.path) != nil)
        #expect(LottieSticker.poster(destTgs.path) != nil)

        let sourcePng = dir.appendingPathComponent("\(UUID()).png")
        let destPng = dir.appendingPathComponent("\(UUID()).png")
        defer {
            try? FileManager.default.removeItem(at: sourcePng)
            try? FileManager.default.removeItem(at: destPng)
        }
        try UIGraphicsImageRenderer(size: CGSize(width: 100, height: 50)).pngData { ctx in
            UIColor.systemGreen.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 50))
        }.write(to: sourcePng)
        _ = await BubbleImageCache.load(sourcePng.path, isVideo: false)
        #expect(BubbleImageCache.cached(destPng.path) == nil)
        BubbleImageCache.alias(from: sourcePng.path, to: destPng.path)
        let aliased = try #require(BubbleImageCache.cached(destPng.path))
        #expect(aliased.file == destPng.path)
    }

    @Test func sentStickerInReusedCellLandsAtStickerBubbleFrameNotPreviousRow() async throws {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = ChatHistoryViewController()
        window.rootViewController = controller
        window.isHidden = false
        defer {
            controller.actions.stickerFlight.reset()
            window.isHidden = true
        }
        window.layoutIfNeeded()
        controller.setInsets(top: 80, bottom: 350)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80)).pngData { ctx in
            UIColor.systemYellow.setFill()
            ctx.fill(CGRect(origin: .zero, size: CGSize(width: 80, height: 80)))
        }.write(to: file)
        _ = await BubbleImageCache.load(file.path, isVideo: false)

        let longText = String(repeating: "A long outgoing message that fills a tall wide bubble. ", count: 10)
        func makeText(_ id: Int) throws -> ChatMessage {
            let json = """
                {"id":\(id),"chatId":10,"fromId":1,"text":"\(longText)","state":26,"timestamp":\(id),
                 "sortTimestamp":\(id),"receivedTimestamp":\(id),
                 "sender":{"id":1,"displayName":"Test","address":"u@example.org","color":"#876492"},
                 "viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}
                """
            return try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        }
        func makeSticker(_ id: Int) throws -> ChatMessage {
            let json = """
                {"id":\(id),"chatId":10,"fromId":1,"text":"","state":26,"timestamp":\(id),"sortTimestamp":\(id),
                 "receivedTimestamp":\(id),
                 "sender":{"id":1,"displayName":"Test","address":"u@example.org","color":"#876492"},
                 "file":"\(file.path)","fileName":"\(file.lastPathComponent)","viewType":"Sticker","dimensionsWidth":80,
                 "dimensionsHeight":80,"isInfo":false,"systemMessageType":"Unknown"}
                """
            return try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        }

        // Fill past the 420pt topOverscan so the oldest tall text cells leave the viewport and enter the reuse pool.
        let initialTexts = try (1...6).map(makeText)
        controller.apply(HistoryItem.build(initialTexts, isGroup: false), jumpTarget: .constant(nil))
        window.layoutIfNeeded()
        let list = try #require(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        let seenTextCells = Set(list.visibleCells.map(ObjectIdentifier.init))

        let extraTexts = try (7...10).map(makeText)
        controller.apply(HistoryItem.build(initialTexts + extraTexts, isGroup: false), jumpTarget: .constant(nil))
        window.layoutIfNeeded()

        let sticker = try makeSticker(11)
        let beforeSubviews = window.subviews.count
        controller.actions.stickerFlight.launch(path: file.path, frame: CGRect(x: 12, y: 680, width: 60, height: 60))
        controller.apply(HistoryItem.build(initialTexts + extraTexts + [sticker], isGroup: false), jumpTarget: .constant(nil))

        let cell = try #require(list.visibleCells.compactMap { $0 as? HistoryMessageCell }.first { $0.message?.id == 11 })
        #expect(seenTextCells.contains(ObjectIdentifier(cell)))
        #expect(window.subviews.count == beforeSubviews + 1)
        let standIn = try #require(window.subviews.last)
        let standInTarget = standIn.frame

        window.layoutIfNeeded()
        cell.contentView.layoutIfNeeded()
        let settledBubble = try #require(cell.bubbleFrame)
        let settledInWindow = cell.contentView.convert(settledBubble, to: window)
        let fallback = try #require(
            StickerFlight.fallbackStickerFrame(
                for: cell, expectedSize: CGSize(width: MediaSizing.stickerMaxSide, height: MediaSizing.stickerMaxSide)))
        #expect(abs(fallback.minX - settledBubble.minX) < 0.5)
        #expect(abs(fallback.minY - settledBubble.minY) < 0.5)
        #expect(abs(fallback.width - settledBubble.width) < 0.5)
        #expect(abs(fallback.height - settledBubble.height) < 0.5)
        #expect(abs(standInTarget.width - MediaSizing.stickerMaxSide) < 1)
        #expect(abs(standInTarget.height - MediaSizing.stickerMaxSide) < 1)
        #expect(abs(standInTarget.minX - settledInWindow.minX) < 1)
        #expect(abs(standInTarget.minY - settledInWindow.minY) < 1)
    }

    @Test func snapshotFlightUsesAdditiveCurvesGlidesWithCopyAndSupportsLeadingEdgeRTL() async throws {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80)).pngData { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(origin: .zero, size: CGSize(width: 80, height: 80)))
        }.write(to: file)
        _ = await BubbleImageCache.load(file.path, isVideo: false)

        let json = """
            {"id":20,"chatId":10,"fromId":1,"text":"","state":26,"timestamp":1,"sortTimestamp":1,"receivedTimestamp":1,
             "sender":{"id":1,"displayName":"Test","address":"u@example.org","color":"#876492"},
             "file":"\(file.path)","fileName":"\(file.lastPathComponent)","viewType":"Sticker","dimensionsWidth":80,
             "dimensionsHeight":80,"isInfo":false,"systemMessageType":"Unknown"}
            """
        let message = try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        let cell = HistoryMessageCell(frame: CGRect(x: 0, y: 200, width: 402, height: 200))
        cell.item = HistoryItem.build([message], isGroup: false).first { $0.messageIds.contains(20) }
        host.view.addSubview(cell)
        window.layoutIfNeeded()

        let flight = StickerFlight()
        defer { flight.reset() }

        // Rejected flight (cell too small for the sticker) must still consume its origin so a later send does not inherit it.
        let tinyCell = HistoryMessageCell(frame: CGRect(x: 0, y: 200, width: 100, height: 100))
        tinyCell.item = cell.item
        host.view.addSubview(tinyCell)
        window.layoutIfNeeded()
        flight.launch(path: file.path, frame: CGRect(x: 10, y: 600, width: 60, height: 60))
        #expect(!flight.fly(cell: tinyCell, frame: CGRect(x: 0, y: 0, width: 300, height: 260)))
        #expect(flight.takeOrigin(named: file.lastPathComponent) == nil)

        // Unlaid-out 20x20 marker placeholder (iOS 26 UIViewRepresentable initial frame) falls back to the real 184x184 slot.
        let placeholderBefore = window.subviews.count
        flight.launch(path: file.path, frame: CGRect(x: 10, y: 600, width: 60, height: 60))
        #expect(flight.fly(cell: cell, frame: CGRect(x: 191, y: 0, width: 20, height: 20)))
        #expect(window.subviews.count == placeholderBefore + 1)
        let recoveredStandIn = try #require(window.subviews.last)
        #expect(abs(recoveredStandIn.frame.width - MediaSizing.stickerMaxSide) < 1)
        #expect(abs(recoveredStandIn.frame.height - MediaSizing.stickerMaxSide) < 1)
        #expect(abs(recoveredStandIn.frame.maxX - (402 - 16)) < 1)
        flight.reset()

        // RTL outgoing sticker sits on the leading (left) half: maxX <= bounds.midX must still fly.
        let rtlBubble = CGRect(x: 16, y: 8, width: 184, height: 184)
        let snap = UIImageView(frame: CGRect(x: 0, y: 0, width: 60, height: 60))
        let beforeSubviews = window.subviews.count
        flight.launch(path: file.path, frame: CGRect(x: 320, y: 680, width: 60, height: 60), snapshot: snap)
        #expect(flight.fly(cell: cell, frame: rtlBubble))
        #expect(window.subviews.count == beforeSubviews + 2)

        let copy = window.subviews[beforeSubviews]
        #expect(window.subviews[beforeSubviews + 1] === snap)
        #expect(copy.layer.animation(forKey: "alpha") == nil)
        let snapY = try #require(snap.layer.animation(forKey: "y") as? CABasicAnimation)
        #expect(snapY.isAdditive)
        #expect(abs(snap.center.y - copy.center.y) < 0.5)

        let yBeforeGlide = snap.center.y
        flight.glide(by: 40, remaining: 0.2)
        #expect(abs(snap.center.y - (yBeforeGlide - 40)) < 0.5)
        #expect(abs(copy.center.y - snap.center.y) < 0.5)
    }

    @Test func heldOriginPinsSnapshotUntilFlightOrCancel() async throws {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80)).pngData { ctx in
            UIColor.systemPink.setFill()
            ctx.fill(CGRect(origin: .zero, size: CGSize(width: 80, height: 80)))
        }.write(to: file)
        _ = await BubbleImageCache.load(file.path, isVideo: false)

        let json = """
            {"id":21,"chatId":10,"fromId":1,"text":"","state":26,"timestamp":1,"sortTimestamp":1,"receivedTimestamp":1,
             "sender":{"id":1,"displayName":"Test","address":"u@example.org","color":"#876492"},
             "file":"\(file.path)","fileName":"\(file.lastPathComponent)","viewType":"Sticker","dimensionsWidth":80,
             "dimensionsHeight":80,"isInfo":false,"systemMessageType":"Unknown"}
            """
        let message = try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))
        let cell = HistoryMessageCell(frame: CGRect(x: 0, y: 200, width: 402, height: 200))
        cell.item = HistoryItem.build([message], isGroup: false).first { $0.messageIds.contains(21) }
        host.view.addSubview(cell)
        let sourceCell = StickerGridCellView(frame: CGRect(x: 12, y: 460, width: 70, height: 70))
        host.view.addSubview(sourceCell)
        window.layoutIfNeeded()

        let flight = StickerFlight()
        defer { flight.reset() }

        // Cancel cleans up the held snapshot and restores the source cell.
        let cancelledSnap = UIImageView(frame: CGRect(x: 0, y: 0, width: 60, height: 60))
        flight.launch(
            path: file.path, frame: CGRect(x: 16, y: 465, width: 60, height: 60),
            sourceView: sourceCell, snapshot: cancelledSnap, holdInWindow: window)
        #expect(cancelledSnap.superview === window)
        #expect(sourceCell.mediaContainer.isHidden)
        let cancelledId = try #require(flight.latestLaunch(for: file.path))
        flight.cancel(cancelledId)
        #expect(cancelledSnap.superview == nil)
        #expect(!sourceCell.mediaContainer.isHidden)

        // Successful flight hands off the held snapshot in place with the stand-in inserted beneath it.
        let heldSnap = UIImageView(frame: CGRect(x: 0, y: 0, width: 60, height: 60))
        let beforeSubviews = window.subviews.count
        flight.launch(
            path: file.path, frame: CGRect(x: 16, y: 465, width: 60, height: 60),
            sourceView: sourceCell, snapshot: heldSnap, holdInWindow: window)
        #expect(window.subviews.count == beforeSubviews + 1)
        #expect(heldSnap.superview === window)

        #expect(flight.fly(cell: cell, frame: CGRect(x: 202, y: 8, width: 184, height: 184)))
        #expect(window.subviews.count == beforeSubviews + 2)
        #expect(window.subviews[beforeSubviews + 1] === heldSnap)
        #expect(sourceCell.mediaContainer.layer.animation(forKey: "sticker.popBack.scale") == nil)
    }
}
