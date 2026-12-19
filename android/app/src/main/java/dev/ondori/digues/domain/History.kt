package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlin.math.abs

internal data class TextBody(
    val raw: String, val displayed: String, val formatted: FormattedMessage, val compact: FormattedMessage?,
    val cleanReceived: Boolean, val filterRevision: Int, val quotedRaw: String?, val quotePreview: String?
) {
    val previewUrl = if (raw.trimStart().startsWith('/')) null else formatted.previewLink
    val preview = formatted.plain(hideSpoilers = true).lineSequence().filter(String::isNotEmpty).joinToString(" ")
    companion object {
        fun parseAll(
            messages: Collection<ChatMessage>, clean: Boolean, filters: List<TrackingFilter>, cached: Map<Long, TextBody>
        ): Map<Long, TextBody> {
            val revision = filters.hashCode()
            return messages.asSequence().filter { it.text.isNotBlank() || it.quote != null }.associate { m ->
                val warm = cached[m.id]?.takeIf { it.raw == m.text && it.quotedRaw == m.quote?.text &&
                    it.cleanReceived == clean && it.filterRevision == revision }
                m.id to (warm ?: create(m, clean, filters, revision))
            }
        }

        fun create(message: ChatMessage, cleanReceived: Boolean, filters: List<TrackingFilter>, revision: Int): TextBody {
            val value = if (cleanReceived && !message.isOutgoing && !message.isInfo) {
                PastedLinkCleaner.clean(message.text, filters)
            } else message.text
            val shown = MessageMarkup.action(value)?.let { message.senderName + " " + it } ?: value
            val full = MessageMarkup.format(shown)
            val compact = if (shown.length > 3000) full.collapsed(3000) else null
            val quotePreview = message.quote?.text?.let { raw ->
                val cleaned = if (cleanReceived) PastedLinkCleaner.clean(raw, filters) else raw
                MessageMarkup.preview(cleaned).lineSequence().filter(String::isNotEmpty).joinToString(" ")
            }
            return TextBody(message.text, shown, full, compact, cleanReceived, revision, message.quote?.text, quotePreview)
        }
    }
}

internal data class MessageGroup(
    val messages: List<ChatMessage>, val above: Boolean, val below: Boolean,
    val day: LocalDate, val startsDay: Boolean, val unread: Boolean
) {
    val first = messages.first()
    val last = messages.last()
    val date get() = day.takeIf { startsDay }
    val service = last.isInfo && last.viewType != "Call" && last.systemMessageType != "LocationStreamingEnabled"
}

internal fun timeline(messages: List<ChatMessage>, boundary: Long?, zone: ZoneId = ZoneId.systemDefault()): List<MessageGroup> {
    fun day(m: ChatMessage) = Instant.ofEpochSecond(m.sortTimestamp).atZone(zone).toLocalDate()
    fun ChatMessage.media() = viewType == "Image" || viewType == "Video"
    fun related(a: ChatMessage, b: ChatMessage) =
        b.id != boundary && a.fromId == b.fromId && !a.isInfo && !b.isInfo
    fun album(a: ChatMessage, b: ChatMessage) =
        a.media() && b.media() && related(a, b) && a.text.isEmpty() && b.quote == null &&
            a.isForwarded == b.isForwarded && abs(a.timestamp - b.timestamp) <= 10

    val result = ArrayList<MessageGroup>(messages.size)
    var first = 0
    var sameDay = false
    var above = false
    var nextDay = messages.firstOrNull()?.let(::day)
    while (first < messages.size) {
        val startDay = checkNotNull(nextDay)
        var last = first
        while (last + 1 < messages.size && last - first < 9 && album(messages[last], messages[last + 1])) last++
        val end = messages[last]
        val next = messages.getOrNull(last + 1)
        nextDay = next?.let(::day)
        val endDay = if (first == last) startDay else day(end)
        val below = next != null && endDay == nextDay && related(end, next) && abs(next.timestamp - end.timestamp) < 600
        val group = if (first == last) listOf(end) else messages.subList(first, last + 1).toList()
        result.add(MessageGroup(group, above, below, startDay, !sameDay, first > 0 && messages[first].id == boundary))
        sameDay = endDay == nextDay
        above = below
        first = last + 1
    }
    return result.asReversed()
}

internal suspend fun CoreClient.sendBatch(
    key: ChatKey, items: List<MessageData>, caption: String?, reply: Long?,
    sent: (MessageData, Long) -> Unit
) {
    items.forEachIndexed { index, item ->
        val data = item.copy(text = if (index == items.lastIndex) caption ?: item.text else item.text,
            quotedMessageId = reply.takeIf { index == 0 })
        val id = sendMsg(key, data)
        sent(item, id)
    }
}
