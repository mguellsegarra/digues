package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import dev.ondori.digues.optional
import java.time.*
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale
import kotlinx.coroutines.*
import kotlinx.serialization.Serializable

@Serializable
internal data class ReadReceipt(val contactId: Long, val timestamp: Long)

@Serializable
private data class InfoObject(
    val ephemeralTimestamp: Long? = null, val error: String? = null, val rfc724Mid: String? = null
)

internal data class ReceiptSummary(val count: Int? = null, val receipts: List<ReadReceipt>? = null) {
    val latest get() = receipts?.maxOfOrNull { it.timestamp }
}

internal data class Reader(val person: ContactInfo, val timestamp: Long)

internal enum class DeliveryKind { Sending, Failed, Sent, Read, Received }
internal data class DeliveryLine(val kind: DeliveryKind, val count: Int? = null, val time: Long? = null) {
    companion object {
        fun forMessage(m: ChatMessage, chatType: String, summary: ReceiptSummary?): DeliveryLine? = when {
            m.isInfo -> null
            m.state == 24 -> DeliveryLine(DeliveryKind.Failed)
            !m.isOutgoing -> DeliveryLine(DeliveryKind.Received, time = m.receivedTimestamp.takeIf { it > 0 } ?: m.timestamp)
            m.state <= 20 -> DeliveryLine(DeliveryKind.Sending)
            chatType in multiple && (summary?.count ?: 0) > 0 -> DeliveryLine(DeliveryKind.Read, count = summary?.count)
            m.state == 28 -> DeliveryLine(DeliveryKind.Read, time = if (chatType in multiple) null else summary?.latest)
            else -> DeliveryLine(DeliveryKind.Sent)
        }
    }
}

private val multiple = setOf("Group", "OutBroadcast")

internal data class ReceiptMoment(val today: Boolean, val yesterday: Boolean, val date: String, val time: String) {
    companion object {
        private val numeric = DateTimeFormatter.ofLocalizedDate(FormatStyle.SHORT)
        private val day = DateTimeFormatter.ofPattern("d MMM")
        private val full = DateTimeFormatter.ofPattern("d MMM yyyy")
        private val short = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT)
        private val dateTime = DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
        private fun at(seconds: Long, zone: ZoneId) = Instant.ofEpochSecond(seconds.coerceIn(-62135596800, 253402300799)).atZone(zone)
        fun detail(seconds: Long, locale: Locale, zone: ZoneId = ZoneId.systemDefault()) =
            dateTime.withLocale(locale).format(at(seconds, zone))

        fun of(seconds: Long, locale: Locale, now: ZonedDateTime = ZonedDateTime.now(),
               numericDate: Boolean = false): ReceiptMoment {
            val value = at(seconds, now.zone)
            val date = value.toLocalDate()
            val today = now.toLocalDate()
            val formatter = when {
                numericDate -> numeric
                value.year == now.year -> day
                else -> full
            }
            return ReceiptMoment(date == today, date == today.minusDays(1),
                formatter.withLocale(locale).format(value), short.withLocale(locale).format(value))
        }
    }
}

internal enum class InspectionKind { Info, Original, Report }
internal data class Inspection(val message: ChatMessage, val kind: InspectionKind = InspectionKind.Info)

internal sealed interface MessageDetails {
    val key: MessageKey
    data class Report(
        override val key: MessageKey, val message: ChatMessage, val details: String, val readAt: Long?,
        val readCount: Int?, val readers: List<Reader>, val disappearsAt: Long?, val failure: String?
    ) : MessageDetails

    data class Original(
        override val key: MessageKey, val text: String, val links: List<MessageLink>, val removed: List<IntRange>,
        val changed: List<String>
    ) : MessageDetails {
        companion object {
            fun parse(key: MessageKey, text: String, filters: List<TrackingFilter>, cleaned: Boolean): Original {
                val links = MessageLinks.matches(text).filter { MessageLinks.isAllowedExternal(it.href) || DeepLink.parse(it.href) is DeepLink.Qr }
                val removed = if (cleaned) PastedLinkCleaner.removedRanges(text, filters) else emptyList()
                var i = 0
                val changed = links.mapNotNull { link ->
                    while (i < removed.size && removed[i].last < link.start) i++
                    if (i < removed.size && removed[i].first < link.end) link.href else null
                }.distinct()
                return Original(key, text, links, removed, changed)
            }
        }
    }
}

internal suspend fun CoreClient.readSummary(chat: ChatKey, type: String, message: ChatMessage): ReceiptSummary = coroutineScope {
    require(chat.chatId == message.chatId)
    if (!message.isOutgoing || message.state < 26) return@coroutineScope ReceiptSummary()
    val count = async {
        if (type in multiple) optional { rpc<Int>("get_message_read_receipt_count", chat.accountId, message.id) } else null
    }
    val receipts = if (type != "OutBroadcast" && message.state == 28) optional {
        rpc<List<ReadReceipt>>("get_message_read_receipts", chat.accountId, message.id)
    } else null
    val known = count.await() ?: receipts?.size?.takeIf { type == "Group" }
    ReceiptSummary(known?.takeIf { it > 0 }, receipts)
}

internal suspend fun CoreClient.messageReport(chat: ChatKey, type: String, m: ChatMessage): MessageDetails.Report = coroutineScope {
    require(m.chatId == chat.chatId)
    val key = MessageKey(chat.accountId, m.id)
    // The text report can include every reader's name. Channels only show the count.
    val details = if (type == "OutBroadcast") null else async { rpc<String>("get_message_info", key.accountId, key.messageId) }
    val meta = async { optional { rpc<InfoObject>("get_message_info_object", key.accountId, key.messageId) } }
    val read = readSummary(chat, type, m)
    val readers = if (type == "Group") {
        read.receipts.orEmpty().sortedBy { it.timestamp }.distinctBy { it.contactId }.chunked(80).flatMap { batch ->
            val participants = optional {
                rpc<Map<Long, ContactInfo?>>("get_contacts_by_ids", key.accountId, batch.map { it.contactId })
            }
            batch.mapNotNull { receipt ->
                participants?.get(receipt.contactId)?.takeIf { it.id == receipt.contactId }?.let { Reader(it, receipt.timestamp) }
            }
        }
    } else emptyList()
    val info = meta.await()
    val report = details?.await() ?: listOfNotNull("ID: ${m.id}", "State: ${m.state}",
        info?.rfc724Mid?.let { "Message-ID: $it" }).joinToString("\n")
    MessageDetails.Report(key, m, report, read.latest.takeUnless { type in multiple }, read.count,
        readers, info?.ephemeralTimestamp?.takeIf { it > 0 }, m.error?.ifBlank { null } ?: info?.error)
}
