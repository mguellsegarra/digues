package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import java.io.IOException
import java.time.*
import java.util.Locale
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.*

internal class MessageDetailsTest {
    private val source = ChatKey(7, 42)
    private val target = ChatKey(7, 67)
    private val member = ContactInfo(20, "Ada", "", "#A9309A")
    private val message = ChatMessage(31, 42, 20, "Hola", 16, 110, 150, 151, member, "Text")
    private val sent = message.copy(fromId = 1, state = 28, sender = member.copy(id = 1))
    private fun saved(id: Long = 61) = message.copy(chatId = 11, id = id, originalMsgId = message.id)

    @Test fun deliveryStatesAndTimestampFallbacks() {
        fun line(m: ChatMessage, type: String = "Single", read: ReceiptSummary? = null) =
            DeliveryLine.forMessage(m, type, read)
        assertNull(line(message.copy(isInfo = true)))
        assertEquals(DeliveryLine(DeliveryKind.Received, time = 151), line(message))
        assertEquals(DeliveryLine(DeliveryKind.Received, time = 110), line(message.copy(receivedTimestamp = 0)))
        assertEquals(DeliveryKind.Sending, line(sent.copy(state = 20))?.kind)
        assertEquals(DeliveryKind.Failed, line(sent.copy(state = 24))?.kind)
        assertEquals(DeliveryKind.Sent, line(sent.copy(state = 26))?.kind)
        val read = ReceiptSummary(2, listOf(ReadReceipt(21, 182), ReadReceipt(20, 167)))
        assertEquals(DeliveryLine(DeliveryKind.Read, time = 182), line(sent, read = read))
        assertEquals(DeliveryLine(DeliveryKind.Read, count = 2), line(sent, "Group", read))
        assertEquals(DeliveryLine(DeliveryKind.Read, count = 2), line(sent.copy(state = 26), "OutBroadcast", read))
    }

    @Test fun calendarDaysSurviveTheLongAndShortDaysOfDaylightSaving() {
        val zone = ZoneId.of("Europe/Madrid")
        val today = ZonedDateTime.of(2026, 10, 25, 23, 55, 0, 0, zone)
        val firstHour = today.toLocalDate().atStartOfDay(zone)
        assertTrue(ReceiptMoment.of(firstHour.toEpochSecond(), Locale.FRENCH, today).today)
        assertTrue(ReceiptMoment.of(firstHour.minusMinutes(1).toEpochSecond(), Locale.FRENCH, today).yesterday)
        val march = ZonedDateTime.of(2026, 3, 30, 0, 5, 0, 0, zone)
        assertFalse(ReceiptMoment.of(march.minusHours(24).toEpochSecond(), Locale.US, march).yesterday)
        assertTrue(ReceiptMoment.of(0, Locale.US, today).date.contains("1970"))
        assertTrue(ReceiptMoment.detail(Long.MAX_VALUE, Locale.JAPAN).isNotBlank())
    }

    @Test fun readReceiptsAreOrderedAndMissingReadersDoNotShrinkTheTotal() = runTest {
        val client = FakeCoreClient { name, args ->
            assertEquals(7, args.first().jsonPrimitive.int)
            when (name) {
                "get_message_info" -> JsonPrimitive("info")
                "get_message_info_object" -> buildJsonObject { put("ephemeralTimestamp", 4_000) }
                "get_message_read_receipt_count" -> JsonPrimitive(3)
                "get_message_read_receipts" -> wire.encodeToJsonElement(
                    listOf(ReadReceipt(21, 190), ReadReceipt(20, 175), ReadReceipt(23, 160)))
                "get_contacts_by_ids" -> {
                    assertEquals("[7,[23,20,21]]", args.toString())
                    wire.encodeToJsonElement(mapOf(21L to member.copy(id = 21), 20L to member))
                }
                else -> error(name)
            }
        }
        val report = client.messageReport(source, "Group", sent)
        assertEquals(listOf(20L, 21L), report.readers.map { it.person.id })
        assertEquals(3, report.readCount)
        assertNull(report.readAt)
        assertEquals(4_000L, report.disappearsAt)
    }

    @Test fun broadcastDoesNotReadNamesEvenThroughTheTechnicalReport() = runTest {
        val calls = java.util.concurrent.ConcurrentLinkedQueue<String>()
        val client = FakeCoreClient { name, _ ->
            calls += name
            when (name) {
                "get_message_info_object" -> buildJsonObject { put("rfc724Mid", "abc@example.net") }
                "get_message_read_receipt_count" -> JsonPrimitive(5)
                else -> fail("Read of identifiable data via $name").let { JsonNull }
            }
        }
        val report = client.messageReport(source, "OutBroadcast", sent)
        assertTrue(report.readers.isEmpty())
        assertNull(report.readAt)
        assertEquals(5, report.readCount)
        assertTrue(report.details.contains("abc@example.net"))
        assertEquals(listOf("get_message_info_object", "get_message_read_receipt_count"), calls.sorted())
    }

    @Test fun optionalRpcFailureDoesNotLoseAValidReportOrPretendNobodyReadIt() = runTest {
        val client = FakeCoreClient { name, _ ->
            if (name == "get_message_info") JsonPrimitive("available") else throw IOException()
        }
        val report = client.messageReport(source, "Group", sent)
        assertEquals("available", report.details)
        assertNull(report.readAt)
        assertNull(report.readCount)
        assertNull(report.disappearsAt)
        val wrongSource = runCatching { client.messageReport(target, "Group", sent) }.exceptionOrNull()
        assertTrue(wrongSource is IllegalArgumentException)
    }

    @Test fun originalKeepsEveryCharacterAndOnlyMarksChangedLinksWhenCleaningApplies() {
        val url = "https://example.net/?utm_campaign=track&keep=yes"
        val body = "🚆 $url i https://example.net/plain"
        val raw = MessageDetails.Original.parse(MessageKey(7, 31), body, emptyList(), false)
        val marked = MessageDetails.Original.parse(raw.key, body, emptyList(), true)
        assertEquals(2, marked.links.size)
        assertEquals(body, marked.text)
        assertEquals(listOf(url), marked.changed)
        assertTrue(marked.removed.any { marked.text.substring(it).contains("utm_campaign") })
        assertTrue(raw.removed.isEmpty())
        assertTrue(raw.changed.isEmpty())
    }

    @Test fun reportExcerptDoesNotSplitTheLastUnicodeCodePoint() {
        val body = "a".repeat(1999) + "🚂"
        assertEquals(body, message.copy(text = " $body ").reportExcerpt())
        assertEquals("$body…", message.copy(text = "$body!").reportExcerpt())
    }

    @Test fun privateReplyPreservesTheExistingTextAndOnlyChangesTheQuote() = runTest {
        assertTrue(message.canReplyPrivately("Group"))
        assertTrue(message.canReplyPrivately("InBroadcast"))
        assertTrue(message.canReplyPrivately("Mailinglist"))
        assertFalse(message.canReplyPrivately("Single"))
        assertFalse(sent.canReplyPrivately("Group"))
        assertFalse(message.copy(isInfo = true).canReplyPrivately("Group"))
        val calls = mutableListOf<Pair<String, JsonArray>>()
        val client = FakeCoreClient { name, args ->
            calls += name to args
            if (name == "get_draft") wire.encodeToJsonElement(sent.copy(chatId = 67, text = "  text  ")) else JsonNull
        }
        client.preparePrivateReply(target, message)
        assertEquals(listOf("get_draft", "misc_set_draft"), calls.map { it.first })
        assertEquals("[7,67,\"  text  \",null,null,31,null]", calls.last().second.toString())
    }

    @Test fun privateReplyNeverOverwritesAnUnreadableOrAttachedDraft() = runTest {
        var attempts = 0
        val client = FakeCoreClient { name, _ ->
            assertEquals("get_draft", name)
            if (attempts++ == 0) throw IOException()
            wire.encodeToJsonElement(sent.copy(chatId = 67, file = "/file"))
        }
        assertTrue(runCatching { client.preparePrivateReply(target, message) }.exceptionOrNull() is IOException)
        client.preparePrivateReply(target, message)
        assertEquals(2, attempts)
    }

    @Test fun savingTwiceIsIdempotentAndUnsaveOnlyDeletesTheLinkedCopy() = runTest {
        val writes = mutableListOf<String>()
        var bookmarked = false
        val client = FakeCoreClient { name, args ->
            when (name) {
                "get_message" -> wire.encodeToJsonElement(if (args.last().jsonPrimitive.int == 61) saved() else
                    message.copy(savedMessageId = 61L.takeIf { bookmarked }))
                "get_basic_chat_info" -> wire.encodeToJsonElement(ChatInfo(11, "Saved", "Single", "#000", isSelfTalk = true))
                "save_msgs", "delete_messages" -> {
                    writes += "$name $args"
                    bookmarked = name == "save_msgs"
                    JsonNull
                }
                else -> error(name)
            }
        }
        client.changeBookmark(source, message)
        client.changeBookmark(source, message)
        client.changeBookmark(source, message.copy(savedMessageId = 69))
        client.changeBookmark(source, message.copy(savedMessageId = 61))
        assertEquals(listOf("save_msgs [7,[31]]", "delete_messages [7,[61]]"), writes)
    }

    @Test fun unsaveRejectsAnUnrelatedDestinationWithoutDeleting() = runTest {
        val shown = message.copy(savedMessageId = 61)
        val client = FakeCoreClient { name, args ->
            assertEquals("get_message", name)
            wire.encodeToJsonElement(if (args.last().jsonPrimitive.int == 61) saved().copy(originalMsgId = 63) else shown)
        }
        assertTrue(runCatching { client.changeBookmark(source, shown) }.exceptionOrNull() is IllegalStateException)
    }

    @Test fun crossProfileForwardRoutesByAccountEvenWhenBothChatIdsMatch() = runTest {
        val writes = mutableListOf<String>()
        val client = FakeCoreClient { name, args ->
            if (name == "get_full_chat_by_id") wire.encodeToJsonElement(ChatInfo(42, "Group", "Group", "#000",
                canSend = args.first().jsonPrimitive.int != 9))
            else { writes += "$name $args"; JsonNull }
        }
        client.forwardFrom(source, listOf(30, 31), ChatKey(8, 42))
        client.forwardFrom(source, listOf(31), source)
        val denied = runCatching { client.forwardFrom(source, listOf(31), ChatKey(9, 42)) }
        assertTrue(denied.isFailure)
        assertEquals(listOf("forward_messages_to_account [7,[30,31],8,42]", "forward_messages [7,[31],42]"), writes)
    }

    @Test fun galleryDatesUseTheSelectedLocaleAndRespectLocalMidnight() {
        val here = ZonedDateTime.of(2026, 9, 2, 0, 3, 0, 0, ZoneId.of("Europe/Madrid"))
        val photo = here.minusMinutes(9).toEpochSecond()
        assertTrue(ReceiptMoment.of(photo, Locale.FRANCE, here, numericDate = true).yesterday)
        val old = here.minusDays(8).toEpochSecond()
        for (locale in listOf(Locale.US, Locale.FRANCE, Locale.JAPAN)) {
            val expected = java.time.format.DateTimeFormatter.ofLocalizedDate(java.time.format.FormatStyle.SHORT)
                .withLocale(locale).format(here.minusDays(8))
            assertEquals(expected, ReceiptMoment.of(old, locale, here, numericDate = true).date)
        }
    }
}
