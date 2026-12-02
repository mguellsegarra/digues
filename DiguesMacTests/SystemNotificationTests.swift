import Foundation
import Testing

@testable import Digues

@MainActor @Suite(.serialized)
struct SystemNotificationTests {
    /// macOS posts the midnight day change on a background queue; observers must hop to the main actor, not trap.
    @Test(arguments: [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange, .NSSystemClockDidChange])
    func systemChangesPostedOffTheMainThreadDoNotTrap(name: Notification.Name) async {
        let history = ChatHistoryView(store: ChatStore(client: FakeChatCore(), accountId: 1, chatId: 10))
        history.bind()
        MacChatAppearance.shared.start()
        await Task.detached { NotificationCenter.default.post(name: name, object: nil) }.value
        await Task.yield()
    }
}
