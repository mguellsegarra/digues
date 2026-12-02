import Chatmail
import Observation

/// The core's connection state of the open profile, shown in the chat header in place of the peer status.
@MainActor @Observable
final class ConnectionStatus {
    static let shared = ConnectionStatus()
    private(set) var connection: ChatListStore.Connection?
    private var task: Task<Void, Never>?

    func refresh(client: any CoreClient, accountId: Int) {
        task?.cancel()
        task = Task {
            let value: Int
            do { value = try await client.getConnectivity(accountId: accountId) } catch { return }
            let next = ChatListStore.Connection(connectivity: value)
            // Short drops while online don't flash the header.
            if connection == nil, next != nil {
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            connection = next
        }
    }
}
