package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import java.time.LocalDate
import java.time.ZoneId
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

internal class MessageSearchTest {
    private val author = ContactInfo(20, "Ada", "", "#ff0000")
    private fun message(id: Long, text: String = "12 times", sender: Long = 20, stamp: Long = id) =
        wire.encodeToJsonElement(ChatMessage.serializer(), ChatMessage(id, 17, sender, text, 10, stamp,
            stamp, stamp, author, "Text")).jsonObject
    private fun JsonArray.load(row: (Long) -> JsonObject) = buildJsonObject {
        this@load[1].jsonArray.map { it.jsonPrimitive.long }.reversed().forEach { id ->
            put(id.toString(), JsonObject(row(id) + ("kind" to JsonPrimitive("message"))))
        }
    }

    @Test fun onlyChatScopedResultsAreReversedAndMessagesFollowTheRequestedOrder() = runBlocking {
        val client = FakeCoreClient { name, args ->
            assertEquals(11, args[0].jsonPrimitive.int)
            when (name) {
                "search_messages" -> {
                    assertEquals("pont", args[1].jsonPrimitive.content)
                    val ordered = listOf(31, 26, 22)
                    JsonArray((if (args[2] == JsonNull) ordered else ordered.reversed()).map(::JsonPrimitive))
                }
                "get_messages" -> args.load { message(it) }
                else -> error(name)
            }
        }
        val search = MessageSearch(client, 11)
        val global = search.ids(" pont  ")
        assertEquals(listOf(31L, 26L, 22L), global)
        assertEquals(global, search.ids("pont", 17))
        assertEquals(global, search.messages(global).map { it.id })
        assertEquals(emptyList<Long>(), search.ids("  "))
    }

    @Test fun underscoredNamesAndPercentagesAreLiteralAndRespectTheGlobalCap() = runBlocking {
        val reads = mutableListOf<Int>()
        val client = FakeCoreClient { name, args ->
            when (name) {
                "search_messages" -> if (args[2] == JsonNull)
                    JsonArray((2000 downTo 1001).map(::JsonPrimitive)) else JsonArray(listOf(18, 19, 20, 1001).map(::JsonPrimitive))
                "get_chatlist_entries" -> JsonArray(listOf(JsonPrimitive(17)))
                "get_messages" -> {
                    reads += args[1].jsonArray.size
                    args.load { message(it, if (it == 1001L) "preu X5" else "Preu_%") }
                }
                else -> error(name)
            }
        }
        val ids = MessageSearch(client, 27).ids("u_%")
        assertEquals(1000, ids.size)
        assertEquals(20L, ids.last())
        assertFalse(1001 in ids)
        assertEquals(List(10) { 100 } + 3, reads)
    }

    @Test fun senderWithoutTextUsesHistoryAndSkipsMissingMessages() = runBlocking {
        val search = MessageSearch(FakeCoreClient { name, args ->
            when (name) {
                "get_message_ids" -> JsonArray((1..205).map(::JsonPrimitive))
                "get_messages" -> {
                    assertTrue(args[1].jsonArray.size <= 100)
                    JsonObject(args.load { message(it, sender = it % 50L) }.filterKeys { it != "201" })
                }
                else -> error(name)
            }
        }, 19)
        assertEquals(listOf(151L, 101L, 51L, 1L), search.ids("", 17, 1))
        assertEquals(1, listOf(201L, 151L, 51L).retainResult(101))
        assertEquals(2, listOf(210L, 201L, 151L).retainResult(151))
    }

    @Test fun cancelledWildcardPageDoesNotRequestAnotherBatch() = runBlocking {
        val begun = CompletableDeferred<Unit>()
        var attempts = 0
        val search = MessageSearch(FakeCoreClient { name, _ ->
            when (name) {
                "search_messages" -> JsonArray((1..205).map(::JsonPrimitive))
                "get_messages" -> {
                    attempts++
                    begun.complete(Unit)
                    awaitCancellation()
                }
                else -> error(name)
            }
        }, 9)
        val task = launch { search.ids("_") }
        begun.await()
        task.cancelAndJoin()
        assertEquals(1, attempts)
    }

    @Test fun dateJumpUsesLocalMidnightAcrossTheClockChangeAndDoesNotJumpToAnAdjacentDay() = runBlocking {
        val zone = ZoneId.of("Europe/Madrid")
        val date = LocalDate.of(2026, 3, 29)
        val first = date.atStartOfDay(zone).toEpochSecond()
        var queries = 0
        val search = MessageSearch(FakeCoreClient { name, args ->
            when (name) {
                "get_message_ids" -> JsonArray((1..10000).map(::JsonPrimitive))
                "get_message" -> {
                    queries++
                    val id = args[1].jsonPrimitive.long
                    message(id, stamp = first + (id - 5001))
                }
                else -> error(name)
            }
        }, 13)
        assertEquals(5001L, search.firstOnDay(17, date, zone))
        assertTrue(queries <= 15)
        assertNull(search.firstOnDay(17, date.plusDays(1), zone))
        assertNull(search.firstOnDay(17, date.minusDays(2), zone))
        assertEquals(1L, search.firstOnDay(17, date.minusDays(2), zone, nearest = true))
        assertEquals(10000L, search.firstOnDay(17, date.plusDays(2), zone, nearest = true))
    }

    @Test fun snippetsKeepTheHitEvenWhenItOccursPastTheFirstScreenAndHideSpoilers() {
        val excerpt = SearchText.snippet("🎥 ".repeat(110) + "al **carrer** de l’Àngel " + "més ".repeat(100), "angel")
        assertTrue(excerpt, excerpt.startsWith("…") && excerpt.endsWith("…"))
        assertTrue(excerpt.contains("de l’Àngel"))
        assertFalse(excerpt.contains("**") || excerpt.contains('\uFFFD'))
        assertTrue(excerpt.toByteArray().decodeToString() == excerpt)
        assertEquals("carrer", SearchText.snippet("**carrer**", "carrer"))
        assertFalse(SearchText.snippet("A ||secret||", "secret").contains("secret"))
    }

    @Test fun searchesReturnOriginalUtf16OffsetsForAccentsEmojiAndDecomposedText() {
        val words = "🍎 O\u0301s, país, pAíS"
        assertEquals(listOf("país", "pAíS"), SearchText.ranges(words, "PAIS").map { words.substring(it) })
        assertEquals("O\u0301s", words.substring(SearchText.ranges(words, "os").single()))
        assertEquals(listOf("🍎"), SearchText.ranges(words, "🍎").map { words.substring(it) })
        assertTrue(SearchText.ranges(words, " ").isEmpty())
        assertEquals(listOf(0..1, 2..3), SearchText.ranges("aaaa", "aa"))
    }
}
