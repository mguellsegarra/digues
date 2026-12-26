import Chatmail
import Foundation
import Observation
import UIKit
import UniformTypeIdentifiers

/// A shared file copied into the extension's own temporary folder, which core copies again when it sends.
struct SharedFile: Sendable {
    let url: URL
    /// Core viewtype: "Image", "Gif", "Video" or "File".
    let viewtype: String
    let filename: String
}

/// What another app handed over: files go as attachments, links and text as the message.
struct SharedContent: Sendable {
    var files: [SharedFile] = []
    var text: [String] = []
}

@MainActor @Observable
final class ShareModel {
    enum Phase: Equatable {
        case loading, ready, sending, sent
        case failed(String)
    }

    struct Profile: Identifiable, Equatable {
        let id: Int
        let name: String
    }

    /// A shared invite link: joined from here instead of sent to a chat.
    struct Invite: Equatable {
        let qr: String
        /// The profile `check_qr` answered for; Join waits while another profile's answer is pending.
        let accountId: Int
        let title: String
        let action: String
    }

    private(set) var phase = Phase.loading
    private(set) var sendProgress: Double = 0
    private(set) var profiles: [Profile] = []
    private(set) var accountId: Int?
    private(set) var chats: [ChatListItem] = []
    /// The profile `chats` came from: after a switch the old list stays on screen until the new one loads.
    private var chatsAccountId: Int?
    /// Chat ids in the order the user picked them.
    private(set) var selected: [Int] = []
    private(set) var invite: Invite?
    var comment = ""
    /// Why the last send stopped; the chats stay picked so Send can try again.
    var sendError: String?
    var query = "" {
        didSet { if query != oldValue { reloadChats() } }
    }
    var finish: () -> Void = {}
    var dismissKeyboard: () -> Void = {}

    private var client: RPCClient?
    private var content = SharedContent()
    /// Messages core already took, as "chat/item", so a retry after a failure never sends them twice.
    private var sent = Set<String>()
    private var chatsTask: Task<Void, Never>?
    private var sendTask: Task<Void, Never>?
    private var finishTask: Task<Void, Never>?
    private var didDeliver = true
    /// The shared invite link, kept so a profile switch can check it again.
    private var inviteQR: String?
    private var generation = 0

    var profile: Profile? { profiles.first { $0.id == accountId } }
    /// Attachments show percentage and progress bar; plain text and invites show the compact sending state.
    var displaysProgress: Bool { !content.files.isEmpty }
    var isSendingOrSent: Bool { phase == .sending || phase == .sent }

    func start(providers: [NSItemProvider], conversation: String?) {
        Task {
            // Copies a killed extension left behind.
            await Self.sweep()
            content = await Self.load(providers)
            do {
                let client = try await Self.openCore()
                self.client = client
                profiles = try await Self.profiles(client)
                let suggested = ShareSuggestions.chat(in: conversation)
                let current = try await client.getSelectedAccountId()
                guard let first = profiles.first else { throw ShareError.noProfile }
                accountId =
                    [suggested?.accountId, current].compactMap { $0 }.first { id in profiles.contains { $0.id == id } }
                    ?? first.id
                if let suggested, suggested.accountId == accountId { selected = [suggested.chatId] }
                guard !content.files.isEmpty || !content.text.isEmpty else { throw ShareError.nothingToSend }
                if content.files.isEmpty, let qr = DeepLink.sharedInvite(content.text), let accountId {
                    inviteQR = qr
                    invite = await Self.invite(qr, accountId: accountId, client: client)
                }
                if invite == nil { await loadChats() }
                phase = .ready
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    func select(profile id: Int) {
        guard id != accountId else { return }
        accountId = id
        selected = []
        query = ""
        guard let inviteQR, let client else {
            reloadChats()
            return
        }
        // What the invite does (or whether it is one) depends on the profile, e.g. your own invite in another one.
        chatsTask?.cancel()
        chatsTask = Task {
            let found = await Self.invite(inviteQR, accountId: id, client: client)
            guard !Task.isCancelled, accountId == id else { return }
            invite = found
            if found == nil { await loadChats() }
        }
    }

    func toggle(_ chatId: Int) {
        // A tap on the previous profile's list would send to that chat id in the new profile.
        guard chatsAccountId == accountId else { return }
        ShareHaptics.selection()
        if let index = selected.firstIndex(of: chatId) {
            selected.remove(at: index)
        } else {
            selected.append(chatId)
            ShareHaptics.prepareForSend()
        }
    }

    func send() {
        guard phase == .ready, let client, let accountId, !selected.isEmpty else { return }
        dismissKeyboard()
        ShareHaptics.sendTap()
        sendProgress = displaysProgress ? 0.05 : 0
        didDeliver = true
        phase = .sending
        let targets = selected
        let totalSteps = max(1, targets.count * max(1, content.files.count))
        sendTask?.cancel()
        sendTask = Task {
            var completedSteps = 0
            var queuedMessageIds: [Int] = []
            do {
                for chatId in targets {
                    try Task.checkCancellation()
                    let ids = try await send(to: chatId, accountId: accountId, client: client) {
                        completedSteps += 1
                        guard displaysProgress else { return }
                        sendProgress = max(sendProgress, 0.05 + 0.30 * Double(completedSteps) / Double(totalSteps))
                    }
                    queuedMessageIds.append(contentsOf: ids)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                ShareHaptics.error()
                sendError = error.localizedDescription
                sendProgress = 0
                phase = .ready
                return
            }
            guard !Task.isCancelled else { return }
            let delivered = await Self.deliver(client, accountId: accountId, messageIds: queuedMessageIds) { fraction in
                guard displaysProgress else { return }
                sendProgress = max(sendProgress, 0.35 + 0.65 * fraction)
            }
            guard !Task.isCancelled else { return }
            Self.discard(content.files)
            didDeliver = delivered
            sendProgress = 1.0
            phase = .sent
        }
    }

    /// Starts the chat, group or channel the invite is for, in the picked profile.
    func join() {
        guard phase == .ready, let client, let accountId, let invite, invite.accountId == accountId else { return }
        dismissKeyboard()
        ShareHaptics.sendTap()
        didDeliver = true
        phase = .sending
        sendTask?.cancel()
        sendTask = Task {
            do {
                _ = try await client.request("secure_join", [accountId, invite.qr], as: Int.self)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                ShareHaptics.error()
                sendError = error.localizedDescription
                phase = .ready
                return
            }
            guard !Task.isCancelled else { return }
            // The handshake's first message goes out now; the app finishes it the next time its network runs.
            didDeliver = await Self.deliver(client, accountId: accountId, messageIds: [], onProgress: { _ in })
            guard !Task.isCancelled else { return }
            phase = .sent
        }
    }

    /// Called when the sending view finishes gliding to 100% and presents the Done checkmark.
    func sendingDonePresented() {
        guard phase == .sent, finishTask == nil else { return }
        if didDeliver { ShareHaptics.success() }
        finishTask = Task {
            do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
            finish()
        }
    }

    /// What the invite is for, or nil when it isn't one; then the share goes to a chat as text.
    private static func invite(_ qr: String, accountId: Int, client: RPCClient) async -> Invite? {
        guard let scan = try? await client.request("check_qr", [accountId, qr], as: QRScan.self) else { return nil }
        switch scan.kind {
        case "askVerifyContact":
            guard let id = scan.contactId, let contact = try? await client.getContact(accountId: accountId, contactId: id)
            else { return nil }
            return Invite(
                qr: qr, accountId: accountId, title: String(localized: "Chat with \(contact.displayName)?"),
                action: String(localized: "Start Chat"))
        case "askVerifyGroup":
            return Invite(
                qr: qr, accountId: accountId, title: String(localized: "Join the group \u{201C}\(scan.grpname ?? "")\u{201D}?"),
                action: String(localized: "Join"))
        case "askJoinBroadcast":
            return Invite(
                qr: qr, accountId: accountId, title: String(localized: "Join the channel \u{201C}\(scan.name ?? "")\u{201D}?"),
                action: String(localized: "Join"))
        default:
            return nil
        }
    }

    func cancel() {
        sendTask?.cancel()
        finishTask?.cancel()
        Self.discard(content.files)
    }

    private func send(
        to chatId: Int, accountId: Int, client: RPCClient, onItemQueued: @MainActor () -> Void
    ) async throws -> [Int] {
        var queuedIds: [Int] = []
        let caption = ([comment] + content.text).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
        if content.files.isEmpty {
            try await once("\(accountId)/\(chatId)/text") {
                let id = try await client.sendMsg(accountId: accountId, chatId: chatId, data: MessageData(text: caption))
                queuedIds.append(id)
            }
            onItemQueued()
        }
        for (index, file) in content.files.enumerated() {
            try await once("\(accountId)/\(chatId)/\(index)") {
                let isLast = index == content.files.count - 1
                // Core copies the file while sending, so the clean copy can go right after.
                let clean = try await ImageMetadata.cleanCopy(of: file.url, viewtype: file.viewtype)
                defer { if let clean { ImageMetadata.discard(clean) } }
                let id = try await client.sendMsg(
                    accountId: accountId, chatId: chatId,
                    data: MessageData(
                        text: isLast && !caption.isEmpty ? caption : nil, viewtype: file.viewtype,
                        file: (clean ?? file.url).path, filename: file.filename))
                queuedIds.append(id)
            }
            onItemQueued()
        }
        if !ChatLockPreferences.isLocked(accountId: accountId, chatId: chatId),
            let chat = chats.first(where: { $0.id == chatId })
        {
            await ShareSuggestions.donateSent(
                accountId: accountId, chatId: chatId, name: chat.name, isGroup: chat.isGroup, imagePath: chat.avatarPath)
        }
        return queuedIds
    }

    private func once(_ key: String, _ body: () async throws -> Void) async throws {
        guard !sent.contains(key) else { return }
        try await body()
        sent.insert(key)
    }

    // MARK: - Chats

    private func reloadChats() {
        chatsTask?.cancel()
        chatsTask = Task {
            if !query.isEmpty {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            }
            await loadChats()
        }
    }

    private func loadChats() async {
        guard let client, let accountId else { return }
        generation += 1
        let request = generation
        let query = query.trimmingCharacters(in: .whitespaces)
        // Core's forwarding list: Saved Messages first, no archive link, only chats that can take a message.
        let forForwarding = 8 | 2
        do {
            let ids = try await client.getChatlistEntries(
                accountId: accountId, listFlags: forForwarding, queryString: query.isEmpty ? nil : query)
            let items = try await client.getChatlistItemsByEntries(accountId: accountId, entries: Array(ids.prefix(200)))
            guard request == generation, !Task.isCancelled else { return }
            chats = ids.prefix(200).compactMap { id in
                guard case .chat(let chat) = items[id], chat.canReceiveForward else { return nil }
                return chat
            }
            chatsAccountId = accountId
        } catch {
            // The list keeps what it showed; the search can be typed again.
        }
    }

    // MARK: - Core

    /// The app's profiles in the shared container. Never creates a store: an empty one would hide the real profiles.
    @concurrent private static func openCore() async throws -> RPCClient {
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.dev.ondori.Digues")
        else { throw ShareError.noProfile }
        let directory = group.appending(path: "accounts", directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: directory.appending(path: "accounts.toml").path) else {
            throw ShareError.noProfile
        }
        return try CoreSession(directory: directory).client
    }

    private static func profiles(_ client: RPCClient) async throws -> [Profile] {
        var profiles: [Profile] = []
        for id in try await client.getAllAccountIds() where try await client.isConfigured(accountId: id) {
            let info = try? await client.getAccountInfo(accountId: id)
            let address = try? await client.getConfig(accountId: id, key: "configured_addr")
            let name = [info?.displayName, address ?? nil].compactMap { $0 }.first { !$0.isEmpty } ?? ""
            profiles.append(Profile(id: id, name: name))
        }
        return profiles
    }

    /// Sends what was queued now, since the app may not run again for a while. Returns true when sending finished or
    /// was handed off to the running app, and false when left queued for the app's next network run.
    private static func deliver(
        _ client: RPCClient, accountId: Int, messageIds: [Int], onProgress: @MainActor (Double) -> Void
    ) async -> Bool {
        // A notification fetch runs core's network for a few seconds at most. Taken before asking the app: an app that
        // starts its network meanwhile waits for it and already answers yes.
        guard let lock = await CoreIOLock.acquire(within: .seconds(10)) else { return false }
        defer { CoreIOLock.release(lock) }
        if await ShareHandoff.appIsSending() {
            onProgress(1.0)
            return true
        }
        do { try await client.startIOForAllAccounts() } catch { return false }
        var finished = false
        let started = ContinuousClock.now
        let deadline = started + .seconds(20)
        while ContinuousClock.now < deadline {
            if Task.isCancelled { break }
            if (try? await client.request("is_sending_finished", [], as: Bool.self)) == true {
                onProgress(1.0)
                finished = true
                break
            }
            let elapsed = ContinuousClock.now - started
            let elapsedSeconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            var fraction = 0.85 * (1.0 - exp(-elapsedSeconds / 4.0))
            if !messageIds.isEmpty, let messages = try? await client.getMessages(accountId: accountId, messageIds: messageIds) {
                let deliveredCount = messageIds.filter { id in
                    // 26: DC_STATE_OUT_DELIVERED
                    if case .message(let message) = messages[id] { return message.state >= 26 }
                    return false
                }.count
                fraction = max(fraction, Double(deliveredCount) / Double(messageIds.count))
            }
            onProgress(min(0.95, fraction))
            do { try await Task.sleep(for: .milliseconds(200)) } catch { break }
        }
        try? await client.stopIOForAllAccounts()
        return finished
    }

    // MARK: - Items

    nonisolated private static var folder: URL {
        FileManager.default.temporaryDirectory.appending(path: "share", directoryHint: .isDirectory)
    }

    @concurrent private static func sweep() async {
        try? FileManager.default.removeItem(at: folder)
    }

    private static func discard(_ files: [SharedFile]) {
        for file in files { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
    }

    /// Stays on the main actor with its providers; the copies run off it (in the provider's callback or `copied`).
    private static func load(_ providers: [NSItemProvider]) async -> SharedContent {
        var content = SharedContent()
        for provider in providers {
            let types = provider.registeredContentTypes
            do {
                if types.contains(.url), let url = try await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL,
                    !url.isFileURL
                {
                    content.text.append(url.absoluteString)
                } else if let type = types.first(where: {
                    $0.conforms(to: .data) && !$0.conforms(to: .plainText) && !$0.conforms(to: .url)
                }) {
                    content.files.append(try await file(provider, type: type))
                } else if types.contains(where: { $0.conforms(to: .fileURL) }),
                    let url = try await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? URL
                {
                    content.files.append(try await copied(url))
                } else if types.contains(where: { $0.conforms(to: .plainText) }) {
                    let item = try await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier)
                    if let text = item as? String ?? (item as? Data).flatMap({ String(data: $0, encoding: .utf8) }) {
                        content.text.append(text)
                    }
                }
            } catch {
                // An item the source app can't hand over is left out; the rest still goes.
            }
        }
        return content
    }

    /// The provider's file is only valid inside its callback, so it is copied there.
    private static func file(_ provider: NSItemProvider, type: UTType) async throws -> SharedFile {
        let name = provider.suggestedName
        return try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(for: type, openInPlace: false) { url, _, error in
                guard let url else { return continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
                continuation.resume(with: Result { try copy(url, type: type, suggestedName: name) })
            }
        }
    }

    /// A bare file URL from another app.
    @concurrent private static func copied(_ url: URL) async throws -> SharedFile {
        try copy(url, type: UTType(filenameExtension: url.pathExtension))
    }

    /// Anything inside Digues' own containers (profiles, keys) is refused, so a shared item can't make the user send
    /// their own data. The temporary folder stays allowed: the system hands provider copies over there.
    nonisolated private static func isOwn(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        func inside(_ folder: URL?) -> Bool {
            guard let folder = folder?.resolvingSymlinksInPath().standardizedFileURL.path else { return false }
            return path == folder || path.hasPrefix(folder + "/")
        }
        let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.dev.ondori.Digues")
        return inside(group) || (inside(URL(filePath: NSHomeDirectory())) && !inside(FileManager.default.temporaryDirectory))
    }

    nonisolated private static func copy(_ source: URL, type: UTType?, suggestedName: String? = nil) throws -> SharedFile {
        guard !isOwn(source) else { throw CocoaError(.fileReadNoPermission) }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        // Folders, pipes and devices aren't attachments; a pipe would block the copy.
        guard (try? source.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else {
            throw CocoaError(.fileReadUnknown)
        }
        var name = source.lastPathComponent
        if let suggestedName, !suggestedName.isEmpty, (name as NSString).pathExtension.isEmpty || name.hasPrefix(".") {
            name = suggestedName + (type?.preferredFilenameExtension.map { "." + $0 } ?? "")
        }
        // The source app picks the name: only its last component stays, so the copy can't leave its folder.
        name = (name.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
        if [".", "..", "", "/"].contains(name) { name = "file" }
        let dir = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let viewtype = viewtype(for: type)
        // HEIC and other photo formats go as JPEG, like a photo picked in the app.
        if viewtype == "Image", let type, ![UTType.jpeg, .png, .webP].contains(where: type.conforms(to:)),
            let jpeg = UIImage(contentsOfFile: source.path)?.jpegData(compressionQuality: 0.9)
        {
            let target = dir.appending(path: ((name as NSString).deletingPathExtension) + ".jpg")
            try jpeg.write(to: target)
            return SharedFile(url: target, viewtype: viewtype, filename: target.lastPathComponent)
        }
        let target = dir.appending(path: name)
        try FileManager.default.copyItem(at: source, to: target)
        return SharedFile(url: target, viewtype: viewtype, filename: name)
    }

    nonisolated private static func viewtype(for type: UTType?) -> String {
        guard let type else { return "File" }
        if type.conforms(to: .gif) { return "Gif" }
        if type.conforms(to: .image) { return "Image" }
        if type.conforms(to: .movie) { return "Video" }
        return "File"
    }
}

enum ShareError: LocalizedError {
    case noProfile, nothingToSend

    var errorDescription: String? {
        switch self {
        case .noProfile: String(localized: "Open Digues and set up a profile first.")
        case .nothingToSend: String(localized: "Digues can’t send this content.")
        }
    }
}
