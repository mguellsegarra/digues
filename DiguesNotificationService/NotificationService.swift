import Chatmail
import Synchronization
import UserNotifications

/// Every message push says only "New message". This fetches it and shows what the app's own banner would show.
final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
    /// The push's content is immutable and its handler may run on any thread.
    private struct Call: @unchecked Sendable {
        let push: UNNotificationContent
        let handler: (UNNotificationContent) -> Void
    }

    private let pending = Mutex<(call: Call?, work: Task<Void, Never>?)>((nil, nil))

    override func didReceive(
        _ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        let call = Call(push: request.content, handler: contentHandler)
        let work = Task { @MainActor in
            let content = await PushFetch.content(replacing: call.push)
            self.finish(content)
        }
        pending.withLock { $0 = (call, work) }
    }

    /// Out of time: the push's own banner goes out.
    override func serviceExtensionTimeWillExpire() {
        let push = pending.withLock { pending in
            pending.work?.cancel()
            return pending.call?.push
        }
        if let push { finish(push) }
    }

    /// The handler runs exactly once, whichever of the fetch and the deadline comes first.
    private func finish(_ content: UNNotificationContent) {
        let call = pending.withLock { pending in
            defer { pending.call = nil }
            return pending.call
        }
        call?.handler(content)
    }
}

@MainActor
enum PushFetch {
    /// Without the filtering entitlement iOS still shows something; an empty content is the closest to nothing.
    private static let nothing = UNNotificationContent()

    static func content(replacing push: UNNotificationContent) async -> UNNotificationContent {
        guard NotificationPreferences.isEnabled(), !NotificationPreferences.store.bool(forKey: SyncPause.key) else {
            return nothing
        }
        // The app's network is running: it receives this message and posts its own banner.
        if await ShareHandoff.appIsSending() { return nothing }
        guard let session = try? openCore() else { return push }
        let client = session.client
        let messages: [IncomingMessage]
        do {
            messages = try await fetch(session)
        } catch {
            // The message stays on the relay; the app fetches it later, the generic banner tells the user meanwhile.
            return push
        }
        guard !Task.isCancelled else { return push }
        let contents = await contents(for: messages, client: client)
        guard let newest = contents.last, !Task.isCancelled else { return contents.isEmpty ? nothing : push }
        // The push's banner shows the newest; the others become banners of their own in their chats' groups.
        let center = UNUserNotificationCenter.current()
        for (id, content) in contents.dropLast() {
            content.sound = nil
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
        return newest.content
    }

    /// The profiles in the shared container, as the share extension opens them. Never creates a store.
    private static func openCore() throws -> CoreSession {
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.dev.ondori.Digues")
        else { throw CocoaError(.fileNoSuchFile) }
        let directory = group.appending(path: "accounts", directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: directory.appending(path: "accounts.toml").path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try CoreSession(directory: directory)
    }

    /// Runs core's network once, holding the lock only for that, and returns what arrived.
    private static func fetch(_ session: CoreSession) async throws -> [IncomingMessage] {
        guard let lock = await CoreIOLock.acquire(within: .seconds(10)) else { throw CancellationError() }
        defer { CoreIOLock.release(lock) }
        let events = session.events
        let collected = Collected()
        let id = events.register { event in
            if event.kind == .incomingMsg, let chatId = event.chatId, let msgId = event.msgId {
                collected.messages.append(IncomingMessage(accountId: event.contextId, chatId: chatId, msgId: msgId))
            } else if event.kind == .unknown("AccountsBackgroundFetchDone") {
                collected.finish()
            }
        }
        defer { events.unregister(id) }
        events.start()
        // About 30 s in all: the lock wait, this and the banners must fit.
        _ = try await session.client.request("background_fetch", [12.0], as: CoreNull.self)
        // Core reports the end of the fetch after its last message; their events may still be on the way.
        await collected.done(within: .seconds(2))
        return collected.messages
    }

    /// The same checks as the app's banners: not muted, still unread, at most the last few of a big fetch.
    private static func contents(
        for messages: [IncomingMessage], client: RPCClient
    ) async -> [(id: String, content: UNMutableNotificationContent)] {
        let preview = NotificationPreferences.showsPreview()
        let profiles = (try? await client.getAllAccountIds()) ?? []
        var contents: [(id: String, content: UNMutableNotificationContent)] = []
        // Newest first, so muted chats don't crowd out the ones that notify.
        for message in messages.reversed() {
            guard contents.count < limit, !Task.isCancelled else { break }
            do {
                let chat = try await client.getBasicChatInfo(accountId: message.accountId, chatId: message.chatId)
                if chat.isMuted { continue }
                // Read on another device while this one fetched.
                let fresh = try await client.request(
                    "get_fresh_msg_cnt", [message.accountId, message.chatId], as: Int.self)
                guard fresh > 0 else { continue }
                let info = try await client.request(
                    "get_message_notification_info", [message.accountId, message.msgId], as: MessageNotificationInfo.self)
                let profile = profiles.count > 1 ? await profileName(message.accountId, client: client) : nil
                let content = MessageNotification.content(
                    info, accountId: message.accountId, chatId: message.chatId, msgId: message.msgId, profile: profile,
                    preview: preview)
                if NotificationPreferences.playsSound() { content.sound = .default }
                contents.insert(
                    (MessageNotification.identifier(accountId: message.accountId, msgId: message.msgId), content), at: 0)
            } catch {
                // Skip this one; the others still show.
            }
        }
        return contents
    }

    /// A fetch after days offline can bring hundreds; the chat list has the rest.
    static let limit = 5

    /// The name the app's profile switcher shows.
    private static func profileName(_ accountId: Int, client: RPCClient) async -> String? {
        let info = try? await client.getAccountInfo(accountId: accountId)
        let address = (try? await client.getContact(accountId: accountId, contactId: 1))?.address
        return [info?.displayName, address].compactMap { $0 }.first { !$0.isEmpty }
    }
}

struct IncomingMessage: Sendable {
    let accountId: Int
    let chatId: Int
    let msgId: Int
}

/// What the event handler saw during one fetch.
@MainActor
private final class Collected {
    var messages: [IncomingMessage] = []
    private var isDone = false
    private var waiting: CheckedContinuation<Void, Never>?

    func finish() {
        isDone = true
        waiting?.resume()
        waiting = nil
    }

    func done(within timeout: Duration) async {
        guard !isDone else { return }
        let timer = Task {
            // Harmless: finishing twice resumes nothing.
            try? await Task.sleep(for: timeout)
            finish()
        }
        await withCheckedContinuation { waiting = $0 }
        timer.cancel()
    }
}
