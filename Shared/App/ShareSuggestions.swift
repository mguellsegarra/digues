import Foundation
import Intents

/// The system share sheet suggests the chats the user writes to, from these donations; picking one opens the share
/// extension with that chat already selected.
enum ShareSuggestions {
    /// Same format as a notification's thread, so a donation and its banners describe one conversation.
    nonisolated static func conversation(accountId: Int, chatId: Int) -> String { "\(accountId)-\(chatId)" }

    /// The profile and chat of a suggestion the user picked, or nil for anything else.
    nonisolated static func chat(in conversation: String?) -> (accountId: Int, chatId: Int)? {
        let parts = conversation?.split(separator: "-") ?? []
        guard parts.count == 2, let accountId = Int(parts[0]), let chatId = Int(parts[1]) else { return nil }
        return (accountId, chatId)
    }

    /// Every donation about one chat, sent or received, so deleting the chat can take them all.
    nonisolated static func group(accountId: Int, chatId: Int) -> String { "account-\(accountId)-chat-\(chatId)" }

    @concurrent static func donateSent(accountId: Int, chatId: Int, name: String, isGroup: Bool, imagePath: String?) async {
        let id = conversation(accountId: accountId, chatId: chatId)
        let image = imagePath.flatMap { try? Data(contentsOf: URL(filePath: $0)) }.map { INImage(imageData: $0) }
        let person = INPerson(
            personHandle: INPersonHandle(value: id, type: .unknown), nameComponents: nil, displayName: name,
            image: isGroup ? nil : image, contactIdentifier: nil, customIdentifier: id)
        let intent = INSendMessageIntent(
            recipients: [person], outgoingMessageType: .outgoingMessageText, content: nil,
            speakableGroupName: isGroup ? INSpeakableString(spokenPhrase: name) : nil, conversationIdentifier: id,
            serviceName: nil, sender: nil, attachments: nil)
        #if os(iOS)
            if isGroup { intent.setImage(image, forParameterNamed: \.speakableGroupName) }
        #endif
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .outgoing
        // Deleting the chat or the profile takes the suggestion with it (see AppModel+Notifications).
        interaction.groupIdentifier = group(accountId: accountId, chatId: chatId)
        // Without the donation the share sheet just doesn't suggest this chat.
        try? await interaction.donate()
    }
}
