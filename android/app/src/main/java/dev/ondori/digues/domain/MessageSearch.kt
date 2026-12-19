package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import java.text.BreakIterator
import java.text.Normalizer
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale
import kotlinx.coroutines.*

internal class MessageSearch(private val client: CoreClient, val account: Long) {
    private val globalLimit = 1000

    suspend fun ids(query: String, chat: Long? = null, sender: Long? = null): List<Long> = withContext(Dispatchers.Default) {
        val term = query.trim()
        if (term.isEmpty() && (chat == null || sender == null)) return@withContext emptyList()
        ensureActive()
        val candidates = if (term.isEmpty()) client.getMessageIds(ChatKey(account, requireNotNull(chat)))
            else client.rpc<List<Long>>("search_messages", account, term, chat)
        ensureActive()
        val ordered = if (chat == null) candidates else candidates.asReversed()
        val literal = term.hasSqlWildcard
        if (!literal && sender == null) return@withContext ordered

        val matches = mutableListOf<Long>()
        suspend fun filter(ids: List<Long>) {
            for (start in ids.indices step 100) {
                val batch = messages(ids.subList(start, minOf(start + 100, ids.size)))
                for (message in batch) {
                    if (chat != null && message.chatId != chat || sender != null && message.fromId != sender) continue
                    if (literal && !message.text.contains(term, ignoreCase = true)) continue
                    matches += message.id
                    if (chat == null && matches.size == globalLimit) return
                }
            }
        }
        filter(ordered)
        // Wildcard false positives can crowd all literal hits out of the global page.
        if (chat == null && ordered.size == globalLimit && matches.size < globalLimit) {
            val cutoff = ordered.last()
            val older = mutableSetOf<Long>()
            for (id in client.getChatlistEntries(account, query = "%")) {
                ensureActive()
                val more = client.rpc<List<Long>>("search_messages", account, term, id)
                more.filterTo(older) { it < cutoff }
            }
            filter(older.sortedDescending())
        }
        matches
    }

    suspend fun messages(ids: List<Long>): List<ChatMessage> {
        if (ids.isEmpty()) return emptyList()
        currentCoroutineContext().ensureActive()
        val map = client.getMessages(account, ids)
        currentCoroutineContext().ensureActive()
        return ids.mapNotNull { id -> (map[id] as? MessageResult.Message)?.message?.takeIf { it.id == id } }
    }

    suspend fun firstOnDay(
        chat: Long, date: LocalDate, zone: ZoneId = ZoneId.systemDefault(), nearest: Boolean = false
    ): Long? {
        val ids = client.getMessageIds(ChatKey(account, chat))
        val beginning = date.atStartOfDay(zone).toEpochSecond()
        val end = date.plusDays(1).atStartOfDay(zone).toEpochSecond()
        var left = 0
        var right = ids.size
        var found: Long? = null
        while (left < right) {
            currentCoroutineContext().ensureActive()
            val middle = left + (right - left) / 2
            val message = client.getMessage(MessageKey(account, ids[middle]))
            require(message.chatId == chat && ids[middle] == message.id)
            if (message.sortTimestamp < beginning) left = middle + 1
            else {
                if (message.sortTimestamp < end) found = message.id
                right = middle
            }
        }
        currentCoroutineContext().ensureActive()
        return found ?: if (nearest) ids.getOrNull(left) ?: ids.lastOrNull() else null
    }
}

internal val String.hasSqlWildcard get() = '%' in this || '_' in this

internal fun List<Long>.retainResult(previous: Long?): Int {
    if (previous == null) return 0
    val existing = indexOf(previous)
    return if (existing >= 0) existing else indexOfLast { it >= previous }.coerceAtLeast(0)
}

internal object SearchText {
    private val spaces = Regex("[\\s\\p{Z}]+")
    private val marks = Regex("\\p{Mn}+")
    private fun fold(text: String): String = Normalizer.normalize(text, Normalizer.Form.NFD).replace(marks, "")

    // Preserve the original UTF-16 offsets when combining marks or emoji span multiple code units.
    fun ranges(value: String, query: String): List<IntRange> {
        val needle = query.trim()
        if (needle.isEmpty() || value.isEmpty()) return emptyList()
        val term = fold(needle)
        if (term.isEmpty()) return emptyList()
        val haystack = fold(value)
        var start = haystack.indexOf(term, ignoreCase = true)
        if (start < 0) return emptyList()
        val offsets = if (haystack.length == value.length) null else {
            val map = IntArray(haystack.length + 1)
            var cursor = 0
            var i = 0
            while (i < value.length) {
                val next = value.offsetByCodePoints(i, 1)
                val count = fold(value.substring(i, next)).length
                repeat(count) { map[cursor++] = i }
                map[cursor] = next
                i = next
            }
            map
        }
        return buildList {
            while (start >= 0) {
                val after = start + term.length
                val left = offsets?.get(start) ?: start
                val right = offsets?.get(after) ?: after
                if (left < right) add(left until right)
                start = haystack.indexOf(term, after, ignoreCase = true)
            }
        }
    }

    fun contains(text: String, term: String) = text.contains(term, true) ||
        fold(term).let { it.isNotEmpty() && fold(text).contains(it, true) }

    fun snippet(text: String, query: String) = plainSnippet(MessageMarkup.preview(text), query)

    fun plainSnippet(plain: String, query: String): String {
        val first = ranges(plain, query).firstOrNull()?.first ?: 0
        val breaks = BreakIterator.getCharacterInstance(Locale.ROOT).apply { setText(plain) }
        var start = 0
        if (first >= 40 && breaks.following(first - 1) == first && breaks.next(-40) != BreakIterator.DONE) {
            breaks.following(first - 1)
            val context = breaks.next(-18).coerceAtLeast(0)
            start = (context until first).firstOrNull { plain[it].isWhitespace() }?.plus(1) ?: context
        }
        start = if (start == 0) breaks.first() else breaks.following(start - 1)
        val end = breaks.next(144).takeIf { it != BreakIterator.DONE } ?: plain.length
        val excerpt = plain.substring(start, end).trim().replace(spaces, " ")
        return (if (start == 0) "" else "…") + excerpt + (if (end == plain.length) "" else "…")
    }
}
