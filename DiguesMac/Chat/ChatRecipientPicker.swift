import AppKit
import Chatmail

@MainActor
enum ChatRecipientPicker {
    static func choices(client: any CoreClient, accountId: Int) async throws -> [ChatListItem] {
        let active = try await client.getChatlistEntries(accountId: accountId)
        let archived = try await client.getChatlistEntries(accountId: accountId, listFlags: 1)
        let ids = (active + archived).filter { $0 > DeepLink.lastSpecialChatId }
        var chats: [ChatListItem] = []
        for start in stride(from: 0, to: ids.count, by: 100) {
            try Task.checkCancellation()
            let page = Array(ids[start..<min(ids.count, start + 100)])
            let found = try await client.getChatlistItemsByEntries(accountId: accountId, entries: page)
            chats += page.compactMap { id in
                guard case .chat(let item) = found[id], !item.isDeviceTalk, !item.isContactRequest else { return nil }
                return item
            }
        }
        return chats
    }

    static func present(_ options: [ChatListItem], in window: NSWindow, preview: String = "", choose: @escaping (Int) -> Void) {
        let sheet = NSAlert()
        sheet.messageText = String(localized: "Forward message")
        sheet.informativeText = preview
        sheet.addButton(withTitle: String(localized: "Forward")).isEnabled = !options.isEmpty
        sheet.addButton(withTitle: String(localized: "Cancel"))
        let picker = NSPopUpButton(frame: CGRect(x: 0, y: 0, width: 300, height: 26), pullsDown: false)
        for chat in options { picker.menu?.addItem(withTitle: chat.name, action: nil, keyEquivalent: "") }
        picker.selectItem(at: 0)
        picker.setAccessibilityLabel(String(localized: "Chats"))
        sheet.accessoryView = picker
        sheet.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn, options.indices.contains(picker.indexOfSelectedItem) else {
                return
            }
            choose(options[picker.indexOfSelectedItem].id)
        }
    }
}
