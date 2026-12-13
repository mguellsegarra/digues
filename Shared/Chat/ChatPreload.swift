import Chatmail
import Foundation

/// A chat opened from a list loads before it is pushed: the push's first frame then shows the final header and
/// history, and the history's first layout doesn't hold the main thread while the bars morph.
@MainActor enum ChatPreload {
    /// Every route owns its store. After the time limit the same store keeps loading on screen.
    static func load(
        _ client: any CoreClient, accountId: Int, chatId: Int, including messageId: Int? = nil,
        timeout: Duration = .milliseconds(150)
    ) async -> ChatStore {
        let store = ChatStore(client: client, accountId: accountId, chatId: chatId, including: messageId)
        store.opensAtFirstUnread = messageId == nil
        await run(store.loadNow, timeout: timeout)
        return store
    }

    /// Desktop swaps a whole pane at once. Subscribe before loading and wait for its complete first frame.
    static func load(_ store: ChatStore) async {
        await store.loadNow()
    }

    /// Runs `work` and returns when it ends or `timeout` passed, whichever comes first; the work goes on after.
    static func run(_ work: @escaping @MainActor () async -> Void, timeout: Duration = .milliseconds(150)) async {
        let race = Race()
        await withCheckedContinuation { continuation in
            race.continuation = continuation
            race.timer = Task {
                try? await Task.sleep(for: timeout); race.finish()
            }
            Task {
                await work(); race.finish()
            }
        }
    }

    /// Resumes the waiting tap once, for whichever of load and timeout ends first.
    @MainActor private final class Race {
        var continuation: CheckedContinuation<Void, Never>?
        var timer: Task<Void, Never>?
        func finish() {
            timer?.cancel()
            continuation?.resume()
            continuation = nil
        }
    }
}
