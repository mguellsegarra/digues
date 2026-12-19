package dev.ondori.digues.media

import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import java.io.File

internal data class ChatClip(val source: ChatMessage, val file: MediaFile) {
    val key = MessageKey(file.account, source.id)

    fun payload(): MessageData {
        val name = source.fileName?.takeIf { it.isNotBlank() } ?: File(file.path).name
        val filename = if (file.tgs && !name.endsWith(".tgs", true)) "$name.tgs" else name
        return MessageData(file = file.path, filename = filename, viewtype = if (file.tgs) "File" else file.type)
    }

    suspend fun validate(client: CoreClient, account: Long) {
        check(account == file.account)
        val current = client.getMessage(key)
        check(current.id == source.id && current.chatId == source.chatId && current.viewType == source.viewType &&
            current.file == source.file && current.fileName == source.fileName && current.fileMime == source.fileMime &&
            current.fileBytes == source.fileBytes && !current.needsDownload)
        check(MediaCache.describe(account, current.copy(viewType = file.type)) == file)
    }
}

internal suspend fun CoreClient.chatClips(account: Long, shelf: MediaShelf, favorites: List<Long> = emptyList()): List<ChatClip> {
    val messages = recentMedia(account, shelf, favorites = favorites)
    val media = MediaCache.describeAll(account, messages.map {
        if (it.viewType == "File") it.copy(viewType = "Sticker") else it
    })
    return messages.mapNotNull { m -> media[m.id]?.let { ChatClip(m, it) } }
}
