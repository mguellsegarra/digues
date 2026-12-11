import Chatmail

extension ChatListItem {
    /// Chats a forward or share can land in: not the device chat, a request or a channel someone else sends to.
    /// Core's forwarding flag is ignored when there is a search query, so every list filters again with this.
    // shortcut: an archived read-only list or left group still passes; ChatListItem can't tell them apart.
    nonisolated var canReceiveForward: Bool {
        !isDeviceTalk && !isContactRequest && chatType != "InBroadcast"
    }
}
