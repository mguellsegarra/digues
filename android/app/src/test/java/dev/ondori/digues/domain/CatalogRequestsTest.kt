package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.ChatKey
import kotlinx.serialization.json.*

class CatalogRequestsTest {
    private val source = CatalogSource(ChatKey(9, 15), 21)
    private val queue = CatalogRequests(source)
    private val entry = CatalogEntry("ritme", "Ritme 2 of 4", 2, "f.png", listOf("f.png"), emptyList(), 3)
    private val second = entry.copy(id = "swing", title = "Swing", count = 1)
    private val part = PackManifest("Ritme", listOf(PackEntry("f.png", "10.png", "🎵")), 3, "ritme-11-23")

    private fun update(catalog: Long, now: Long, json: String) = queue.apply(catalog,
        CatalogResponse.read(Json.parseToJsonElement(json).jsonArray), now)

    @Test fun splitMembershipRequiresAnExactIdOrANumericRange() {
        assertTrue(entry.matches(part))
        assertTrue(entry.matches(part.copy(id = null)))
        assertFalse(entry.matches(part.copy(name = "Jazz", id = null)))
        assertFalse(entry.matches(part.copy(id = "ritme-1")))
        assertFalse(entry.matches(part.copy(id = "ritme-1-x")))
        assertFalse(entry.matches(part.copy(id = "ritme-1-2-other")))
        assertTrue(part.matches(StickerRef("ritme", "ritme-2-3", "10", null), null))
        assertFalse(part.matches(StickerRef("ritme", "ritme-2-3", "2", null), null))
    }

    @Test fun anEarlierFailureOrAnotherCatalogCannotCancelANewRequest() {
        val failed = """[{"serial":2,"payload":{"failed":["ritme"]}}]"""
        assertNull(update(80, 0, failed))
        assertTrue(queue.begin(80, entry, false, 82, 50))
        assertFalse(queue.begin(80, entry, true, 82, 100))
        assertTrue(queue.waiting.getValue("ritme").install)
        assertNull(update(80, 100, failed))
        assertNull(update(81, 110, failed))
        assertEquals(60_050L, queue.deadline())
        assertNull(update(80, 200, """[{"serial":3,"payload":{"queued":["ritme"]}}]"""))
        assertNull(update(80, 300, """[{"serial":4,"payload":{"queued":["ritme"]}}]"""))
        assertEquals(180_200L, queue.deadline())
        assertFalse(queue.expire(180_199))
        assertTrue(queue.expire(180_200))
        assertNull(queue.matched(source, 84, part, 180_201))
        assertNull(queue.deadline())
    }

    @Test fun partialInstallDoesNotAcceptDuplicatesOrAPackFromAnotherProfileSenderOrChat() {
        queue.begin(80, entry, true, 82, 50)
        queue.begin(80, second, true, 82, 51)
        assertNull(queue.matched(source, 82, part, 100))
        assertNull(queue.matched(source.copy(sender = 22), 84, part, 100))
        assertNull(queue.matched(source.copy(chat = ChatKey(8, 15)), 84, part, 100))
        assertNull(queue.matched(source.copy(chat = ChatKey(9, 16)), 84, part, 100))
        assertNull(queue.matched(source, 84, part.copy(revision = 2), 100))
        val first = requireNotNull(queue.matched(source, 84, part, 100))
        queue.received(first, setOf("10.png"))
        assertNull(queue.matched(source, 85, part, 101))
        assertEquals(setOf("ritme", "swing"), queue.waiting.keys)
        val piece = part.copy(id = "ritme-24-36", entries = listOf(PackEntry("g.png", "26.png", "🎺")))
        queue.received(requireNotNull(queue.matched(source, 86, piece, 105)), setOf("26.png"))
        assertEquals(setOf("swing"), queue.waiting.keys)
        assertNull(queue.matched(source, 90, part.copy(id = "swing"), 60_051))
    }

    @Test fun cooldownAppliesOnlyToTheRejectedRowThenExpires() {
        queue.begin(82, entry, true, 82, 10)
        queue.begin(82, second, true, 82, 10)
        assertEquals(CatalogNotice.Paused, update(82, 20, """[{"serial":1,"payload":{"later":["ritme"],"reason":"paused"}}]"""))
        assertEquals(setOf("swing"), queue.waiting.keys)
        assertFalse(queue.begin(82, entry, true, 82, 21))
        assertEquals(CatalogNotice.Failed, update(82, 22, """[{"serial":3,"payload":{"failed":["swing"]}}]"""))
        assertFalse(queue.expire(60_020))
        assertTrue(queue.begin(82, entry, true, 82, 60_021))
    }
}
