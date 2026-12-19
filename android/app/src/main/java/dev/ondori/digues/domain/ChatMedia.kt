package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal enum class MediaShelf(val types: List<String>) {
    Stickers(listOf("Sticker", "File")), Gifs(listOf("Gif"));

    fun accepts(message: ChatMessage) = !message.needsDownload && !message.file.isNullOrBlank() &&
        when (this) {
            Stickers -> message.viewType == "Sticker" || StickerFiles.looksAnimated(message)
            Gifs -> message.viewType == "Gif"
        }
}

// Bound each type separately so a run of ordinary files cannot push stickers off the shelf.
internal suspend fun CoreClient.recentMedia(account: Long, shelf: MediaShelf, limit: Int = 60, favorites: List<Long> = emptyList()) =
    withContext(Dispatchers.Default) {
        require(limit in 1..60)
        val candidates = mutableListOf<ChatMessage>()
        for (type in shelf.types) {
            val ids = rpc<List<Long>>("get_chat_media", account, null, type, null, null).takeLast(limit * 2).asReversed()
            if (ids.isEmpty()) continue
            val messages = getMessages(account, ids)
            for (id in ids) {
                val m = (messages[id] as? MessageResult.Message)?.message ?: continue
                if (m.id == id && m.viewType == type && shelf.accepts(m)) candidates.add(m)
            }
        }
        val saved = if (shelf == MediaShelf.Gifs) favorites.take(60).distinct() else emptyList()
        val resolved = if (saved.isEmpty()) emptyMap() else getMessages(account, saved)
        val preferred = saved.mapNotNull { id ->
            (resolved[id] as? MessageResult.Message)?.message?.takeIf { it.id == id && shelf.accepts(it) }
        }.distinctBy { it.file }
        val ordered = candidates.sortedWith(compareByDescending<ChatMessage> { it.timestamp }.thenByDescending { it.id })
            .distinctBy { it.file }.take(limit)
        (preferred + ordered).distinctBy { it.file }
    }
