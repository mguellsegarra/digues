import AppKit
import Chatmail

@MainActor
enum ChatRecipientPicker {
    static func choices(client: any CoreClient, accountId: Int) async throws -> [ChatListItem] {
        // DC_GCL_FOR_FORWARDING (0x08) drops chats that can't receive; it skips the archive, fetched on its own.
        let active = try await client.getChatlistEntries(accountId: accountId, listFlags: 0x08)
        let archived = try await client.getChatlistEntries(accountId: accountId, listFlags: 1)
        let ids = (active + archived).filter { $0 > DeepLink.lastSpecialChatId }
        var chats: [ChatListItem] = []
        for start in stride(from: 0, to: ids.count, by: 100) {
            try Task.checkCancellation()
            let page = Array(ids[start..<min(ids.count, start + 100)])
            let found = try await client.getChatlistItemsByEntries(accountId: accountId, entries: page)
            chats += page.compactMap { id in
                guard case .chat(let item) = found[id], item.canReceiveForward else { return nil }
                return item
            }
        }
        return chats
    }

    /// With more than one of `profiles`, a second popup picks the profile whose chats are listed.
    static func present(
        _ choices: ChatRecipientChoices, profiles: [Profile] = [], in window: NSWindow, preview: String = "",
        choose: @escaping (_ accountId: Int, _ chatId: Int) -> Void
    ) {
        let sheet = NSAlert()
        sheet.messageText = String(localized: "Forward message")
        sheet.informativeText = preview
        let forward = sheet.addButton(withTitle: String(localized: "Forward"))
        sheet.addButton(withTitle: String(localized: "Cancel"))
        let picker = NSPopUpButton(frame: CGRect(x: 0, y: 0, width: 300, height: 26), pullsDown: false)
        picker.setAccessibilityLabel(String(localized: "Chats"))
        choices.onChange = { [weak picker, weak forward] in
            guard let picker else { return }
            picker.removeAllItems()
            for chat in choices.chats { picker.menu?.addItem(withTitle: chat.name, action: nil, keyEquivalent: "") }
            picker.selectItem(at: choices.chats.isEmpty ? -1 : 0)
            forward?.isEnabled = !choices.chats.isEmpty
        }
        choices.onChange()
        if profiles.count > 1 {
            let accounts = ProfilePopUp(frame: CGRect(x: 0, y: 34, width: 300, height: 26), pullsDown: false)
            accounts.setAccessibilityLabel(String(localized: "Profile"))
            for profile in profiles {
                accounts.menu?.addItem(withTitle: profile.name, action: nil, keyEquivalent: "").tag = profile.id
            }
            accounts.selectItem(withTag: choices.accountId)
            accounts.onSelect = { [weak accounts] in
                guard let id = accounts?.selectedTag(), id != choices.accountId else { return }
                choices.show(id)
            }
            let stack = NSView(frame: CGRect(x: 0, y: 0, width: 300, height: 60))
            stack.addSubview(accounts)
            stack.addSubview(picker)
            sheet.accessoryView = stack
        } else {
            sheet.accessoryView = picker
        }
        sheet.beginSheetModal(for: window) { response in
            choices.cancel()
            guard response == .alertFirstButtonReturn, choices.chats.indices.contains(picker.indexOfSelectedItem) else {
                return
            }
            choose(choices.accountId, choices.chats[picker.indexOfSelectedItem].id)
        }
    }
}

/// The forward sheet's profile and its chats; switching profile drops the list and any load still running for the old one.
@MainActor
final class ChatRecipientChoices {
    private let client: any CoreClient
    private(set) var accountId: Int
    private(set) var chats: [ChatListItem]
    var onChange: () -> Void = {}
    private var loading: Task<Void, Never>?

    init(client: any CoreClient, accountId: Int, chats: [ChatListItem]) {
        self.client = client
        self.accountId = accountId
        self.chats = chats
    }

    @discardableResult func show(_ accountId: Int) -> Task<Void, Never> {
        loading?.cancel()
        self.accountId = accountId
        chats = []
        onChange()
        let task = Task { [weak self, client] in
            // A failed read leaves the list empty and Forward disabled; the user can pick another profile.
            let found = try? await ChatRecipientPicker.choices(client: client, accountId: accountId)
            guard let self, !Task.isCancelled, self.accountId == accountId, let found else { return }
            chats = found
            onChange()
        }
        loading = task
        return task
    }

    func cancel() { loading?.cancel() }
}

private final class ProfilePopUp: NSPopUpButton {
    var onSelect: () -> Void = {}

    override init(frame: NSRect, pullsDown: Bool) {
        super.init(frame: frame, pullsDown: pullsDown)
        target = self
        action = #selector(selected)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func selected() { onSelect() }
}
