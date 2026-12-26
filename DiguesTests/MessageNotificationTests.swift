import Chatmail
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import UserNotifications

@testable import Digues

struct MessageNotificationTests {
    private let info = MessageNotificationInfo(chatName: "Team", summaryPrefix: "Anna", summaryText: "**hi**")

    @MainActor @Test(arguments: ["IncomingMsg", "IncomingWebxdcNotify"])
    func withoutPermissionNoLocalBannerIsQueued(_ kind: String) throws {
        let model = AppModel()
        let json = #"{"contextId":1,"event":{"kind":"\#(kind)","chatId":10,"msgId":99,"text":"Hello"}}"#
        let event = try JSONDecoder().decode(CoreEvent.self, from: Data(json.utf8))
        model.notificationsAuthorized = false
        model.notifyIfInactive(event)
        #expect(model.pendingNotifications.isEmpty)
        #expect(model.notificationQueue == nil)
    }

    @Test func aPreviewNamesTheChatSenderAndProfile() {
        let content = MessageNotification.content(info, accountId: 2, chatId: 10, msgId: 99, profile: "Work", preview: true)
        #expect(content.title == "Team → Work")
        #expect(content.subtitle == "Anna")
        #expect(content.body == "hi")
        #expect(content.threadIdentifier == "2-10")
    }

    @Test func withoutAPreviewTheBannerNamesNoOne() {
        let content = MessageNotification.content(info, accountId: 2, chatId: 10, msgId: 99, profile: "Work", preview: false)
        #expect(content.title.isEmpty)
        #expect(content.subtitle.isEmpty)
        #expect(content.body == String(localized: "New message"))
        #expect(content.threadIdentifier == "2-10")
    }

    /// The extension starts in the system language; its texts must follow the language the app recorded.
    @Test func theExtensionUsesTheAppsLanguage() throws {
        let suite = "MessageNotificationTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(MessageNotification.bundle(in: defaults) == .main)
        defaults.set("ca", forKey: "appLanguage")
        #expect(MessageNotification.bundle(in: defaults).bundlePath.hasSuffix("ca.lproj"))
        #expect(
            String(localized: "Checked for new messages", bundle: MessageNotification.bundle(in: defaults))
                == "S'ha comprovat si hi ha missatges nous")
    }

    /// The extension's banner keeps the push's identifier; withdrawing a deleted message must still find it.
    @Test(arguments: [("2-99", true), ("new-message", true), ("2-99", false)])
    func theMessageOfABannerIsFound(identifier: String, carriesUserInfo: Bool) {
        let content =
            carriesUserInfo
            ? MessageNotification.content(info, accountId: 2, chatId: 10, msgId: 99, profile: nil, preview: true)
            : UNMutableNotificationContent()
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        let message = MessageNotification.message(of: request)
        #expect(message?.accountId == 2)
        #expect(message?.msgId == 99)
    }

    @Test func aReplyBannerIsNoMessage() {
        let content = UNMutableNotificationContent()
        content.userInfo = ["accountId": 2, "chatId": 10]
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        #expect(MessageNotification.message(of: request) == nil)
    }

    /// Two pushes that ask at once used to leave the first one waiting until iOS killed the extension.
    @MainActor @Test(.timeLimit(.minutes(1))) func pushesThatAskTheAppAtOnceBothGetTheAnswer() async {
        async let first = ShareHandoff.appIsSending()
        async let second = ShareHandoff.appIsSending()
        let answers = await [first, second]
        #expect(answers[0] == answers[1])
    }

    @Test func onlyOneHolderRunsCoreNetwork() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "core-io-\(UUID()).lock")
        defer { try? FileManager.default.removeItem(at: file) }
        let first = try #require(await CoreIOLock.acquire(within: .zero, file: file))
        #expect(await CoreIOLock.acquire(within: .milliseconds(300), file: file) == nil)
        CoreIOLock.release(first)
        let second = try #require(await CoreIOLock.acquire(within: .zero, file: file))
        CoreIOLock.release(second)
    }

    /// The extension's choice of banners: no muted chat, nothing read elsewhere, the newest few, only the newest rings.
    @Test func aFetchShowsTheNewestUnreadMessagesOfChatsThatNotify() async {
        let core = FakeChatCore()
        core.setMuted(11)
        core.setFresh(12, 0)
        let messages =
            (1...7).map { IncomingMessage(accountId: 1, chatId: 10, msgId: $0) }
            + [IncomingMessage(accountId: 1, chatId: 11, msgId: 8), IncomingMessage(accountId: 1, chatId: 12, msgId: 9)]
        let banners = await MessageNotification.banners(for: messages, client: core, preview: true, sound: true)
        #expect(banners.map(\.id) == ["1-3", "1-4", "1-5", "1-6", "1-7"])
        #expect(banners.map { $0.content.sound != nil } == [false, false, false, false, true])
        #expect(banners.last?.content.subtitle == "Anna")
        #expect(banners.last?.content.body == "m7")
    }

    /// A chat read on another device after its banner showed loses its banners at the next push.
    @Test func bannersOfChatsReadElsewhereGo() async {
        let core = FakeChatCore()
        core.setFresh(12, 0)
        func request(_ id: String, chatId: Int?, msgId: Int? = 1) -> UNNotificationRequest {
            let content = UNMutableNotificationContent()
            if let chatId { content.userInfo = ["accountId": 1, "chatId": chatId] }
            if let msgId, chatId != nil { content.userInfo["msgId"] = msgId }
            return UNNotificationRequest(identifier: id, content: content, trigger: nil)
        }
        // "r" is a failed reply's banner: the only copy of what was typed, so it stays.
        let requests = [
            request("a", chatId: 10), request("b", chatId: 12), request("c", chatId: 12), request("q", chatId: nil),
            request("r", chatId: 12, msgId: nil),
        ]
        #expect(await MessageNotification.readElsewhere(requests, client: core) == ["b", "c"])
    }

    /// Reading a chat clears its banners but keeps a failed reply's; removing the profile clears everything.
    @Test(arguments: [(Int?.some(12), ["1-5"]), (nil, ["1-5", "reply", "1-9"])])
    func clearingAChatKeepsItsFailedReply(chatId: Int?, cleared: [String]) {
        func request(_ id: String, thread: String, msgId: Int?) -> UNNotificationRequest {
            let content = UNMutableNotificationContent()
            content.threadIdentifier = thread
            content.userInfo = ["accountId": 1, "chatId": 12]
            if let msgId { content.userInfo["msgId"] = msgId }
            return UNNotificationRequest(identifier: id, content: content, trigger: nil)
        }
        let requests = [
            request("1-5", thread: "1-12", msgId: 5), request("reply", thread: "1-12", msgId: nil),
            request("1-9", thread: "1-13", msgId: 9), request("2-1", thread: "2-12", msgId: 1),
        ]
        #expect(MessageNotification.clearable(requests, accountId: 1, chatId: chatId) == cleared)
    }

    @Test(arguments: [true, false])
    func aRingingCallShowsAsACallOfItsChat(sound: Bool) async throws {
        let core = FakeChatCore()
        let messages = [
            IncomingMessage(accountId: 1, chatId: 12, msgId: 3, isCall: true),
            IncomingMessage(accountId: 1, chatId: 10, msgId: 4),
        ]
        let banners = await MessageNotification.banners(for: messages, client: core, preview: true, sound: sound)
        let call = try #require(banners.first)
        #expect(call.content.title == "Chat 12")
        #expect(call.content.body == String(localized: "Incoming call"))
        #expect(call.content.threadIdentifier == "1-12")
        #expect(call.content.userInfo["chatId"] as? Int == 12)
        #expect((call.content.sound != nil) == sound)
    }

    /// A silent chat still shows its banner without sound; an older normal chat and calls in the same fetch still ring.
    @Test func silentChatsShowBannersWithoutSoundWhileNormalChatsAndCallsStillRing() async throws {
        let suite = "SilentBannerTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        NotificationPreferences.setSilent(true, accountId: 1, chatId: 20, in: defaults)

        let core = FakeChatCore()
        let messages = [
            IncomingMessage(accountId: 1, chatId: 10, msgId: 1),
            IncomingMessage(accountId: 1, chatId: 20, msgId: 2),
            IncomingMessage(accountId: 1, chatId: 20, msgId: 3, isCall: true),
        ]
        let banners = await MessageNotification.banners(
            for: messages, client: core, preview: true, sound: true, defaults: defaults)
        #expect(banners.map(\.id) == ["1-1", "1-2", "1-3"])
        #expect(banners.map { $0.content.sound != nil } == [true, false, true])
    }

    @Test func anAvatarIsDownsampledForTheBanner() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "avatar-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: file) }
        let context = try #require(
            CGContext(
                data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))

        let data = try #require(await MessageNotification.imageData(atPath: file.path))
        let small = try #require(
            CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        #expect(max(small.width, small.height) == 240)
        #expect(await MessageNotification.imageData(atPath: file.path + "-missing") == nil)
    }

    @Test func webxdcNotifyRespectsPreviewAndCarriesTargetInfo() {
        let shown = MessageNotification.webxdcNotify(
            appName: "Checklist", chatName: "Team", text: "Added bread", accountId: 2, chatId: 10, msgId: 99,
            webxdcMsgId: 42, href: "#item-42", profile: "Work", preview: true)
        #expect(shown.title == "Team → Work")
        #expect(shown.subtitle.isEmpty)
        #expect(shown.body == "Checklist: Added bread")
        #expect(shown.threadIdentifier == "2-10")
        #expect(shown.userInfo["webxdcMsgId"] as? Int == 42)
        #expect(shown.userInfo["href"] as? String == "#item-42")
        #expect(shown.userInfo["isWebxdcNotify"] as? Bool == true)

        let hidden = MessageNotification.webxdcNotify(
            appName: "Checklist", chatName: "Team", text: "Added bread", accountId: 2, chatId: 10, msgId: 99,
            webxdcMsgId: 42, href: "#item-42", profile: "Work", preview: false)
        #expect(hidden.title.isEmpty)
        #expect(hidden.subtitle.isEmpty)
        #expect(hidden.body == String(localized: "New message"))
        #expect(hidden.userInfo["webxdcMsgId"] as? Int == 42)
        #expect(hidden.userInfo["href"] as? String == "#item-42")
    }

    @Test func webxdcNotifyBannerShowsEvenWhenChatHasNoFreshMessagesAndSurvivesReadElsewhere() async throws {
        let core = FakeChatCore()
        core.setMuted(11)
        core.setFresh(11, 0)
        let messages = [
            IncomingMessage(accountId: 1, chatId: 11, msgId: 42, webxdcText: "Updated item", webxdcHref: "#item-1")
        ]
        let banners = await MessageNotification.banners(for: messages, client: core, preview: true, sound: true)
        let banner = try #require(banners.first)
        #expect(banner.id == "1-42-webxdc")
        #expect(banner.content.userInfo["href"] as? String == "#item-1")
        #expect(banner.content.userInfo["webxdcMsgId"] as? Int == 42)

        let request = UNNotificationRequest(identifier: banner.id, content: banner.content, trigger: nil)
        #expect(await MessageNotification.readElsewhere([request], client: core).isEmpty)
        #expect(MessageNotification.clearable([request], accountId: 1, chatId: 11) == ["1-42-webxdc"])
    }

    /// `parentId` is only followed for `WebxdcInfoMessage`, never for a regular `Webxdc` message whose `parentId` points to an earlier chat message.
    @Test func webxdcNotifyFollowsParentIdOnlyForWebxdcInfoMessages() async throws {
        let core = WebxdcNotifyStubCore()
        let messages = [
            IncomingMessage(accountId: 1, chatId: 10, msgId: 42, webxdcText: "Summary update", webxdcHref: "#summary"),
            IncomingMessage(accountId: 1, chatId: 10, msgId: 50, webxdcText: "Added item", webxdcHref: "#item-1"),
        ]
        let banners = await MessageNotification.banners(for: messages, client: core, preview: true, sound: false)
        #expect(banners.count == 2)
        #expect(banners[0].content.userInfo["webxdcMsgId"] as? Int == 42)
        #expect(banners[0].content.body == "Checklist: Summary update")
        #expect(banners[1].content.userInfo["webxdcMsgId"] as? Int == 42)
        #expect(banners[1].content.body == "Checklist: Added item")
    }

    @Test(arguments: [
        ("Digues", nil as String?, "Digues", "Digues"),
        ("Digues", "Work", "Digues → Work", "Digues"),
        ("مجموعة", "Work", "مجموعة ← Work", "مجموعة"),
        ("123", "עבודה", "123 ← עבודה", "123"),
        ("", "Work", "", ""),
    ])
    func notificationNamesFormatProfileAndKeepDonationClean(
        chat: String, profile: String?, expectedDisplayed: String, expectedDonated: String
    ) {
        let names = NotificationNames(title: chat, senderName: chat, recipientAccountName: profile)
        #expect(names.title == expectedDisplayed)
        #expect(names.displayedSenderName == expectedDisplayed)
        #expect(names.donatedSenderName == expectedDonated)
    }

    @Test(arguments: [nil as String?, "Work"])
    func groupIntentUsesMessageSenderAboveGroupNameWithSenderAvatar(profile: String?) async throws {
        let json =
            ##"{"id":10,"name":"Digues","color":"#876492","chatType":"Group","archived":false,"pinned":false,"isMuted":false,"isSelfTalk":false,"isDeviceChat":false,"isContactRequest":false,"freshMessageCounter":0,"contactIds":[],"canSend":true}"##
        let chat = try JSONDecoder().decode(ChatInfo.self, from: Data(json.utf8))
        let sender = NotificationSender(id: 42, name: "pancake", color: "#4CAF50", profileImage: nil)
        let content = MessageNotification.content(
            MessageNotificationInfo(chatName: "Digues", summaryPrefix: "pancake", summaryText: "per variar"),
            accountId: 2, chatId: 10, msgId: 99, profile: profile, preview: true)
        let avatar = try #require(await MessageNotification.avatarData(for: chat, sender: sender))
        let image = try #require(
            CGImageSourceCreateWithData(avatar as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        #expect(image.width == 240 && image.height == 240)

        let intents = MessageNotification.intents(
            for: content, accountId: 2, chat: chat, sender: sender, profile: profile, photo: avatar)
        #expect(intents.donated.sender?.displayName == "pancake")
        #expect(intents.donated.speakableGroupName?.spokenPhrase == "Digues")
        #expect(intents.displayed.sender?.displayName == "pancake")
        #expect(intents.displayed.speakableGroupName?.spokenPhrase == (profile.map { "Digues → \($0)" } ?? "Digues"))
        #expect(intents.displayed.recipients?.count == 2)
        #expect(intents.displayed.recipients?.contains { $0.personHandle?.value == "me-2" } == true)
        #expect(intents.displayed.sender?.image != nil)
        #expect(intents.displayed.content == nil)
        #expect(content.subtitle == "pancake")
        #expect(content.body == "per variar")
    }

    @Test(arguments: [nil as String?, "Work"])
    func singleChatIntentUsesChatAsSenderWithSingleRecipient(profile: String?) async throws {
        let json =
            ##"{"id":11,"name":"Anna","color":"#4CAF50","chatType":"Single","archived":false,"pinned":false,"isMuted":false,"isSelfTalk":false,"isDeviceChat":false,"isContactRequest":false,"freshMessageCounter":0,"contactIds":[],"canSend":true}"##
        let chat = try JSONDecoder().decode(ChatInfo.self, from: Data(json.utf8))
        let content = MessageNotification.content(
            MessageNotificationInfo(chatName: "Anna", summaryPrefix: nil, summaryText: "per variar"),
            accountId: 2, chatId: 11, msgId: 100, profile: profile, preview: true)
        let avatar = try #require(await MessageNotification.avatarData(for: chat))
        let intents = MessageNotification.intents(
            for: content, accountId: 2, chat: chat, sender: nil, profile: profile, photo: avatar)
        #expect(intents.donated.sender?.displayName == "Anna")
        #expect(intents.displayed.sender?.displayName == (profile.map { "Anna → \($0)" } ?? "Anna"))
        #expect(intents.displayed.speakableGroupName == nil)
        #expect(intents.displayed.recipients?.count == 1)
        #expect(intents.displayed.recipients?.first?.personHandle?.value == "me-2")
        #expect(intents.displayed.sender?.image != nil)
        #expect(content.subtitle.isEmpty)
        #expect(content.body == "per variar")
    }

    @Test func stickerNotificationSummaryReplacesRawLottieFilenameAndSkipsPlainText() async {
        let core = StickerNotifyStubCore()
        let lottie = MessageNotificationInfo(chatName: "Anna", summaryPrefix: nil, summaryText: "📎 Duck__😂__000.tgs")
        let resolved = await MessageNotification.resolvingSummary(lottie, accountId: 1, msgId: 77, client: core)
        #expect(resolved.summaryText == String(localized: "Sticker 😂"))
        #expect(core.getMessageCalls == 1)

        let plain = MessageNotificationInfo(chatName: "Anna", summaryPrefix: nil, summaryText: "hello")
        let untouched = await MessageNotification.resolvingSummary(plain, accountId: 1, msgId: 78, client: core)
        #expect(untouched.summaryText == "hello")
        #expect(core.getMessageCalls == 1)
    }

    @Test(arguments: [
        ("Single", false, false, true as Bool?, true),
        ("Group", false, false, nil as Bool?, true),
        ("Single", true, false, true as Bool?, false),
        ("Single", false, true, true as Bool?, false),
        ("InBroadcast", false, false, nil as Bool?, false),
        ("Group", false, false, false as Bool?, false),
    ])
    func allowsReplyMatchesWritablePlainChats(
        chatType: String, isContactRequest: Bool, isDeviceChat: Bool, canSend: Bool?, expected: Bool
    ) throws {
        let canSendField = canSend.map { ",\"canSend\":\($0)" } ?? ""
        let json =
            ##"{"id":10,"name":"Chat","color":"#876492","chatType":"\##(chatType)","archived":false,"pinned":false,"isMuted":false,"isSelfTalk":false,"isDeviceChat":\##(isDeviceChat),"isContactRequest":\##(isContactRequest)\##(canSendField)}"##
        let chat = try JSONDecoder().decode(ChatInfo.self, from: Data(json.utf8))
        #expect(MessageNotification.allowsReply(chat) == expected)
    }

    @Test func replyCategoryAttachesOnlyToReplyablePreviewMessageBanners() async {
        let withPreview = MessageNotification.content(
            info, accountId: 2, chatId: 10, msgId: 99, profile: nil, preview: true, allowsReply: true)
        let withoutPreview = MessageNotification.content(
            info, accountId: 2, chatId: 10, msgId: 99, profile: nil, preview: false, allowsReply: true)
        let readOnly = MessageNotification.content(
            info, accountId: 2, chatId: 10, msgId: 99, profile: nil, preview: true, allowsReply: false)
        #expect(withPreview.categoryIdentifier == MessageNotification.replyCategory)
        #expect(withoutPreview.categoryIdentifier.isEmpty)
        #expect(readOnly.categoryIdentifier.isEmpty)

        let core = ReplyStubCore()
        let messages = [
            IncomingMessage(accountId: 1, chatId: 10, msgId: 1),
            IncomingMessage(accountId: 1, chatId: 11, msgId: 2),
            IncomingMessage(accountId: 1, chatId: 10, msgId: 3, isCall: true),
            IncomingMessage(accountId: 1, chatId: 10, msgId: 4, webxdcText: "Updated"),
        ]
        let banners = await MessageNotification.banners(for: messages, client: core, preview: true, sound: false)
        #expect(banners.map(\.id) == ["1-1", "1-2", "1-3", "1-4-webxdc"])
        #expect(banners[0].content.categoryIdentifier == MessageNotification.replyCategory)
        #expect(banners[1].content.categoryIdentifier.isEmpty)
        #expect(banners[2].content.categoryIdentifier.isEmpty)
        #expect(banners[3].content.categoryIdentifier.isEmpty)
    }

    @MainActor @Test func notificationReplySendsAndMarksNoticedOnlyForValidWritableChats() async {
        let core = ReplyStubCore()
        let model = AppModel(client: core)
        let sentClient = await model.sendNotificationReply(accountId: 1, chatId: 10, text: "On my way")
        #expect(sentClient != nil)
        #expect(core.sentTexts == ["On my way"])
        #expect(core.noticedChats == [10])

        // Read-only channel: must not send or mark noticed.
        let readOnlyClient = await model.sendNotificationReply(accountId: 1, chatId: 11, text: "Ignored")
        #expect(readOnlyClient == nil)
        #expect(core.sentTexts == ["On my way"])
        #expect(core.noticedChats == [10])

        // Send failure: must not mark noticed.
        core.failSend = true
        let failedClient = await model.sendNotificationReply(accountId: 1, chatId: 10, text: "Fails")
        #expect(failedClient == nil)
        #expect(core.noticedChats == [10])
    }

    @MainActor @Test func backgroundDeliveryRunsIOOnlyWhenIdleAndUnlocked() async throws {
        let lockFile = FileManager.default.temporaryDirectory.appending(path: "reply-io-\(UUID()).lock")
        defer { try? FileManager.default.removeItem(at: lockFile) }

        let idleCore = ReplyStubCore()
        await AppModel.deliverInBackground(
            accountId: 1, client: idleCore, lockFile: lockFile, isIORunning: { false }, paused: { false })
        #expect(idleCore.ioCalls == ["start_io:1", "stop_io:1"])
        // Lock must be released after delivery.
        let reacquired = try #require(await CoreIOLock.acquire(within: .zero, file: lockFile))
        CoreIOLock.release(reacquired)

        let runningCore = ReplyStubCore()
        await AppModel.deliverInBackground(
            accountId: 1, client: runningCore, lockFile: lockFile, isIORunning: { true }, paused: { false })
        #expect(runningCore.ioCalls.isEmpty)

        let pausedCore = ReplyStubCore()
        await AppModel.deliverInBackground(
            accountId: 1, client: pausedCore, lockFile: lockFile, isIORunning: { false }, paused: { true })
        #expect(pausedCore.ioCalls.isEmpty)

        let busyCore = ReplyStubCore()
        let held = try #require(await CoreIOLock.acquire(within: .zero, file: lockFile))
        defer { CoreIOLock.release(held) }
        await AppModel.deliverInBackground(
            accountId: 1, client: busyCore, lockFile: lockFile, isIORunning: { false }, paused: { false },
            lockTimeout: .milliseconds(100))
        #expect(busyCore.ioCalls.isEmpty)
    }

    @MainActor @Test func backgroundDeliveryStopsIOOnCancellationAndSkipsStopOnForegroundHandoff() async throws {
        let lockFile = FileManager.default.temporaryDirectory.appending(path: "reply-cancel-\(UUID()).lock")
        defer { try? FileManager.default.removeItem(at: lockFile) }

        // Cancellation mid-poll: `stop_io` must still run even though the task is cancelled, and lock must be released.
        let cancelCore = ReplyStubCore()
        cancelCore.sendingFinished = false
        var cancelTask: Task<Void, Never>?
        cancelCore.onSendingCheck = { cancelTask?.cancel() }
        cancelTask = Task {
            await AppModel.deliverInBackground(
                accountId: 1, client: cancelCore, lockFile: lockFile, isIORunning: { false }, paused: { false })
        }
        await cancelTask?.value
        #expect(cancelCore.ioCalls == ["start_io:1", "stop_io:1"])
        let afterCancel = try #require(await CoreIOLock.acquire(within: .zero, file: lockFile))
        CoreIOLock.release(afterCancel)

        // Foreground handoff mid-poll: `stop_io` must be skipped so foreground keeps IO, and lock must be released.
        let handoffCore = ReplyStubCore()
        handoffCore.sendingFinished = false
        var foregroundRunning = false
        handoffCore.onSendingCheck = { foregroundRunning = true }
        await AppModel.deliverInBackground(
            accountId: 1, client: handoffCore, lockFile: lockFile, isIORunning: { foregroundRunning }, paused: { false })
        #expect(handoffCore.ioCalls == ["start_io:1"])
        let afterHandoff = try #require(await CoreIOLock.acquire(within: .zero, file: lockFile))
        CoreIOLock.release(afterHandoff)
    }

    @MainActor @Test func shareDeliveryStopsIOOnCancellationAndReleasesLock() async throws {
        let lockFile = FileManager.default.temporaryDirectory.appending(path: "share-cancel-\(UUID()).lock")
        defer { try? FileManager.default.removeItem(at: lockFile) }

        // Cancellation mid-poll: `stop_io_for_all_accounts` must still run uncancelled before releasing CoreIOLock.
        let cancelCore = ReplyStubCore()
        cancelCore.sendingFinished = false
        var cancelTask: Task<Bool, Never>?
        cancelCore.onSendingCheck = { cancelTask?.cancel() }
        cancelTask = Task {
            await ShareHandoff.deliver(
                cancelCore, accountId: 1, messageIds: [], lockFile: lockFile, appIsSending: { false }, onProgress: { _ in })
        }
        let deliveredOnCancel = await cancelTask?.value
        #expect(deliveredOnCancel == false)
        #expect(cancelCore.ioCalls == ["start_io_for_all_accounts", "stop_io_for_all_accounts"])
        let afterCancel = try #require(await CoreIOLock.acquire(within: .zero, file: lockFile))
        CoreIOLock.release(afterCancel)

        // Normal completion: starts IO, finishes, stops IO, and releases CoreIOLock.
        let okCore = ReplyStubCore()
        let delivered = await ShareHandoff.deliver(
            okCore, accountId: 1, messageIds: [], lockFile: lockFile, appIsSending: { false }, onProgress: { _ in })
        #expect(delivered == true)
        #expect(okCore.ioCalls == ["start_io_for_all_accounts", "stop_io_for_all_accounts"])
        let afterOk = try #require(await CoreIOLock.acquire(within: .zero, file: lockFile))
        CoreIOLock.release(afterOk)
    }
}

private final class ReplyStubCore: CoreClient, @unchecked Sendable {
    var failSend = false
    var sendingFinished = true
    var onSendingCheck: (@MainActor () -> Void)?
    var sentTexts: [String] = []
    var noticedChats: [Int] = []
    var ioCalls: [String] = []

    func request<R: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable], as: R.Type
    ) async throws -> R {
        try Task.checkCancellation()
        let json: String
        switch method {
        case "get_all_account_ids":
            json = "[1]"
        case "is_configured":
            json = "true"
        case "get_basic_chat_info":
            let id = params[1] as? Int ?? 0
            let type = id == 11 ? "InBroadcast" : "Single"
            json =
                ##"{"id":\##(id),"name":"Chat \##(id)","color":"#876492","chatType":"\##(type)","archived":false,"pinned":false,"isMuted":false,"isSelfTalk":false,"isDeviceChat":false,"isContactRequest":false}"##
        case "get_fresh_msg_cnt":
            json = "1"
        case "get_fresh_msgs":
            json = "[]"
        case "get_message_notification_info":
            json = ##"{"chatName":"Chat","summaryPrefix":"Anna","summaryText":"Hi"}"##
        case "get_message":
            let id = params[1] as? Int ?? 0
            json =
                ##"{"id":\##(id),"chatId":10,"fromId":2,"text":"Hi","state":20,"timestamp":1,"sortTimestamp":1,"receivedTimestamp":1,"sender":{"id":2,"displayName":"Anna","address":"a@example.org","color":"#112233"},"viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}"##
        case "send_msg":
            if failSend { throw CoreError.rpc(code: -1, message: "send failed") }
            if let data = params[2] as? MessageData, let text = data.text { sentTexts.append(text) }
            json = "42"
        case "marknoticed_chat":
            if let chatId = params[1] as? Int { noticedChats.append(chatId) }
            json = "null"
        case "get_draft":
            json = "null"
        case "misc_set_draft", "maybe_network":
            json = "null"
        case "start_io", "stop_io":
            ioCalls.append("\(method):\(params[0] as? Int ?? 0)")
            json = "null"
        case "start_io_for_all_accounts", "stop_io_for_all_accounts":
            ioCalls.append(method)
            json = "null"
        case "is_sending_finished":
            if let onSendingCheck { await MainActor.run { onSendingCheck() } }
            json = sendingFinished ? "true" : "false"
        default:
            throw CoreError.rpc(code: -32601, message: method)
        }
        return try JSONDecoder().decode(R.self, from: Data(json.utf8))
    }
}

private final class StickerNotifyStubCore: CoreClient, @unchecked Sendable {
    var getMessageCalls = 0

    func request<R: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable], as: R.Type
    ) async throws -> R {
        guard method == "get_message" else { throw CoreError.rpc(code: -32601, message: method) }
        getMessageCalls += 1
        let json =
            ##"{"id":77,"chatId":10,"fromId":2,"text":"","state":20,"timestamp":1,"sortTimestamp":1,"receivedTimestamp":1,"file":"/tmp/duck.tgs","fileName":"Duck__😂__000.tgs","fileBytes":4096,"sender":{"id":2,"displayName":"Anna","address":"a@example.org","color":"#112233"},"viewType":"File","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown"}"##
        return try JSONDecoder().decode(R.self, from: Data(json.utf8))
    }
}

private struct WebxdcNotifyStubCore: CoreClient {
    func request<R: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable], as: R.Type
    ) async throws -> R {
        let json: String
        switch method {
        case "get_all_account_ids":
            json = "[1]"
        case "get_basic_chat_info":
            json =
                ##"{"id":10,"name":"Team","color":"#876492","chatType":"Group","archived":false,"pinned":false,"isMuted":false,"isSelfTalk":false,"isDeviceChat":false,"isContactRequest":false,"freshMessageCounter":0,"contactIds":[],"canSend":true}"##
        case "get_message":
            let id = params[1] as? Int ?? 0
            if id == 42 {
                // Regular Webxdc message whose `parentId` points to an earlier message (10), NOT an info message.
                json =
                    ##"{"id":42,"chatId":10,"fromId":2,"text":"","state":20,"timestamp":1,"sortTimestamp":1,"receivedTimestamp":1,"sender":{"id":2,"displayName":"Anna","address":"a@example.org","color":"#112233"},"viewType":"Webxdc","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":false,"systemMessageType":"Unknown","parentId":10}"##
            } else {
                // WebxdcInfoMessage whose `parentId` points to the Webxdc app (42).
                json =
                    ##"{"id":50,"chatId":10,"fromId":2,"text":"Added item","state":20,"timestamp":2,"sortTimestamp":2,"receivedTimestamp":2,"sender":{"id":2,"displayName":"Anna","address":"a@example.org","color":"#112233"},"viewType":"Text","dimensionsWidth":0,"dimensionsHeight":0,"isInfo":true,"systemMessageType":"WebxdcInfoMessage","parentId":42}"##
            }
        case "get_webxdc_info":
            let id = params[1] as? Int ?? 0
            guard id == 42 else { throw CoreError.rpc(code: -1, message: "not webxdc") }
            json = #"{"name":"Checklist","icon":"icon.png","document":"","summary":"","internetAccess":false}"#
        default:
            throw CoreError.rpc(code: -32601, message: method)
        }
        return try JSONDecoder().decode(R.self, from: Data(json.utf8))
    }
}
