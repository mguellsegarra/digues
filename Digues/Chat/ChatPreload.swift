import Chatmail

/// A chat opened from a list loads before it is pushed: the push's first frame then shows the final header and
/// history, and the history's first layout doesn't hold the main thread while the bars morph.
@MainActor enum ChatPreload {
    private struct Key: Hashable { let accountId: Int, chatId: Int }
    private static var loaded: [Key: ChatStore] = [:]

    /// Returns when the chat has loaded or `timeout` passed, whichever comes first. A tap waits at most `timeout`;
    /// a slower chat is pushed anyway and finishes loading on screen (its header shows the list row meanwhile).
    static func load(_ client: any CoreClient, accountId: Int, chatId: Int,
                     timeout: Duration = .milliseconds(150)) async {
        let store = ChatStore(client: client, accountId: accountId, chatId: chatId)
        loaded[Key(accountId: accountId, chatId: chatId)] = store
        let race = Race()
        await withCheckedContinuation { continuation in
            race.continuation = continuation
            Task { await store.loadNow(); race.finish() }
            Task { try? await Task.sleep(for: timeout); race.finish() }
        }
    }

    /// The store `load` filled for this chat, handed over once.
    static func take(accountId: Int, chatId: Int) -> ChatStore? {
        loaded.removeValue(forKey: Key(accountId: accountId, chatId: chatId))
    }

    /// Resumes the waiting tap once, for whichever of load and timeout ends first.
    @MainActor private final class Race {
        var continuation: CheckedContinuation<Void, Never>?
        func finish() {
            continuation?.resume()
            continuation = nil
        }
    }
}
