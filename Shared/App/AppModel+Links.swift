import Chatmail
import SwiftUI

/// A confirmation for a link or scanned QR, shown as an alert (title, text, action, Cancel).
struct LinkPrompt: Identifiable {
    struct Action: Identifiable {
        let id = UUID()
        let title: String
        var role: ButtonRole?
        let run: @MainActor () async throws -> Void
    }

    let id = UUID()
    let title: String
    let message: String?
    var actions: [Action] = []
}

/// A chat waiting to be shown, with the profile it belongs to and an optional target message.
struct PendingChat: Equatable {
    let accountId: Int
    let chatId: Int
    var messageId: Int? = nil
}

/// What `check_qr` returns; only the fields the prompts show. Field names are snake_case on the wire.
struct QRScan: Decodable, Sendable {
    let kind: String
    let contactId: Int?
    let grpname: String?
    let name: String?
    let domain: String?
    let address: String?
    let url: String?
    let text: String?
    let draft: String?
    let host: String?
    let port: Int?

    enum CodingKeys: String, CodingKey {
        case kind, grpname, name, domain, address, url, text, draft, host, port
        case contactId = "contact_id"
    }
}

extension AppModel {
    /// Handles links Digues owns (invites, relay codes, fingerprints, mailto, `digues://chat`).
    /// Returns false for any other URL, and for malformed ones, so the caller can hand it to the system.
    /// `inApp` is for links tapped inside Digues (message text, profiles): those never open `digues://chat`,
    /// which only the system (notifications, other apps) may send.
    @discardableResult
    func open(_ url: URL, inApp: Bool = false) -> Bool {
        guard let link = DeepLink(url) else { return false }
        if inApp, case .chat = link { return false }
        handle(link)
        return true
    }

    /// Text from the scanner or clipboard, checked by core like a link.
    func handleScanned(_ text: String) {
        guard text.utf8.count <= DeepLink.maxQRLength else {
            linkPrompt = LinkPrompt(
                title: String(localized: "Unsupported QR Code"),
                message: String(localized: "Digues can\u{2019}t use this QR code."))
            return
        }
        handle(.qr(text))
    }

    func handle(_ link: DeepLink) {
        switch phase {
        case .starting:
            queuedLink = link  // start() hands it back once the profile is known
        case .onboarding, .failed:
            linkPrompt = LinkPrompt(
                title: String(localized: "Set Up Digues First"),
                message: String(localized: "Create or add a profile, then open the link again."))
        case .ready(let accountId):
            Task {
                switch link {
                case .qr(let text): await handleQR(text, accountId: accountId)
                case .chat(let account, let chat): _ = await openChat(accountId: account, chatId: chat)
                }
            }
        }
    }

    func handleQueuedLink() {
        guard let link = queuedLink else { return }
        queuedLink = nil
        handle(link)
    }

    /// Opens a chat only in the profile it names, and only when that profile and chat exist.
    @discardableResult
    func openChat(accountId: Int, chatId: Int) async -> Bool {
        // The profile can change while core answers, so it is read after the await.
        guard let client, let info = await Self.existingChat(client, accountId: accountId, chatId: chatId),
            case .ready(let current) = phase
        else { return false }
        let chat = PendingChat(accountId: accountId, chatId: chatId)
        guard accountId != current else {
            requestOpenChat(chat)
            return true
        }
        // Never switch profiles because a link said so: ask first, naming the chat and its profile.
        linkPrompt = LinkPrompt(
            title: String(localized: "Open Chat in Another Profile?"),
            message: profiles.name(of: accountId).map { String(localized: "\u{201C}\(info.name)\u{201D} is in \($0).") }
                ?? String(localized: "This link opens a chat in a different profile."),
            actions: [
                LinkPrompt.Action(title: String(localized: "Switch Profile")) { [self] in
                    try await switchAccount(to: accountId)
                    requestOpenChat(chat)
                }
            ])
        return true
    }

    static func chatExists(_ client: any CoreClient, accountId: Int, chatId: Int) async -> Bool {
        await existingChat(client, accountId: accountId, chatId: chatId) != nil
    }

    private static func existingChat(_ client: any CoreClient, accountId: Int, chatId: Int) async -> ChatInfo? {
        guard chatId > DeepLink.lastSpecialChatId,
            let accounts = try? await client.getAllAccountIds(), accounts.contains(accountId),
            (try? await client.isConfigured(accountId: accountId)) == true,
            let chat = try? await client.getBasicChatInfo(accountId: accountId, chatId: chatId), chat.id == chatId
        else { return nil }
        return chat
    }

    private func handleQR(_ text: String, accountId: Int) async {
        guard let client else { return }
        do {
            let scan = try await client.request("check_qr", [accountId, text], as: QRScan.self)
            let prompt = try await prompt(for: scan, qr: text, accountId: accountId, client: client)
            // The user switched profiles meanwhile: the prompt would act on the one no longer shown.
            guard phase == .ready(accountId: accountId) else { return }
            linkPrompt = prompt
        } catch {
            guard phase == .ready(accountId: accountId) else { return }
            DiguesHaptics.error()
            linkPrompt = LinkPrompt(title: String(localized: "Invalid QR Code"), message: error.localizedDescription)
        }
    }

    private func prompt(for scan: QRScan, qr: String, accountId: Int, client: any CoreClient) async throws -> LinkPrompt {
        func contactName() async throws -> String {
            guard let id = scan.contactId else { return "" }
            return try await client.getContact(accountId: accountId, contactId: id).displayName
        }
        let join = LinkPrompt.Action(title: String(localized: "Join")) { [self] in
            let chatId = try await client.request("secure_join", [accountId, qr], as: Int.self)
            await openChat(accountId: accountId, chatId: chatId)
        }
        let applyConfig = { (title: String, role: ButtonRole?) in
            LinkPrompt.Action(title: title, role: role) {
                _ = try await client.request("set_config_from_qr", [accountId, qr], as: String?.self)
                DiguesHaptics.success()
            }
        }

        switch scan.kind {
        case "askVerifyContact":
            let name = try await contactName()
            return LinkPrompt(
                title: String(localized: "Start Chat"),
                message: String(localized: "Start an end-to-end encrypted chat with \(name)?"),
                actions: [.init(title: String(localized: "Start Chat"), run: join.run)])
        case "askVerifyGroup":
            return LinkPrompt(
                title: String(localized: "Join Group"),
                message: String(localized: "Join the group \u{201C}\(scan.grpname ?? "")\u{201D}?"), actions: [join])
        case "askJoinBroadcast":
            return LinkPrompt(
                title: String(localized: "Join Channel"),
                message: String(localized: "Join the channel \u{201C}\(scan.name ?? "")\u{201D}?"), actions: [join])
        case "fprOk", "addr":
            let name = try await contactName()
            return LinkPrompt(
                title: String(localized: "Start Chat"), message: String(localized: "Start a chat with \(name)?"),
                actions: [
                    .init(title: String(localized: "Start Chat")) { [self] in
                        guard let contactId = scan.contactId else { return }
                        let chatId = try await client.request("create_chat_by_contact_id", [accountId, contactId], as: Int.self)
                        if let draft = scan.draft, !draft.isEmpty {
                            try await client.setDraft(accountId: accountId, chatId: chatId, text: draft, quotedMessageId: nil)
                        }
                        await openChat(accountId: accountId, chatId: chatId)
                    }
                ])
        case "fprMismatch":
            return LinkPrompt(
                title: String(localized: "Fingerprint Mismatch"),
                message: String(localized: "This fingerprint doesn\u{2019}t match the key Digues has for this contact."))
        case "fprWithoutAddr":
            return LinkPrompt(
                title: String(localized: "No Address"),
                message: String(
                    localized: "This QR code has a fingerprint but no address. Scan the contact\u{2019}s invite QR code instead.")
            )
        case "account", "login":
            let relay = scan.domain ?? scan.address ?? ""
            return LinkPrompt(
                title: String(localized: "Add Relay"),
                message: String(localized: "Add \(relay) as a relay for this profile? Contacts will reach you through it too."),
                actions: [
                    .init(title: String(localized: "Add Relay")) {
                        try await client.addTransportFromQR(accountId: accountId, qr: qr)
                        DiguesHaptics.success()
                    }
                ])
        case "backup2":
            return LinkPrompt(
                title: String(localized: "Second Device"),
                message: String(
                    localized:
                        "Both devices stay connected to the same profile. Keep the other device open until the transfer ends."
                ),
                actions: [
                    .init(title: String(localized: "Add Profile")) { [self] in addProfile = AddProfileRequest(backupCode: qr) }
                ])
        case "backupTooNew":
            return LinkPrompt(
                title: String(localized: "Second Device"),
                message: String(localized: "That device runs a newer Delta Chat core than Digues. Update Digues first."))
        case "withdrawVerifyContact", "withdrawVerifyGroup", "withdrawJoinBroadcast":
            return LinkPrompt(
                title: String(localized: "Deactivate QR Code"),
                message: String(localized: "This is your own invite code. Deactivate it? Nobody can join with it afterwards."),
                actions: [applyConfig(String(localized: "Deactivate"), .destructive)])
        case "reviveVerifyContact", "reviveVerifyGroup", "reviveJoinBroadcast":
            return LinkPrompt(
                title: String(localized: "Activate QR Code"),
                message: String(localized: "This invite code of yours is deactivated. Activate it again?"),
                actions: [applyConfig(String(localized: "Activate"), nil)])
        case "proxy":
            return LinkPrompt(
                title: String(localized: "Use Proxy"),
                message: String(localized: "Connect through the proxy \(scan.host ?? ""):\(scan.port.map(String.init) ?? "")?"),
                actions: [applyConfig(String(localized: "Use Proxy"), nil)])
        case "url":
            let link = scan.url ?? qr
            return LinkPrompt(
                title: String(localized: "Open Link"), message: link,
                actions: [
                    .init(title: String(localized: "Open")) {
                        if let url = URL(string: link), MessageLinks.isAllowedExternal(url) {
                            SystemActions.open(url)
                        }
                    },
                    .init(title: String(localized: "Copy")) { SystemActions.copy(link) },
                ])
        case "text":
            let text = scan.text ?? qr
            return LinkPrompt(
                title: String(localized: "QR Code"), message: text,
                actions: [.init(title: String(localized: "Copy")) { SystemActions.copy(text) }])
        default:
            return LinkPrompt(
                title: String(localized: "Unsupported QR Code"),
                message: String(localized: "Digues can\u{2019}t use this QR code."))
        }
    }

    /// Runs a prompt action; a failure replaces the prompt with the error.
    func run(_ action: LinkPrompt.Action) {
        linkPrompt = nil
        Task {
            do { try await action.run() } catch {
                DiguesHaptics.error()
                linkPrompt = LinkPrompt(title: String(localized: "Something Went Wrong"), message: error.localizedDescription)
            }
        }
    }
}
