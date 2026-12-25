import Chatmail
import Foundation
import Observation

@MainActor @Observable
final class ChatSearch {
    struct Filter: Hashable {
        var query: String
        var senderId: Int?
        var isEmpty: Bool { query.isEmpty && senderId == nil }
    }

    var query = ""
    var sender: PeerContact?
    var filter: Filter { Filter(query: query.trimmingCharacters(in: .whitespacesAndNewlines), senderId: sender?.id) }
    var showsList = false {
        didSet { if !showsList { listDestination = nil } }
    }
    private var listDestination: (id: Int, filter: Filter)?
    private(set) var resolved: Filter?
    private(set) var ids: [Int] = [] { didSet { matchedIds = Set(ids) } }
    private(set) var matchedIds: Set<Int> = []
    private(set) var index = 0
    private var failure: (filter: Filter, revision: Int, message: String)?
    var error: String? { failure.flatMap { $0.filter == filter && $0.revision == revision ? $0.message : nil } }
    private(set) var revision = 0
    private var resolvedRevision = 0
    // A nil set invalidates every cached result after a batch change or an event overflow.
    private var dirtyMessages: Set<Int>? = []
    /// Who sent each message already read: it never changes, so a new message doesn't mean reading the chat again.
    @ObservationIgnored private var senders: [Int: Int] = [:]
    var selected: Int? { ids.indices.contains(index) ? ids[index] : nil }
    var isCurrent: Bool { resolved == filter && resolvedRevision == revision && error == nil }
    private(set) var listMessages: [ChatMessage] = []
    private(set) var cursor = 0
    private(set) var pageError: String?
    private(set) var pageRetry = 0
    @ObservationIgnored var listScrollY: CGFloat = 0

    // A cold list stays behind the conversation until its first screenful is ready.
    var listReady: Bool { listMessages.count >= min(ids.count, 12) || cursor == ids.count || pageError != nil }

    func handle(_ event: CoreEvent, accountId: Int, chatId: Int) {
        guard !filter.isEmpty else { return }
        switch event.kind {
        case .overflow:
            dirtyMessages = nil
        case .msgsChanged, .incomingMsg:
            guard event.contextId == accountId, event.chatId == chatId || event.chatId == 0 else { return }
            if let id = event.msgId, id > 0 { dirtyMessages?.insert(id) } else { dirtyMessages = nil }
        default: return
        }
        revision += 1
    }

    func resolve(
        _ client: any CoreClient, accountId: Int, chatId: Int, knownMessages: [ChatMessage] = []
    ) async -> Int? {
        let request = filter, version = revision
        guard !request.isEmpty else {
            replace([], knownMessages: [])
            resolved = nil
            failure = nil
            dirtyMessages = []
            resolvedRevision = version
            showsList = false
            return nil
        }
        do {
            try await Task.sleep(for: .milliseconds(200))
            let candidates: [Int]
            if request.query.isEmpty {
                candidates = try await client.getMessageIds(accountId: accountId, chatId: chatId).reversed()
            } else {
                candidates = try await MessageSearch.ids(client, accountId: accountId, query: request.query, chatId: chatId)
            }
            var matches = candidates
            if let senderId = request.senderId {
                let unread = candidates.filter { senders[$0] == nil }
                for start in stride(from: 0, to: unread.count, by: 100) {
                    try Task.checkCancellation()
                    let page = Array(unread[start..<min(start + 100, unread.count)])
                    for message in try await MessageSearch.messages(client, accountId: accountId, ids: page) {
                        senders[message.id] = message.fromId
                    }
                }
                matches = candidates.filter { senders[$0] == senderId }
            }
            var known = knownMessages
            if resolvedRevision != version {
                let cached = Set((listMessages + knownMessages).map(\.id))
                let displayed = Set(matches.prefix(listMessages.count))
                let dirty = matches.filter { id in
                    cached.contains(id) ? (dirtyMessages?.contains(id) ?? true) : displayed.contains(id)
                }
                for start in stride(from: 0, to: dirty.count, by: 100) {
                    try Task.checkCancellation()
                    let page = Array(dirty[start..<min(start + 100, dirty.count)])
                    known += try await MessageSearch.messages(client, accountId: accountId, ids: page)
                }
            }
            if showsList, resolved != request {
                let cached = Set((listMessages + known).map(\.id))
                let missing = matches.prefix(12).filter { !cached.contains($0) }
                known += try await MessageSearch.messages(client, accountId: accountId, ids: Array(missing))
            }
            guard !Task.isCancelled, filter == request, version == revision else { return nil }
            if resolved != request { listScrollY = 0 }
            let previous = selected
            replace(matches, knownMessages: known, refreshing: resolvedRevision != version)
            index =
                previous.flatMap { id in
                    matches.firstIndex(of: id) ?? matches.lastIndex { $0 >= id }
                } ?? 0
            resolved = request
            resolvedRevision = version
            dirtyMessages = []
            failure = nil
            return selected
        } catch {
            guard !Task.isCancelled, filter == request, version == revision else { return nil }
            failure = (request, version, error.localizedDescription)
            return nil
        }
    }

    private func replace(_ matches: [Int], knownMessages: [ChatMessage], refreshing: Bool = false) {
        pageError = nil
        guard ids != matches || refreshing || (showsList && !listReady && !knownMessages.isEmpty) else { return }
        let known = Dictionary((listMessages + knownMessages).map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        listMessages = matches.prefix { known[$0] != nil }.compactMap { known[$0] }
        cursor = listMessages.count
        ids = matches
    }

    func loadPage(_ client: any CoreClient, accountId: Int) async {
        let request = resolved, version = revision, start = cursor, end = min(start + 40, ids.count)
        guard isCurrent, start < end else { return }
        do {
            let found = try await MessageSearch.messages(client, accountId: accountId, ids: Array(ids[start..<end]))
            guard !Task.isCancelled, isCurrent, resolved == request, revision == version, cursor == start else { return }
            listMessages += found
            cursor = end
            pageError = nil
        } catch {
            guard !Task.isCancelled, isCurrent, resolved == request, revision == version else { return }
            pageError = error.localizedDescription
        }
    }

    func retryPage() {
        pageError = nil
        pageRetry += 1
    }

    func choose(_ index: Int) -> Int? {
        guard isCurrent, ids.indices.contains(index) else { return nil }
        self.index = index
        let id = ids[index]
        if showsList { listDestination = (id, filter) }
        return id
    }

    func didShowMessage(_ id: Int) {
        guard let destination = listDestination, destination.id == id else { return }
        listDestination = nil
        if destination.filter == filter, selected == id { showsList = false }
    }

    static func firstMessage(
        _ client: any CoreClient, accountId: Int, chatId: Int, onDay date: Date,
        calendar: Calendar = .current
    ) async throws -> Int? {
        guard
            let id = try await firstMessage(
                client, accountId: accountId, chatId: chatId, onOrAfter: calendar.startOfDay(for: date))
        else { return nil }
        let message = try await client.getMessage(accountId: accountId, messageId: id)
        return calendar.isDate(message.sortDate, inSameDayAs: date) ? id : nil
    }

    /// Core orders chat ids by sort timestamp, so a date jump only needs one message from each half of the interval.
    static func firstMessage(_ client: any CoreClient, accountId: Int, chatId: Int, onOrAfter date: Date) async throws -> Int? {
        let ids = try await client.getMessageIds(accountId: accountId, chatId: chatId)
        var lower = 0
        var upper = ids.count
        while lower < upper {
            try Task.checkCancellation()
            let middle = lower + (upper - lower) / 2
            let message = try await client.getMessage(accountId: accountId, messageId: ids[middle])
            if message.sortDate < date { lower = middle + 1 } else { upper = middle }
        }
        return lower < ids.count ? ids[lower] : ids.last
    }
}
