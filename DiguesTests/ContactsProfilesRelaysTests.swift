import Chatmail
import Foundation
import Synchronization
import Testing

@testable import Digues

@Suite("Contacts, profiles and relay QR")
@MainActor
struct ContactsProfilesRelaysTests {
    // MARK: - vCard

    @Test func vcardContactDecodesCorePayload() throws {
        let json = """
            {"addr":"marta@example.org","displayName":"Marta Puig","key":"abc","profileImage":"iVBOR","color":"#3b82f6","timestamp":1700000000}
            """
        let contact = try JSONDecoder().decode(VCardContact.self, from: Data(json.utf8))
        #expect(contact.addr == "marta@example.org")
        #expect(contact.displayName == "Marta Puig")
        #expect(contact.shownName == "Marta Puig")
        #expect(contact.subtitle == "marta@example.org")
        #expect(contact.profileImage == "iVBOR")
        #expect(contact.color == "#3b82f6")
    }

    @Test func vcardContactFallsBackToAddressWhenNameEmpty() throws {
        let json = """
            {"addr":"marta@example.org","displayName":"","color":"#3b82f6"}
            """
        let contact = try JSONDecoder().decode(VCardContact.self, from: Data(json.utf8))
        #expect(contact.shownName == "marta@example.org")
        #expect(contact.subtitle == nil)
    }

    @Test func vcardAttachmentUsesNeutralFilenameAndVcardViewtype() async throws {
        let payload = "BEGIN:VCARD\nVERSION:4.0\nFN:Marta\nEND:VCARD\n"
        let attachment = try await AttachmentExport.writeVCard(payload)
        defer { Task { await AttachmentExport.discard([attachment]) } }
        #expect(attachment.viewtype == "Vcard")
        #expect(attachment.filename == "contact.vcf")
        #expect(try String(contentsOf: attachment.url, encoding: .utf8) == payload)
    }

    @Test func chatStorePreloadsSingleAndMultiVCardStatuses() async throws {
        let core = StubCore()
        core.setVCardContacts(
            "/tmp/marta.vcf",
            json: ##"[{"addr":"marta@example.org","displayName":"Marta Puig","color":"#3b82f6"}]"##)
        core.setVCardContacts(
            "/tmp/own.vcf",
            json: ##"[{"addr":"u1@example.org","displayName":"Me","color":"#111111"}]"##)
        core.setVCardContacts(
            "/tmp/blocked.vcf",
            json: ##"[{"addr":"spam@example.org","displayName":"Spam","color":"#ef4444"}]"##)
        core.setVCardContacts(
            "/tmp/team.vcf",
            json:
                ##"[{"addr":"a@example.org","displayName":"A","color":"#3b82f6"},{"addr":"b@example.org","displayName":"B","color":"#10b981"}]"##
        )
        core.blockedContactsJSON =
            ##"[{"id":99,"displayName":"Spam","color":"#ef4444","address":"spam@example.org","status":"","isBlocked":true,"isBot":false,"e2eeAvail":false,"lastSeen":0}]"##

        core.setMessage(100, viewType: "Vcard", file: "/tmp/marta.vcf", fileName: "contact.vcf")
        core.setMessage(101, viewType: "Vcard", file: "/tmp/own.vcf", fileName: "contact.vcf")
        core.setMessage(102, viewType: "Vcard", file: "/tmp/blocked.vcf", fileName: "contact.vcf")
        // Core classifies multi-contact vCards as File with a .vcf extension.
        core.setMessage(103, viewType: "File", file: "/tmp/team.vcf", fileName: "team.vcf")
        core.messageIds = [100, 101, 102, 103]

        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()

        #expect(try #require(store.vcards[100]).firstStatus == .unknown)
        #expect(try #require(store.vcards[101]).firstStatus == .own)
        #expect(try #require(store.vcards[102]).firstStatus == .blocked)
        #expect(try #require(store.vcards[103]).contacts.count == 2)

        core.lookupByAddr["marta@example.org"] = 42
        let imported = try await store.importVCard(file: "/tmp/marta.vcf")
        #expect(imported == [42])
        await store.refreshVCardStatus(for: 100)
        #expect(store.vcards[100]?.firstStatus == .known(42))
    }

    @Test func chatStoreResolvesVCardContactIdAcrossStatuses() async throws {
        let core = StubCore()
        core.setVCardContacts(
            "/tmp/marta.vcf",
            json: ##"[{"addr":"marta@example.org","displayName":"Marta Puig","color":"#3b82f6"}]"##)
        core.setMessage(100, viewType: "Vcard", file: "/tmp/marta.vcf", fileName: "contact.vcf")
        core.messageIds = [100]

        let store = ChatStore(client: core, accountId: 1, chatId: 10)
        await store.loadNow()

        let plainContact = VCardContact(
            addr: "marta@example.org", displayName: "Marta Puig", key: nil, profileImage: nil, color: "#3b82f6", timestamp: nil)
        let keyedContact = VCardContact(
            addr: "marta@example.org", displayName: "Marta Puig", key: "ABC123", profileImage: nil, color: "#3b82f6",
            timestamp: nil
        )

        // Blocked and own cards stay unavailable without importing.
        let blocked = try await store.resolveVCardContactId(
            for: 100, vcard: VCardMessageData(file: "/tmp/marta.vcf", contacts: [plainContact], firstStatus: .blocked))
        #expect(blocked == .unavailable)
        let own = try await store.resolveVCardContactId(
            for: 100, vcard: VCardMessageData(file: "/tmp/marta.vcf", contacts: [plainContact], firstStatus: .own))
        #expect(own == .unavailable)
        #expect(core.importVCardCalls == 0)

        // Unkeyed known contact resolves directly without importing; special ids stay unavailable.
        let knownPlain = try await store.resolveVCardContactId(
            for: 100, vcard: VCardMessageData(file: "/tmp/marta.vcf", contacts: [plainContact], firstStatus: .known(42)))
        #expect(knownPlain == .contact(42))
        let knownSpecial = try await store.resolveVCardContactId(
            for: 100, vcard: VCardMessageData(file: "/tmp/marta.vcf", contacts: [plainContact], firstStatus: .known(5)))
        #expect(knownSpecial == .unavailable)
        #expect(core.importVCardCalls == 0)

        // Unknown contact imports once and refreshes the cached status on the store.
        core.lookupByAddr["marta@example.org"] = 42
        let unknown = try await store.resolveVCardContactId(
            for: 100, vcard: VCardMessageData(file: "/tmp/marta.vcf", contacts: [plainContact], firstStatus: .unknown))
        #expect(unknown == .contact(42))
        #expect(core.importVCardCalls == 1)
        #expect(store.vcards[100]?.firstStatus == .known(42))

        // Keyed known contact imports to ensure the matching key identity is opened.
        core.importVCardResultJSON = "[1, 55]"
        core.contactAddressById[55] = "marta@example.org"
        let knownKeyed = try await store.resolveVCardContactId(
            for: 100, vcard: VCardMessageData(file: "/tmp/marta.vcf", contacts: [keyedContact], firstStatus: .known(42)))
        #expect(knownKeyed == .contact(55))
        #expect(core.importVCardCalls == 2)

        // A keyed import that resolves to a blocked identity must not be opened.
        core.blockedContactIds = [55]
        let knownKeyedBlocked = try await store.resolveVCardContactId(
            for: 100, vcard: VCardMessageData(file: "/tmp/marta.vcf", contacts: [keyedContact], firstStatus: .known(42)))
        #expect(knownKeyedBlocked == .unavailable)
        core.blockedContactIds = []

        // Empty or self-only import reports noValidContacts.
        core.importVCardResultJSON = "[1]"
        let invalid = try await store.resolveVCardContactId(
            for: 100, vcard: VCardMessageData(file: "/tmp/marta.vcf", contacts: [plainContact], firstStatus: .unknown))
        #expect(invalid == .noValidContacts)
    }

    // MARK: - Delete Contact

    @Test(arguments: [("null", true), ("true", true), ("false", false)])
    func deleteContactResultDecodesNullAndBool(json: String, expected: Bool) throws {
        let result = try JSONDecoder().decode(DeleteContactResult.self, from: Data(json.utf8))
        #expect(result.succeeded == expected)
    }

    @Test func contactsStoreDeletesRegularContactAndHandlesRejectionAndSpecial() async throws {
        let core = StubCore()
        core.contactsJSON =
            ##"[{"id":12,"displayName":"Joan","color":"#0ea5e9","address":"joan@example.org","status":"","isBlocked":false,"isBot":false,"e2eeAvail":false,"lastSeen":0},{"id":13,"displayName":"Anna","color":"#8b5cf6","address":"anna@example.org","status":"","isBlocked":false,"isBot":false,"e2eeAvail":false,"lastSeen":0}]"##
        let store = ContactsStore(client: core, accountId: 1)
        await store.reload().value
        #expect(store.contacts.map(\.id) == [12, 13])

        let joan = try #require(store.contacts.first)
        try await store.delete(joan)
        #expect(store.contacts.map(\.id) == [13])
        #expect(core.deletedContactIds == [12])

        core.deleteContactReturnJSON = "false"
        let anna = try #require(store.contacts.first)
        await #expect(throws: DeleteContactError.rejected) {
            try await store.delete(anna)
        }
        #expect(store.contacts.map(\.id) == [13])

        let selfContact = PeerContact(
            id: 1, displayName: "Me", color: "#000000", address: "me@example.org", status: "", profileImage: nil,
            isBlocked: false, isBot: false, e2eeAvail: false, lastSeen: 0)
        await #expect(throws: DeleteContactError.specialContact) {
            try await store.delete(selfContact)
        }
    }

    @Test func contactsStoreBatchDeleteKeepsFailedContacts() async throws {
        let core = StubCore()
        core.contactsJSON =
            ##"[{"id":12,"displayName":"Joan","color":"#0ea5e9","address":"joan@example.org","status":"","isBlocked":false,"isBot":false,"e2eeAvail":false,"lastSeen":0},{"id":13,"displayName":"Anna","color":"#8b5cf6","address":"anna@example.org","status":"","isBlocked":false,"isBot":false,"e2eeAvail":false,"lastSeen":0}]"##
        let store = ContactsStore(client: core, accountId: 1)
        await store.reload().value

        let targets = [
            store.contacts[0],
            PeerContact(
                id: 1, displayName: "Me", color: "#000000", address: "me@example.org", status: "", profileImage: nil,
                isBlocked: false, isBot: false, e2eeAvail: false, lastSeen: 0),
        ]
        core.contactsJSON =
            ##"[{"id":13,"displayName":"Anna","color":"#8b5cf6","address":"anna@example.org","status":"","isBlocked":false,"isBot":false,"e2eeAvail":false,"lastSeen":0}]"##
        let result = await store.delete(targets)
        #expect(result.deleted == [12])
        #expect(result.error != nil)
        #expect(store.contacts.map(\.id) == [13])
    }

    // MARK: - Profile Reordering

    @Test func profileStoreReordersSequentiallyPreservesPendingOrderAndRollsBackOnFailure() async throws {
        let core = StubCore()
        core.accountIds = [1, 2, 3]
        let store = ProfileStore()
        store.attach(core)
        await store.reload().value
        #expect(store.profiles.map(\.id) == [1, 2, 3])

        // Hold the first write while a second drag and an intervening reload happen.
        core.holdSetAccountsOrder = true
        let first = store.reorder(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(store.profiles.map(\.id) == [3, 1, 2])
        await core.waitUntilOrderHeld()

        let second = store.reorder(fromOffsets: IndexSet(integer: 2), toOffset: 1)
        #expect(store.profiles.map(\.id) == [3, 2, 1])

        // An intervening reload sees the old core order [1, 2, 3] but must preserve pending [3, 2, 1].
        await store.reload().value
        #expect(store.profiles.map(\.id) == [3, 2, 1])

        core.holdSetAccountsOrder = false
        core.releaseHeldOrder()
        await first?.value
        await second?.value
        #expect(core.savedOrders.last == [3, 2, 1])
        #expect(store.reorderError == nil)

        core.failSetAccountsOrder = true
        let failing = store.reorder(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(store.profiles.map(\.id) == [2, 1, 3])
        await failing?.value
        #expect(store.profiles.map(\.id) == [3, 2, 1])
        #expect(store.reorderError != nil)
    }

    // MARK: - Relay QR

    @Test(arguments: [
        ("dcaccount:https://nine.testrun.org/new", true),
        ("DCLOGIN:user@example.org?p=secret&v=1", true),
        ("  dcaccount:https://mehl.cloud/new  ", true),
        ("nine.testrun.org", false),
        ("https://i.delta.chat/#abc", false),
        ("mailto:user@example.org", false),
    ])
    func relayQRSchemeDetection(input: String, expected: Bool) {
        #expect(RelaysStore.isRelayQRScheme(input) == expected)
    }

    @Test func relaysStoreInspectsAccountLoginAndRejectsInvalidWithoutSideEffects() async {
        let core = StubCore()
        let store = RelaysStore(client: core, accountId: 1)

        // Non-relay schemes must be rejected before calling check_qr (which can create contacts).
        if case .invalid = await store.inspectQR("   ") {
        } else {
            Issue.record("Expected empty QR to be rejected")
        }
        if case .invalid = await store.inspectQR("mailto:someone@example.org") {
        } else {
            Issue.record("Expected mailto QR to be rejected")
        }
        #expect(core.checkQRCalls == 0)

        core.qrResultJSON = #"{"kind":"account","domain":"mehl.cloud"}"#
        let account = await store.inspectQR("dcaccount:https://mehl.cloud/new")
        #expect(account == .valid(.init(qr: "dcaccount:https://mehl.cloud/new", label: "mehl.cloud")))

        core.qrResultJSON = #"{"kind":"login","address":"user@mail.example.org"}"#
        let login = await store.inspectQR("dclogin:user@mail.example.org?p=topsecret&v=1")
        #expect(login == .valid(.init(qr: "dclogin:user@mail.example.org?p=topsecret&v=1", label: "user@mail.example.org")))

        core.qrResultJSON = #"{"kind":"error","text":"Invalid dclogin:user@mail.example.org?p=topsecret missing v=1"}"#
        if case .invalid(let message) = await store.inspectQR("dclogin:user@mail.example.org?p=topsecret") {
            #expect(!message.contains("topsecret"))
        } else {
            Issue.record("Expected error QR to be rejected")
        }
    }

    @Test func relaysStoreAddQRPassesOriginalCodeAndRedactsSecretFromCoreError() async {
        let core = StubCore()
        let store = RelaysStore(client: core, accountId: 1)

        let secretQR = "dclogin:user@mail.example.org?p=super-secret-pass&v=1"
        let ok = await store.addQR(secretQR, label: "user@mail.example.org")
        #expect(ok)
        #expect(core.addedTransports == [secretQR])

        core.failAddTransportMessage = "failed for \(secretQR): auth error"
        let failed = await store.addQR(secretQR, label: "user@mail.example.org")
        #expect(!failed)
        #expect(store.error?.contains("user@mail.example.org") == true)
        #expect(store.error?.contains("super-secret-pass") == false)
    }
}

/// Lightweight thread-safe CoreClient double for contacts, vCards, profiles and relay QR tests.
private final class StubCore: CoreClient {
    private struct State: Sendable {
        var accountIds: [Int] = [1]
        var savedOrders: [[Int]] = []
        var failSetAccountsOrder = false
        var holdSetAccountsOrder = false
        var heldOrderContinuation: CheckedContinuation<Void, Never>?
        var orderHeldSignal: AsyncStream<Void>.Continuation?
        var orderHeldStream: AsyncStream<Void>?
        var contactsJSON = "[]"
        var blockedContactsJSON = "[]"
        var deletedContactIds: [Int] = []
        var deleteContactReturnJSON = "null"
        var lookupByAddr: [String: Int] = [:]
        var contactAddressById: [Int: String] = [:]
        var blockedContactIds: Set<Int> = []
        var vcardContactsJSON: [String: String] = [:]
        var importVCardCalls = 0
        var importVCardResultJSON = "[42]"
        var messageIds: [Int] = []
        var messagesJSON: [Int: String] = [:]
        var qrResultJSON = #"{"kind":"text","text":""}"#
        var checkQRCalls = 0
        var addedTransports: [String] = []
        var failAddTransportMessage: String?
    }

    private let state = Mutex(State())

    var accountIds: [Int] {
        get { state.withLock { $0.accountIds } }
        set { state.withLock { $0.accountIds = newValue } }
    }
    var savedOrders: [[Int]] { state.withLock { $0.savedOrders } }
    var failSetAccountsOrder: Bool {
        get { state.withLock { $0.failSetAccountsOrder } }
        set { state.withLock { $0.failSetAccountsOrder = newValue } }
    }
    var holdSetAccountsOrder: Bool {
        get { state.withLock { $0.holdSetAccountsOrder } }
        set { state.withLock { $0.holdSetAccountsOrder = newValue } }
    }
    var contactsJSON: String {
        get { state.withLock { $0.contactsJSON } }
        set { state.withLock { $0.contactsJSON = newValue } }
    }
    var blockedContactsJSON: String {
        get { state.withLock { $0.blockedContactsJSON } }
        set { state.withLock { $0.blockedContactsJSON = newValue } }
    }
    var deletedContactIds: [Int] { state.withLock { $0.deletedContactIds } }
    var deleteContactReturnJSON: String {
        get { state.withLock { $0.deleteContactReturnJSON } }
        set { state.withLock { $0.deleteContactReturnJSON = newValue } }
    }
    var lookupByAddr: [String: Int] {
        get { state.withLock { $0.lookupByAddr } }
        set { state.withLock { $0.lookupByAddr = newValue } }
    }
    var contactAddressById: [Int: String] {
        get { state.withLock { $0.contactAddressById } }
        set { state.withLock { $0.contactAddressById = newValue } }
    }
    var blockedContactIds: Set<Int> {
        get { state.withLock { $0.blockedContactIds } }
        set { state.withLock { $0.blockedContactIds = newValue } }
    }
    var importVCardCalls: Int { state.withLock { $0.importVCardCalls } }
    var importVCardResultJSON: String {
        get { state.withLock { $0.importVCardResultJSON } }
        set { state.withLock { $0.importVCardResultJSON = newValue } }
    }
    var messageIds: [Int] {
        get { state.withLock { $0.messageIds } }
        set { state.withLock { $0.messageIds = newValue } }
    }
    var qrResultJSON: String {
        get { state.withLock { $0.qrResultJSON } }
        set { state.withLock { $0.qrResultJSON = newValue } }
    }
    var checkQRCalls: Int { state.withLock { $0.checkQRCalls } }
    var addedTransports: [String] { state.withLock { $0.addedTransports } }
    var failAddTransportMessage: String? {
        get { state.withLock { $0.failAddTransportMessage } }
        set { state.withLock { $0.failAddTransportMessage = newValue } }
    }

    func setVCardContacts(_ path: String, json: String) {
        state.withLock { $0.vcardContactsJSON[path] = json }
    }

    func setMessage(_ id: Int, viewType: String, file: String, fileName: String) {
        let json =
            ##"{"kind":"message","id":\##(id),"chatId":10,"fromId":20,"timestamp":1700000000,"sortTimestamp":1700000000,"receivedTimestamp":1700000000,"text":"","viewType":"\##(viewType)","file":"\##(file)","fileName":"\##(fileName)","downloadState":"Done","state":20,"isInfo":false,"systemMessageType":"Unknown","dimensionsWidth":0,"dimensionsHeight":0,"sender":{"id":20,"address":"peer@example.org","displayName":"Peer","color":"#111111"}}"##
        state.withLock { $0.messagesJSON[id] = json }
    }

    func waitUntilOrderHeld() async {
        let stream: AsyncStream<Void> = state.withLock { s in
            if s.heldOrderContinuation != nil {
                return AsyncStream { $0.finish() }
            }
            if let existing = s.orderHeldStream { return existing }
            let pair = AsyncStream<Void>.makeStream()
            s.orderHeldStream = pair.stream
            s.orderHeldSignal = pair.continuation
            return pair.stream
        }
        for await _ in stream { break }
    }

    func releaseHeldOrder() {
        let cont = state.withLock { s -> CheckedContinuation<Void, Never>? in
            let c = s.heldOrderContinuation
            s.heldOrderContinuation = nil
            return c
        }
        cont?.resume()
    }

    func request<Result: Decodable>(_ method: String, _ params: [any Encodable & Sendable], as type: Result.Type) async throws
        -> Result
    {
        if method == "set_accounts_order", state.withLock({ $0.holdSetAccountsOrder }) {
            await withCheckedContinuation { cont in
                let signal = state.withLock { s -> AsyncStream<Void>.Continuation? in
                    s.heldOrderContinuation = cont
                    return s.orderHeldSignal
                }
                signal?.yield()
                signal?.finish()
            }
        }
        let json: String = try state.withLock { s in
            switch method {
            case "get_all_account_ids":
                return "[\(s.accountIds.map(String.init).joined(separator: ","))]"
            case "get_account_info":
                let id = params.first as? Int ?? 1
                return ##"{"kind":"Configured","id":\##(id),"displayName":"Profile \##(id)","color":"#3b82f6"}"##
            case "get_contact":
                let contactId = params.dropFirst().first as? Int ?? 1
                let addr = s.contactAddressById[contactId] ?? "u\(contactId)@example.org"
                let isBlocked = s.blockedContactIds.contains(contactId) ? "true" : "false"
                return
                    ##"{"id":\##(contactId),"address":"\##(addr)","displayName":"User \##(contactId)","color":"#3b82f6","status":"","isBlocked":\##(isBlocked),"isBot":false,"e2eeAvail":false,"lastSeen":0}"##
            case "get_fresh_msgs":
                return "[]"
            case "set_accounts_order":
                if s.failSetAccountsOrder { throw CoreError.rpc(code: -1, message: "disk full") }
                let ids = params.first as? [Int] ?? []
                s.savedOrders.append(ids)
                s.accountIds = ids
                return "null"
            case "get_contacts":
                return s.contactsJSON
            case "get_blocked_contacts":
                return s.blockedContactsJSON
            case "delete_contact":
                let contactId = params.dropFirst().first as? Int ?? 0
                s.deletedContactIds.append(contactId)
                return s.deleteContactReturnJSON
            case "get_basic_chat_info", "get_full_chat_by_id":
                return
                    ##"{"id":10,"name":"Chat","color":"#3b82f6","chatType":"Single","archived":false,"pinned":false,"isMuted":false,"isSelfTalk":false,"isDeviceChat":false,"isContactRequest":false,"canSend":true}"##
            case "get_message_ids":
                return "[\(s.messageIds.map(String.init).joined(separator: ","))]"
            case "get_messages":
                let entries = s.messagesJSON.map { "\"\($0.key)\":\($0.value)" }.joined(separator: ",")
                return "{\(entries)}"
            case "get_pinned_messages":
                return "[]"
            case "parse_vcard":
                let path = params.first as? String ?? ""
                return s.vcardContactsJSON[path] ?? "[]"
            case "import_vcard":
                s.importVCardCalls += 1
                return s.importVCardResultJSON
            case "lookup_contact_id_by_addr":
                let addr = (params.dropFirst().first as? String ?? "").lowercased()
                return s.lookupByAddr[addr].map(String.init) ?? "null"
            case "check_qr":
                s.checkQRCalls += 1
                return s.qrResultJSON
            case "add_transport_from_qr":
                if let msg = s.failAddTransportMessage { throw CoreError.rpc(code: -1, message: msg) }
                let qr = params.dropFirst().first as? String ?? ""
                s.addedTransports.append(qr)
                return "null"
            case "list_transports":
                return #"[{"addr":"me@nine.testrun.org"}]"#
            case "get_connectivity_html":
                return "\"\""
            case "markseen_msgs", "marknoticed_chat":
                return "null"
            default:
                return "null"
            }
        }
        return try JSONDecoder().decode(Result.self, from: Data(json.utf8))
    }
}
