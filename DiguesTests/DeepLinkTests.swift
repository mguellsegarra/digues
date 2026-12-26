import Chatmail
import Foundation
import Testing

@testable import Digues

/// Hardening from deltachat-ios #3260/#3262: bad links are rejected before core, and chats open only in
/// the profile the link names when that profile and chat exist.
struct DeepLinkTests {
    private func link(_ string: String) -> DeepLink? { URL(string: string).flatMap(DeepLink.init) }

    @Test func acceptsDeltaChatLinks() {
        let invite = "https://i.delta.chat/#ABCDEF0123456789ABCDEF0123456789ABCDEF01&a=bob%40example.org&n=Bob&i=xyz&s=abc"
        #expect(link(invite) == .qr(invite))
        #expect(link("HTTPS://I.DELTA.CHAT/#ABC") == .qr("HTTPS://I.DELTA.CHAT/#ABC"))
        #expect(link("openpgp4fpr:ABCDEF#a=bob%40example.org") == .qr("openpgp4fpr:ABCDEF#a=bob%40example.org"))
        #expect(link("OPENPGP4FPR:ABCDEF#a=bob%40example.org") == .qr("OPENPGP4FPR:ABCDEF#a=bob%40example.org"))
        #expect(link("dcaccount:https://nine.testrun.org/new") == .qr("dcaccount:https://nine.testrun.org/new"))
        #expect(link("DCACCOUNT:https://nine.testrun.org/new") == .qr("DCACCOUNT:https://nine.testrun.org/new"))
        #expect(link("dclogin:bob@example.org?p=secret&v=1") == .qr("dclogin:bob@example.org?p=secret&v=1"))
        #expect(link("mailto:bob@example.org") == .qr("mailto:bob@example.org"))
        #expect(link("digues://chat?accountId=1&chatId=10") == .chat(accountId: 1, chatId: 10))
        #expect(
            link("digues://chat?chatId=4294967295&accountId=4294967295") == .chat(accountId: 4_294_967_295, chatId: 4_294_967_295)
        )
    }

    @Test func ourInviteLinksReachCoreOnItsHost() {
        let fragment = "ABCDEF&a=bob%40example.org&n=Bob%20B&i=xyz&s=abc"
        let core = "https://i.delta.chat/#\(fragment)"
        #expect(DeepLink.shareable(core) == "https://i.digues.me/#\(fragment)")
        #expect(DeepLink.shareable(core, for: .digues) == "https://i.digues.me/#\(fragment)")
        #expect(DeepLink.shareable(core, for: .deltaChat) == core)
        #expect(link("https://i.digues.me/#\(fragment)") == .qr(core))
        #expect(link("HTTPS://I.DIGUES.ME#\(fragment)") == .qr(core))
        #expect(DeepLink.sharedInvite([DeepLink.shareable(core)]) == core)
        #expect(DeepLink.shareable("openpgp4fpr:ABCDEF#a=b") == "openpgp4fpr:ABCDEF#a=b")
        #expect(DeepLink.shareable("openpgp4fpr:ABCDEF#a=b", for: .deltaChat) == "openpgp4fpr:ABCDEF#a=b")
        #expect(link("digues://invite#\(fragment)") == .qr(core))
    }

    @Test(arguments: QRBadge.allCases)
    func inviteMessagesFollowSelectedFormatAndRoundTrip(badge: QRBadge) {
        let core = "https://i.delta.chat/#\(Self.invite)"
        let link = DeepLink.shareable(core, for: badge)
        let message = InviteLink.message(core, for: badge)
        #expect(message.contains(link))
        #expect(message.contains(badge.title))
        #expect(DeepLink.pasted(message) == core)
    }

    private static let invite = "0123456789ABCDEF0123456789ABCDEF01234567&a=bob%40example.org&n=Bob&i=xyz&s=abc"

    @Test(arguments: [
        "https://i.digues.me/#\(invite)",
        "https://i.delta.chat/#\(invite)",
        "Chat with me on Digues: https://i.digues.me/#\(invite)",
        "Xateja amb mi a Digues:\nhttps://i.delta.chat/#\(invite)",
        "https://i.digues.me/#\(invite) see you there",  // the words after the link stay out of its last parameter
        invite,
        "#\(invite)",
    ])
    func pastedInvitesReachCoreOnItsHost(text: String) {
        #expect(DeepLink.pasted(text) == "https://i.delta.chat/#\(Self.invite)")
    }

    @Test(arguments: ["bob@example.org", "dcaccount:example.org", "hello there", "ABCDEF&a=bob%40example.org"])
    func otherPastedTextGoesToCoreAsItIs(text: String) {
        #expect(DeepLink.pasted(text) == text)
    }

    @Test(arguments: [
        "https://example.org/#abc",
        "https://i.digues.me/",
        "https://i.digues.me.evil.org/#ABC",
        "http://i.digues.me/#ABC",
        "https://i.delta.chat/",  // no invite in the fragment
        "https://i.delta.chat/#",
        "https://i.delta.chat.evil.org/#ABC",
        "http://i.delta.chat/#ABC",  // invites are https only
        "tel:+447700900123",
        "digues://settings",
        "digues://invite",  // no invite in the fragment
        "digues://invite#",
    ])
    func leavesOtherLinksToTheSystem(string: String) {
        #expect(link(string) == nil)
    }

    @Test(arguments: [
        "digues://chat?accountId=-1&chatId=10",
        "digues://chat?accountId=1&chatId=-1",
        "digues://chat?accountId=0&chatId=10",
        "digues://chat?accountId=1&chatId=0",
        "digues://chat?accountId=1&chatId=4294967296",  // UInt32.max + 1
        "digues://chat?accountId=4294967296&chatId=10",
        "digues://chat?accountId=1&chatId=99999999999999999999999",
        "digues://chat?accountId=1&chatId=9",  // core's special ids
        "digues://chat?accountId=1&chatId=6",
        "digues://chat?accountId=1",  // missing
        "digues://chat?chatId=10",
        "digues://chat?accountId=1&chaId=10",  // misspelt
        "digues://chat?accountId=&chatId=10",  // empty
        "digues://chat?accountId&chatId=10",  // no value
        "digues://chat?accountId=abc&chatId=10",
        "digues://chat?accountId=1&chatId=10abc",
        "digues://chat?accountId=1&chatId=+10",
        "digues://chat?accountId=1&chatId=%2010",
        "digues://chat?accountId=1&chatId=1.5",
        "digues://chat?accountId=1&chatId=0x10",
        "digues://chat?accountId=1&chatId=%EF%BC%91%EF%BC%90",  // full-width digits
        "digues://chat?accountId=1&chatId=10&chatId=11",  // repeated
        "digues://chat?accountId=1&accountId=2&chatId=10",
        "digues://chat",
        "digues://webxdc?accountId=1&chatId=10",
    ])
    func rejectsBadChatIds(string: String) {
        #expect(link(string) == nil)
    }

    @Test func rejectsOversizedQRText() {
        let long = "openpgp4fpr:" + String(repeating: "A", count: DeepLink.maxQRLength)
        #expect(link(long) == nil)
    }

    @Test func idAcceptsOnlyPlainDigitsInUInt32() {
        #expect(DeepLink.id("1") == 1)
        #expect(DeepLink.id("007") == 7)
        #expect(DeepLink.id("4294967295") == Int(UInt32.max))
    }

    @Test(arguments: [nil, "", "0", "-0", "-1", "+1", " 1", "1 ", "4294967296", "١"] as [String?])
    func idRejectsAnythingElse(bad: String?) {
        #expect(DeepLink.id(bad) == nil)
    }

    @Test func decodesCheckQRResult() throws {
        let json =
            #"{"kind":"askVerifyGroup","grpname":"Climbing","grpid":"g1","contact_id":12,"fingerprint":"F","invitenumber":"i","authcode":"a","is_v3":true}"#
        let scan = try JSONDecoder().decode(QRScan.self, from: Data(json.utf8))
        #expect(scan.kind == "askVerifyGroup")
        #expect(scan.grpname == "Climbing")
        #expect(scan.contactId == 12)
    }

    @Test func chatOpensOnlyInAnExistingConfiguredProfileThatHasIt() async {
        let core = FakeCore(configured: [1: true, 2: true, 3: false], chats: [1: [10], 2: [20], 3: [30]])
        #expect(await AppModel.existingChat(core, accountId: 1, chatId: 10) != nil)
        #expect(await AppModel.existingChat(core, accountId: 2, chatId: 20) != nil)
        #expect(await AppModel.existingChat(core, accountId: 1, chatId: 20) == nil)  // chat of another profile
        #expect(await AppModel.existingChat(core, accountId: 1, chatId: 999) == nil)  // no such chat
        #expect(await AppModel.existingChat(core, accountId: 4, chatId: 10) == nil)  // no such profile
        #expect(await AppModel.existingChat(core, accountId: 3, chatId: 30) == nil)  // profile not set up
        #expect(await AppModel.existingChat(core, accountId: 1, chatId: 6) == nil)  // special id
    }

    @MainActor @Test func malformedLinksNeverReachTheModel() throws {
        let model = AppModel()
        #expect(model.open(try #require(URL(string: "digues://chat?accountId=-1&chatId=10"))) == false)
        #expect(model.open(try #require(URL(string: "https://example.org"))) == false)
        #expect(model.queuedLink == nil)
        #expect(model.linkPrompt == nil)
        // A good link that arrives while the app starts waits for the profile.
        #expect(model.open(try #require(URL(string: "digues://chat?accountId=1&chatId=10"))))
        #expect(model.queuedLink == .chat(accountId: 1, chatId: 10))
    }

    @Test func aSharedInviteSkipsTheChatPicker() {
        let invite = "https://i.delta.chat/#ABCDEF&a=bob%40example.org&n=Bob&i=xyz&s=abc"
        #expect(DeepLink.sharedInvite([invite]) == invite)
        #expect(DeepLink.sharedInvite([" \(invite)\n"]) == invite)
        #expect(DeepLink.sharedInvite(["openpgp4fpr:ABCDEF#a=bob%40example.org"]) == "openpgp4fpr:ABCDEF#a=bob%40example.org")
    }

    @Test(arguments: [
        [],
        ["https://example.org/#abc"],  // any other web link is still shared to a chat
        ["mailto:bob@example.org"],
        ["dcaccount:https://nine.testrun.org/new"],
        ["Look: https://i.delta.chat/#ABC"],
        ["https://i.delta.chat/#ABC", "https://i.delta.chat/#DEF"],
    ])
    func otherSharesKeepTheChatPicker(texts: [String]) {
        #expect(DeepLink.sharedInvite(texts) == nil)
    }

    @MainActor @Test func chatLinksInsideMessagesAreIgnored() throws {
        let model = AppModel()
        #expect(model.open(try #require(URL(string: "digues://chat?accountId=2&chatId=10")), inApp: true) == false)
        #expect(model.queuedLink == nil)
        // Invites tapped in a message still work.
        #expect(model.open(try #require(URL(string: "https://i.delta.chat/#ABC")), inApp: true))
    }

    @MainActor @Test func notificationTapQueuesPendingWebxdcWhileExternalChatLinkDoesNot() throws {
        #expect(link("digues://chat?accountId=1&chatId=10&href=%23item") == .chat(accountId: 1, chatId: 10))
        let model = AppModel()
        let pending = PendingWebxdc(messageId: 42, href: "#item-1")
        model.handleNotificationTap(accountId: 1, chatId: 10, webxdc: pending)
        #expect(model.queuedLink == .notification(PendingChat(accountId: 1, chatId: 10, webxdc: pending)))
    }
}

/// Core double: accounts with their configured flag and chat ids.
private struct FakeCore: CoreClient {
    let configured: [Int: Bool]
    let chats: [Int: Set<Int>]

    func request<R: Decodable & Sendable>(
        _ method: String, _ params: [any Encodable & Sendable],
        as: R.Type
    ) async throws -> R {
        let account = params.first as? Int ?? -1
        let json: String
        switch method {
        case "get_all_account_ids":
            json = "[" + configured.keys.sorted().map(String.init).joined(separator: ",") + "]"
        case "is_configured":
            guard let value = configured[account] else { throw CoreError.rpc(code: -1, message: "no account") }
            json = String(value)
        case "get_basic_chat_info":
            let chat = params[1] as? Int ?? -1
            guard chats[account]?.contains(chat) == true else { throw CoreError.rpc(code: -1, message: "no chat") }
            json =
                ##"{"id":\##(chat),"name":"C","color":"#876492","chatType":"Single","archived":false,"pinned":false,"isMuted":false,"isSelfTalk":false,"isDeviceChat":false,"isContactRequest":false,"freshMessageCounter":0,"contactIds":[],"canSend":true}"##
        default:
            throw CoreError.rpc(code: -32601, message: method)
        }
        return try JSONDecoder().decode(R.self, from: Data(json.utf8))
    }
}
