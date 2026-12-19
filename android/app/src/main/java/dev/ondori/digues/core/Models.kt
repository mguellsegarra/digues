package dev.ondori.digues.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject

@Serializable
internal data class ChatKey(val accountId: Long, val chatId: Long)

internal data class ContactKey(val accountId: Long, val contactId: Long)

@Serializable
internal data class MessageKey(val accountId: Long, val messageId: Long)

@Serializable
internal data class AccountInfo(
    val id: Long, val kind: String, val displayName: String? = null, val profileImage: String? = null,
    val color: String? = null, val privateTag: String? = null
)

@Serializable
internal data class ChatListItem(
    val id: Long, val name: String, val color: String, val chatType: String,
    val avatarPath: String? = null, val lastUpdated: Long? = null,
    val summaryText1: String = "", val summaryText2: String = "", val summaryStatus: Int = 0,
    val freshMessageCounter: Int = 0, val isGroup: Boolean = false, val isDeviceTalk: Boolean = false,
    val isSelfTalk: Boolean = false, val isArchived: Boolean = false, val isPinned: Boolean = false,
    val isMuted: Boolean = false, val isContactRequest: Boolean = false, val isEncrypted: Boolean = false,
    val lastMessageId: Long? = null, val lastMessageType: String? = null, val dmChatContact: Long? = null,
    val freshness: String? = null, val isSendingLocation: Boolean = false,
    val lastPlace: Boolean = false, val lastPoll: Boolean = false
)

internal sealed interface ChatListEntry {
    data class Chat(val item: ChatListItem) : ChatListEntry
    data class ArchiveLink(val freshMessageCounter: Int) : ChatListEntry
    data class Error(val error: String) : ChatListEntry
}

@Serializable
internal data class ChatInfo(
    val id: Long, val name: String, val chatType: String, val color: String,
    val profileImage: String? = null, val archived: Boolean = false, val pinned: Boolean = false,
    val isMuted: Boolean = false, val isSelfTalk: Boolean = false, val isDeviceChat: Boolean = false,
    val isContactRequest: Boolean = false, val isEncrypted: Boolean = false,
    val freshMessageCounter: Int? = null, val contactIds: List<Long>? = null, val canSend: Boolean? = null,
    val ephemeralTimer: Long? = null, val selfInGroup: Boolean? = null, val freshness: String? = null,
    val pastContactIds: List<Long>? = null
)

@Serializable
internal data class ContactInfo(
    val id: Long, val displayName: String, val address: String, val color: String,
    val profileImage: String? = null, val status: String = "", val lastSeen: Long = 0,
    val isBlocked: Boolean = false, val isKeyContact: Boolean = false, val isBot: Boolean = false,
    val e2eeAvail: Boolean = false, val name: String = "", val authName: String = ""
)

@Serializable
internal data class ChatMessage(
    val id: Long, val chatId: Long, val fromId: Long, val text: String, val state: Int,
    val timestamp: Long, val sortTimestamp: Long, val receivedTimestamp: Long, val sender: ContactInfo,
    val viewType: String, val overrideSenderName: String? = null, val file: String? = null,
    val fileName: String? = null, val fileMime: String? = null, val dimensionsWidth: Int = 0, val dimensionsHeight: Int = 0,
    val quote: MessageQuote? = null, val reactions: MessageReactions? = null, val isInfo: Boolean = false,
    val systemMessageType: String = "", val parentId: Long? = null, val isEdited: Boolean = false,
    val isForwarded: Boolean = false, val duration: Int = 0, val fileBytes: Long = 0,
    val downloadState: String? = null, val error: String? = null, val hasLocation: Boolean = false,
    val isPinned: Boolean = false, val hasHtml: Boolean = false, val subject: String = "",
    val isBot: Boolean = false, val showPadlock: Boolean = false, val vcardContact: JsonObject? = null,
    val originalMsgId: Long? = null, val savedMessageId: Long? = null, val webxdcHref: String? = null
) {
    val isOutgoing get() = fromId == 1L
    val needsDownload get() = downloadState != null && downloadState != "Done"
    val canDownload get() = downloadState == "Available" || downloadState == "Failure"
    val downloading get() = downloadState == "InProgress"
    val transferable get() = canDownload || downloading
    val senderName get() = overrideSenderName ?: sender.displayName
}

@Serializable
internal data class MessageQuote(
    val kind: String, val text: String, val messageId: Long? = null, val chatId: Long? = null,
    val authorDisplayName: String? = null, val authorDisplayColor: String? = null,
    val overrideSenderName: String? = null, val image: String? = null,
    val isForwarded: Boolean = false, val viewType: String? = null
)

@Serializable
internal data class MessageReactions(
    val reactions: List<Reaction>, val reactionsByContact: Map<Long, List<String>> = emptyMap()
)

@Serializable
internal data class Reaction(val emoji: String, val count: Int, val isFromSelf: Boolean)

internal sealed interface MessageResult {
    data class Message(val message: ChatMessage) : MessageResult
    data class Error(val error: String) : MessageResult
}

@Serializable
internal data class MessageData(
    val text: String? = null, val viewtype: String? = null, val file: String? = null,
    val filename: String? = null, val quotedMessageId: Long? = null, val location: List<Double>? = null,
    val html: String? = null, val quotedText: String? = null
)

@Serializable
internal data class TransportAddress(val addr: String)

@Serializable
internal class TransportLogin(
    val addr: String, val password: String, val imapServer: String? = null,
    val imapUser: String? = null, val imapPort: Int? = null, val imapSecurity: SocketSecurity? = null,
    val imapFolder: String? = null, val smtpServer: String? = null, val smtpUser: String? = null,
    val smtpPassword: String? = null, val smtpPort: Int? = null, val smtpSecurity: SocketSecurity? = null,
    val certificateChecks: CertificateChecks? = null
) {
    @Serializable
    enum class SocketSecurity {
        @SerialName("automatic") Automatic, @SerialName("ssl") Ssl, @SerialName("starttls") StartTls, @SerialName("plain") Plain
    }

    @Serializable
    enum class CertificateChecks {
        @SerialName("automatic") Automatic, @SerialName("strict") Strict,
        @SerialName("acceptInvalidCertificates") AcceptInvalidCertificates
    }

    init {
        require(imapPort == null || imapPort in 0..65535)
        require(smtpPort == null || smtpPort in 0..65535)
    }
}

@Serializable
internal data class QRResult(
    val kind: String, val domain: String? = null, val address: String? = null, val text: String? = null,
    val url: String? = null, @SerialName("contact_id") val contactId: Long? = null,
    val name: String? = null, val grpname: String? = null, val draft: String? = null,
    val host: String? = null, val port: Int? = null
)

@Serializable
internal data class LocationPoint(
    val locationId: Long, val isIndependent: Boolean, val latitude: Double, val longitude: Double,
    val accuracy: Double, val timestamp: Long, val contactId: Long, val msgId: Long, val chatId: Long,
    val marker: String? = null
)
