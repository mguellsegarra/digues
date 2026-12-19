package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

internal val ChatListItem.canReceiveForward get() = !isDeviceTalk && !isContactRequest && chatType != "InBroadcast"

internal suspend fun CoreClient.shareDestinations(account: Long, query: String): List<ChatListItem> {
    val ids = getChatlistEntries(account, 8 or 2, query.trim().ifEmpty { null }).take(200)
    if (ids.isEmpty()) return emptyList()
    val chats = getChatlistItemsByEntries(account, ids)
    return ids.mapNotNull { (chats[it] as? ChatListEntry.Chat)?.item?.takeIf(ChatListItem::canReceiveForward) }
}

internal fun shareMessages(comment: String, text: List<String>, files: List<MessageData>): List<MessageData> {
    val caption = (listOf(comment) + text).map(String::trim).filter(String::isNotEmpty).joinToString("\n")
    if (files.isEmpty()) return if (caption.isEmpty()) emptyList() else listOf(MessageData(text = caption))
    if (caption.isEmpty()) return files
    return files.dropLast(1) + files.last().copy(text = caption)
}

internal class ShareBatch(recipients: List<ChatKey>, private val messages: List<MessageData>) {
    private val targets = recipients.distinct()
    private val mutex = Mutex()
    private var next = 0

    init {
        require(targets.isNotEmpty() && messages.isNotEmpty())
        require(targets.all { it.chatId > 9 && it.accountId == targets.first().accountId })
    }

    val remaining get() = targets.size * messages.size - next

    suspend fun deliver(client: CoreClient, progress: (Int) -> Unit = {}) = mutex.withLock {
        while (remaining > 0) {
            val chat = targets[next / messages.size]
            val target = client.getFullChatById(chat)
            require(target.id == chat.chatId && target.allowsReply)
            while (true) {
                val index = next % messages.size
                client.sendMsg(chat, messages[index])
                next++
                progress(remaining)
                if (index == messages.lastIndex) break
            }
        }
    }
}
