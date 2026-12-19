package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import kotlinx.serialization.Serializable
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull

internal data class MessageRoute(val chat: ChatKey, val messageId: Long, val webxdc: Long? = null, val href: String? = null) {
    val account get() = chat.accountId
    val message get() = MessageKey(account, messageId)
    val tag get() = "chat/$account/${chat.chatId}"
    val uri get() = "digues-private://message/$account/${chat.chatId}/$messageId"

    companion object {
        private val pattern = Regex("digues-private://message/([0-9]{1,10})/([0-9]{1,10})/([0-9]{1,10})")
        fun parse(source: String?): MessageRoute? {
            val result = pattern.matchEntire(source ?: return null) ?: return null
            val (account, chat, message) = result.groupValues.drop(1).map { it.toLong() }
            if (account !in 1..4294967295L || chat !in 10..4294967295L || message !in 10..4294967295L) return null
            return MessageRoute(ChatKey(account, chat), message)
        }
    }
}

@Serializable
internal data class NotificationInfo(
    val chatId: Long, val accountId: Long, val id: Long, val chatName: String,
    val summaryPrefix: String? = null, val summaryText: String
)

internal suspend fun CoreClient.shouldNotify(route: MessageRoute, chat: ChatInfo, message: ChatMessage): Boolean {
    if (chat.id != route.chat.chatId || message.chatId != chat.id || message.id != route.messageId) return false
    if (!chat.isMuted) return true
    if (!chat.group || getConfig(route.account, "ui.mute_mentions_if_muted") == "1") return false
    val quoted = message.quote?.messageId ?: return false
    val source = getMessage(MessageKey(route.account, quoted))
    return source.chatId == chat.id && source.isOutgoing
}

internal suspend fun CoreClient.markThrough(route: MessageRoute) {
    val ids = getMessageIds(route.chat)
    val cutoff = ids.indexOf(route.messageId)
    if (cutoff < 0) return
    // Intersect in history order. Imported messages can have larger IDs than the latest arrival.
    val fresh = rpc<List<Long>>("get_fresh_msgs", route.account).toHashSet()
    val unread = if (route.messageId in fresh) {
        ids.subList(0, cutoff + 1).filter(fresh::contains)
    } else {
        // The global fresh list excludes muted groups, even if a reply was allowed to alert.
        val first = rpc<Long?>("get_first_unread_message_of_chat", route.account, route.chat.chatId)
            ?.let(ids::indexOf)?.takeIf { it in 0..cutoff } ?: cutoff
        ids.subList(first, cutoff + 1)
    }
    for (batch in unread.chunked(256)) markseenMsgs(route.account, batch)
}

private suspend fun CoreClient.replyText(route: MessageRoute, message: String): String {
    val text = message.trim()
    require(text.isNotEmpty())
    val target = getFullChatById(route.chat)
    require(target.id == route.chat.chatId && target.allowsReply)
    val source = getMessage(route.message)
    require(source.chatId == target.id && source.id == route.messageId)
    return text
}

internal suspend fun CoreClient.sendReply(route: MessageRoute, message: String): Long =
    sendMsg(route.chat, MessageData(text = replyText(route, message)))

internal suspend fun CoreClient.saveFailedReply(
    route: MessageRoute, message: String, drafts: DraftFiles, active: () -> Boolean
): Boolean = drafts.lock.withLock {
    if (!active()) return@withLock false
    val text = replyText(route, message)
    if (getDraft(route.chat) != null || !active()) return@withLock false
    setDraft(route.chat, text, null)
    true
}

internal suspend fun awaitBackgroundDelivery(needed: () -> Boolean, drained: suspend () -> Boolean?) {
    withTimeoutOrNull(4_000L) {
        while (needed() && drained() != true) delay(300L)
    }
}
