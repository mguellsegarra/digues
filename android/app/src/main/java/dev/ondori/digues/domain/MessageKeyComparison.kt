// Adapted from Parla (GPL-3.0-or-later), see NOTICE

package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import java.security.MessageDigest
import kotlinx.coroutines.*

internal object MessageKeyComparison {
    data class Result(val fingerprints: List<String>, val emojiCode: String)

    private val symbols = listOf(
        "🍎", "🍐", "🍊", "🍋", "🍌", "🍉", "🍇", "🍓",
        "🍒", "🍍", "🥝", "🥑", "🥕", "🌽", "🍄", "🥨",
        "🐶", "🐱", "🐭", "🐰", "🦊", "🐻", "🐼", "🐨",
        "🐯", "🦁", "🐮", "🐷", "🐸", "🐵", "🐔", "🐧",
        "🦉", "🦋", "🐝", "🐢", "🐙", "🐳", "🦀", "🐌",
        "🌵", "🌴", "🌻", "🌈", "⭐", "⚡", "🔥", "💧",
        "⚽", "🏀", "🎾", "🎲", "🎸", "🎺", "🥁", "🎈",
        "🚲", "🚀", "🚁", "⛵", "🚂", "⌛", "💡", "🔑"
    )
    private const val line = "[0-9A-Fa-f]{4}(?: [0-9A-Fa-f]{4}){4}"
    private val pattern = Regex(":\n($line\n$line(?:\n$line\n[0-9A-Fa-f]{4})?)(?=\n\n|\n?\\z)")

    fun read(info: String): Result? {
        if (info.length > 65536 || info.toByteArray().size > 65536) return null
        val keys = pattern.findAll(info).take(3).map { it.groupValues[1].uppercase() }.toList()
        if (keys.size != 2 || keys.first() == keys.last()) return null
        val ordered = keys.map { it.replace(" ", "").replace("\n", "") }.sorted()
        // The wire label and symbol order must match every other client.
        val input = "Parla message key comparison v1\n" + ordered.joinToString("\n")
        val digest = MessageDigest.getInstance("SHA-256").digest(input.toByteArray())
        val emoji = digest.take(10).map { symbols[it.toInt() and 63] }
        return Result(keys, emoji.chunked(5).joinToString("\n") { it.joinToString(" ") })
    }

    suspend fun load(client: CoreClient, key: ChatKey): Result? = withContext(Dispatchers.Default) {
        val members = client.rpc<List<Long>>("get_chat_contacts", key.accountId, key.chatId)
        val contact = members.singleOrNull { it > 9 } ?: return@withContext null
        if (!client.getContact(key.accountId, contact).e2eeAvail) return@withContext null
        read(client.rpc<String>("get_contact_encryption_info", key.accountId, contact))
    }
}
