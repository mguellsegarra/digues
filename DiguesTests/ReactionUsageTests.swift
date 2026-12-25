import Chatmail
import Foundation
import Testing
import UIKit

@testable import Digues

struct ReactionUsageTests {
    private func makeMessage(id: Int = 1, viewType: String = "Text", reactionsJSON: String? = nil) throws -> ChatMessage {
        let reactionsField = reactionsJSON.map { ",\"reactions\":\($0)" } ?? ""
        let data = Data(
            #"""
            {"id":\#(id),"chatId":10,"fromId":12,"text":"Hello there","state":10,"timestamp":1,"sortTimestamp":1,
             "receivedTimestamp":1,"sender":{"id":12,"displayName":"Peer","address":"peer@example.org","color":"#876492"},
             "viewType":"\#(viewType)","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"\#(reactionsField)}
            """#.utf8)
        return try JSONDecoder().decode(ChatMessage.self, from: data)
    }

    @Test func mostUsedReactionsComeFirstThenTheDefaults() throws {
        let suite = "ReactionUsageTests-\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }

        #expect(ReactionUsage.top(store) == ReactionUsage.defaults)
        for emoji in ["🙏", "🔥", "🙏", "😂"] { ReactionUsage.noteUsed(emoji, store) }
        // Ties put the most recently sent first.
        #expect(ReactionUsage.top(store) == ["🙏", "😂", "🔥", "👍", "👎", "❤️", "🥰", "👏", "😁"])
    }

    @Test func quickReactionPreferencePersistsEmojiAcrossDisableAndReenable() throws {
        let suite = "QuickReactionPrefTests-\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }

        #expect(ReactionUsage.isQuickReactionEnabled(store))
        #expect(ReactionUsage.quickReactionEmoji(store) == "👍")
        #expect(ReactionUsage.quickReaction(store) == "👍")

        store.set("🔥", forKey: ReactionUsage.quickReactionKey)
        #expect(ReactionUsage.quickReaction(store) == "🔥")

        // Disabling returns nil while keeping the chosen emoji for when it's turned back on.
        store.set(false, forKey: ReactionUsage.quickReactionEnabledKey)
        #expect(!ReactionUsage.isQuickReactionEnabled(store))
        #expect(ReactionUsage.quickReaction(store) == nil)
        #expect(ReactionUsage.quickReactionEmoji(store) == "🔥")

        store.set(true, forKey: ReactionUsage.quickReactionEnabledKey)
        #expect(ReactionUsage.quickReaction(store) == "🔥")

        // An empty stored value falls back to the default thumbs-up.
        store.set("", forKey: ReactionUsage.quickReactionKey)
        #expect(ReactionUsage.quickReaction(store) == "👍")
    }

    @Test func chatStoreCanReactRespectsCanSendBroadcastsAndSpecialChats() throws {
        func makeChat(
            chatType: String = "Group", canSend: Bool = true, isDeviceChat: Bool = false, isContactRequest: Bool = false
        ) throws -> ChatInfo {
            let data = Data(
                #"""
                {"id":10,"name":"Test","color":"#876492","chatType":"\#(chatType)","canSend":\#(canSend),
                 "isContactRequest":\#(isContactRequest),"isDeviceChat":\#(isDeviceChat),"isSelfTalk":false,
                 "isMuted":false,"isProtected":false,"archived":false,"pinned":false,"freshMessageCounter":0,
                 "contactIds":[],"isEncrypted":true,"wasSeenRecently":false,"isUnpromoted":false,"ephemeralTimer":0}
                """#.utf8)
            return try JSONDecoder().decode(ChatInfo.self, from: data)
        }

        let leftGroup = try makeChat(chatType: "Group", canSend: false)
        #expect(!ChatStore.canReact(chat: leftGroup, messageId: 1, emoji: "👍"))
        #expect(!ChatStore.canReact(chat: leftGroup, messageId: 1, emoji: nil))

        let incomingChannel = try makeChat(chatType: "InBroadcast", canSend: false)
        #expect(ChatStore.canReact(chat: incomingChannel, messageId: 1, emoji: "👍"))
        #expect(!ChatStore.canReact(chat: incomingChannel, messageId: 1, emoji: "🔥"))
        #expect(ChatStore.canReact(chat: incomingChannel, messageId: 1, emoji: nil))

        let contactRequest = try makeChat(chatType: "Single", canSend: false, isContactRequest: true)
        #expect(!ChatStore.canReact(chat: contactRequest, messageId: 1, emoji: "👍"))

        let deviceChat = try makeChat(chatType: "Single", canSend: false, isDeviceChat: true)
        #expect(!ChatStore.canReact(chat: deviceChat, messageId: 1, emoji: "👍"))

        let activeGroup = try makeChat(chatType: "Group", canSend: true)
        #expect(ChatStore.canReact(chat: activeGroup, messageId: 1, emoji: "🔥"))
    }

    @Test func broadcastAllowedMatchesCoreChannelReactions() {
        for allowed in ["👍", "👎", "❤️", "😂", "🙁"] {
            #expect(ReactionUsage.isAllowedInBroadcast(allowed))
        }
        #expect(ReactionUsage.isAllowedInBroadcast(nil))
        #expect(!ReactionUsage.isAllowedInBroadcast("🔥"))
        #expect(!ReactionUsage.isAllowedInBroadcast("🎉"))
    }

    @Test func quickReactionToggleAddsAndRemovesConfiguredEmoji() throws {
        let plain = try makeMessage()
        #expect(ReactionUsage.quickReactionToggle(for: plain, quick: "👍") == "👍")
        #expect(ReactionUsage.quickReactionToggle(for: plain, quick: "🔥") == "🔥")

        let peerLiked = try makeMessage(
            reactionsJSON: #"{"reactions":[{"emoji":"👍","emojiFromSelf":false,"count":1,"isFromSelf":false}]}"#)
        #expect(ReactionUsage.quickReactionToggle(for: peerLiked, quick: "👍") == "👍")

        let ownLiked = try makeMessage(
            reactionsJSON: #"{"reactions":[{"emoji":"👍","emojiFromSelf":true,"count":1,"isFromSelf":true}]}"#)
        #expect(ReactionUsage.quickReactionToggle(for: ownLiked, quick: "👍") == nil)

        let ownVariant = try makeMessage(
            reactionsJSON: #"{"reactions":[{"emoji":"👍\uFE0F","emojiFromSelf":true,"count":1,"isFromSelf":true}]}"#)
        #expect(ReactionUsage.quickReactionToggle(for: ownVariant, quick: "👍") == nil)

        let ownOther = try makeMessage(
            reactionsJSON: #"{"reactions":[{"emoji":"🔥","emojiFromSelf":true,"count":1,"isFromSelf":true}]}"#)
        #expect(ReactionUsage.quickReactionToggle(for: ownOther, quick: "👍") == "👍")
        #expect(ReactionUsage.quickReactionToggle(for: ownOther, quick: "🔥") == nil)
    }

    @MainActor
    @Test func doubleTappingBubbleTogglesQuickReactionAndRespectsGuards() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let controller = ChatHistoryViewController()
        let actions = ChatActions()
        var recorded: [(Int, String?)] = []
        actions.react = { message, emoji in recorded.append((message.id, emoji)) }
        controller.actions = actions
        window.rootViewController = controller
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        window.isHidden = false
        defer { window.isHidden = true }

        controller.loadViewIfNeeded()
        controller.view.frame = window.bounds
        controller.setInsets(top: 80, bottom: 60)
        controller.view.layoutIfNeeded()
        let collectionView = try #require(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)

        let doubleTap = try #require(
            collectionView.gestureRecognizers?.compactMap { $0 as? UITapGestureRecognizer }.first {
                $0.numberOfTapsRequired == 2
            })
        #expect(!doubleTap.cancelsTouchesInView)

        let message = try makeMessage(id: 42)
        controller.apply(HistoryItem.build([message], isGroup: false), jumpTarget: .constant(nil))
        collectionView.layoutIfNeeded()
        let cell = try #require(
            collectionView.visibleCells.compactMap { $0 as? HistoryMessageCell }.first { $0.message?.id == 42 })
        for _ in 0..<20 where cell.bubbleFrame == nil {
            cell.layoutIfNeeded()
            cell.contentView.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(25))
        }
        let bubble = try #require(cell.bubbleFrame)
        let point = collectionView.convert(CGPoint(x: bubble.midX, y: bubble.midY), from: cell.contentView)

        // Custom quick reaction is sent; shouldReceive reflects enabled/disabled state without touching UserDefaults.
        controller.quickReactionProvider = { "🔥" }
        #expect(controller.shouldReceiveDoubleTap(at: point))
        controller.handleDoubleTap(at: point)
        #expect(recorded.count == 1)
        #expect(recorded[0].0 == 42)
        #expect(recorded[0].1 == "🔥")

        // Disabled quick reaction (nil) rejects the touch in shouldReceive and sends nothing.
        controller.quickReactionProvider = { nil }
        #expect(!controller.shouldReceiveDoubleTap(at: point))
        controller.handleDoubleTap(at: point)
        #expect(recorded.count == 1)
        controller.quickReactionProvider = { "🔥" }

        // A disallowed emoji in a channel (canReact == false) sends nothing.
        actions.canReact = { _, emoji in ReactionUsage.isAllowedInBroadcast(emoji) }
        controller.handleDoubleTap(at: point, quick: "🔥")
        #expect(recorded.count == 1)
        actions.canReact = { _, _ in true }

        // A recent tap on a reaction chip or media bubble suppresses double-tap quick reaction.
        actions.lastBubbleActionAt = CACurrentMediaTime()
        controller.handleDoubleTap(at: point, quick: "🔥")
        #expect(recorded.count == 1)
        actions.lastBubbleActionAt = 0

        // Selection mode suppresses double-tap quick reaction.
        controller.setSelection([42], animated: false)
        controller.handleDoubleTap(at: point, quick: "🔥")
        #expect(recorded.count == 1)
        controller.setSelection(nil, animated: false)

        // When the message already has our configured emoji, double-tapping removes it.
        let liked = try makeMessage(
            id: 42,
            reactionsJSON: #"{"reactions":[{"emoji":"🔥","emojiFromSelf":true,"count":1,"isFromSelf":true}]}"#)
        controller.apply(HistoryItem.build([liked], isGroup: false), jumpTarget: .constant(nil))
        collectionView.layoutIfNeeded()
        let updatedCell = try #require(
            collectionView.visibleCells.compactMap { $0 as? HistoryMessageCell }.first { $0.message?.id == 42 })
        updatedCell.layoutIfNeeded()
        updatedCell.contentView.layoutIfNeeded()
        let updatedBubble = try #require(updatedCell.bubbleFrame)
        let updatedPoint = collectionView.convert(
            CGPoint(x: updatedBubble.midX, y: updatedBubble.midY), from: updatedCell.contentView)
        controller.handleDoubleTap(at: updatedPoint, quick: "🔥")
        #expect(recorded.count == 2)
        #expect(recorded[1].0 == 42)
        #expect(recorded[1].1 == nil)

        // Double-tapping a call bubble does not react.
        let call = try makeMessage(id: 43, viewType: "Call")
        controller.apply(HistoryItem.build([call], isGroup: false), jumpTarget: .constant(nil))
        collectionView.layoutIfNeeded()
        let callCell = try #require(
            collectionView.visibleCells.compactMap { $0 as? HistoryMessageCell }.first { $0.message?.id == 43 })
        for _ in 0..<20 where callCell.bubbleFrame == nil {
            callCell.layoutIfNeeded()
            callCell.contentView.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(25))
        }
        let callBubble = try #require(callCell.bubbleFrame)
        let callPoint = collectionView.convert(
            CGPoint(x: callBubble.midX, y: callBubble.midY), from: callCell.contentView)
        controller.handleDoubleTap(at: callPoint, quick: "👍")
        #expect(recorded.count == 2)
    }

    @Test func settingsSearchFindsQuickReaction() {
        let items = SettingsSearchEngine.catalog(hasAvatar: false, canLinkDevice: true)
        let results = SettingsSearchEngine.search(items: items, query: "double tap")
        #expect(results.contains { $0.id == "stickers/quick-reaction" && $0.action == .quickReaction })
    }

    @Test(arguments: [("heart", "❤️"), ("thumbs up", "👍"), ("fir", "🔥"), ("love", "😘")])
    func emojiSearchFindsByNameAndMood(query: String, emoji: String) {
        #expect(EmojiCatalog.search(query).contains(emoji))
    }

    @Test func emojiSearchWithoutAMatchIsEmpty() {
        #expect(EmojiCatalog.search("qzx").isEmpty)
        #expect(EmojiCatalog.search("  ").isEmpty)
    }
}
