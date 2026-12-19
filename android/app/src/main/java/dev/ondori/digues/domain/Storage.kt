package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import java.io.File
import kotlinx.coroutines.*

internal enum class StorageKind {
    Media, Audio, Files, Apps, Messages, Cache;

    companion object {
        fun forType(type: String) = when (type) {
            "Image", "Gif", "Video" -> Media
            "Audio", "Voice" -> Audio
            "File", "Vcard" -> Files
            "Webxdc" -> Apps
            else -> Messages
        }
    }
}

internal data class StoredAttachment(
    val key: MessageKey, val chatId: Long, val path: String, val name: String?,
    val type: String, val bytes: Long, val timestamp: Long
) {
    val kind get() = StorageKind.forType(type)
}

internal data class StorageItem(
    val file: StoredAttachment, val chat: ChatListItem, val messages: List<MessageKey>, val multipleChats: Boolean
)

internal data class StorageUsage(
    val account: Long, val sizes: Map<StorageKind, Long>, val chats: List<Pair<ChatListItem, Long>>,
    val items: List<StorageItem>
) {
    val total = sizes.values.sum()

    fun review(kind: StorageKind?, chatId: Long?) = items.filter {
        (kind == null || it.file.kind == kind) && (chatId == null || it.chat.id == chatId && !it.multipleChats)
    }

    fun deletionIds(confirmed: List<StorageItem>, chatId: Long?): List<Long> {
        require(confirmed.isNotEmpty())
        val allowed = review(null, chatId).associateBy { it.file.key }
        return confirmed.flatMap { item ->
            require(item.file.key.accountId == account && allowed[item.file.key] == item)
            item.messages.map { it.messageId }
        }.distinct()
    }

    companion object {
        fun measure(
            account: Long, accountBytes: Long, cacheBytes: Long,
            files: List<StoredAttachment>, chats: Map<Long, ChatListItem>
        ): StorageUsage {
            require(accountBytes >= 0 && cacheBytes >= 0 && files.all { it.key.accountId == account })
            val sizes = StorageKind.entries.associateWith { 0L }.toMutableMap()
            val byChat = mutableMapOf<Long, Long>()
            val items = mutableListOf<StorageItem>()
            for (copies in files.filter { it.bytes > 0 }.groupBy { it.path }.values) {
                val newest = copies.maxBy { it.key.messageId }
                val bytes = newest.bytes
                sizes[newest.kind] = sizes.getValue(newest.kind) + bytes
                byChat[newest.chatId] = (byChat[newest.chatId] ?: 0L) + bytes
                val chat = chats[newest.chatId] ?: continue
                if (copies.any { copy ->
                        val owner = chats[copy.chatId]
                        owner == null || owner.isSelfTalk || owner.isDeviceTalk || copy.kind == StorageKind.Messages
                    }) continue
                items += StorageItem(newest, chat, copies.map { it.key }.sortedBy { it.messageId },
                    multipleChats = copies.any { it.chatId != newest.chatId })
            }
            val remainder = (accountBytes - sizes.values.sum()).coerceAtLeast(0)
            sizes[StorageKind.Messages] = sizes.getValue(StorageKind.Messages) + remainder
            sizes[StorageKind.Cache] = cacheBytes
            return StorageUsage(account, sizes, byChat.mapNotNull { (id, bytes) -> chats[id]?.let { it to bytes } }
                .sortedByDescending { it.second }, items.sortedWith(compareByDescending<StorageItem> { it.file.bytes }
                    .thenByDescending { it.file.key.messageId }))
        }
    }
}

internal fun warnBeforeDelete(current: Long, target: Long): Boolean =
    target > 0 && (current == 0L || target < current)

internal suspend fun CoreClient.storageUsage(account: Long, cacheBytes: Long): StorageUsage = withContext(Dispatchers.IO) {
    val root = File(rpc<String>("get_blob_dir", account)).canonicalFile
    val paths = mutableMapOf<String, Long>()
    val attachments = mutableListOf<StoredAttachment>()
    for ((a, b, c) in listOf(
        Triple("Image", "Gif", "Video"), Triple("Audio", "Voice", "Sticker"), Triple("File", "Vcard", "Webxdc")
    )) {
        val ids = rpc<List<Long>>("get_chat_media", account, null, a, b, c)
        for (page in ids.chunked(200)) {
            ensureActive()
            val messages = getMessages(account, page)
            for (id in page) {
                val m = requireNotNull((messages[id] as? MessageResult.Message)?.message)
                val path = m.file?.takeUnless { m.needsDownload } ?: continue
                val bytes = paths.getOrPut(path) {
                    val file = File(path).canonicalFile
                    if (file.parentFile == root && file.isFile) file.length() else 0L
                }
                if (bytes > 0) attachments += StoredAttachment(MessageKey(account, id), m.chatId, path, m.fileName,
                    m.viewType, bytes, m.timestamp)
            }
        }
    }
    val chats = mutableMapOf<Long, ChatListItem>()
    for (page in attachments.map { it.chatId }.distinct().chunked(200)) {
        getChatlistItemsByEntries(account, page).forEach { (id, entry) ->
            if (entry is ChatListEntry.Chat) chats[id] = entry.item
        }
    }
    StorageUsage.measure(account, rpc("get_account_file_size", account), cacheBytes, attachments, chats)
}
