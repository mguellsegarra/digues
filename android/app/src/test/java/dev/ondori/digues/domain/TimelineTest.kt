package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.ChatMessage
import dev.ondori.digues.core.ContactInfo
import dev.ondori.digues.core.MessageQuote
import java.time.LocalDate
import java.time.ZoneOffset

internal class TimelineTest {
    private val author = ContactInfo(20, "Ada", "", "#ff0000")
    private fun photo(id: Long, time: Long) = ChatMessage(id, 17, author.id, "", 10, time, time, time, author, "Image")
    private val before = photo(1, 86_396)
    private val after = photo(2, 86_406).copy(viewType = "Video", text = "Girona")

    @Test fun anAlbumCanCrossMidnightButTheFirstUnreadPhotoStartsAFreshGroup() {
        val album = timeline(listOf(before, after), null, ZoneOffset.UTC).single()
        assertEquals(listOf(before, after), album.messages)
        assertEquals(LocalDate.ofEpochDay(0), album.date)
        val rows = timeline(listOf(before, after), after.id, ZoneOffset.UTC)
        assertEquals(2, rows.size)
        assertTrue(rows.first().unread)
        assertEquals(LocalDate.ofEpochDay(1), rows.first().date)
        assertFalse(rows.first().above)
        assertFalse(rows.last().below)
    }

    @Test fun ordinaryBubblesUseLocalSortDayButSentTimeForSpacing() {
        val notes = listOf(before, after).map { it.copy(viewType = "Text") }
        val utc = timeline(notes, null, ZoneOffset.UTC)
        assertFalse(utc.first().above)
        assertFalse(utc.last().below)
        val east = timeline(notes, null, ZoneOffset.ofHours(1))
        assertTrue(east.first().above)
        assertTrue(east.last().below)
        assertNull(east.first().date)
        assertEquals(LocalDate.ofEpochDay(1), east.last().date)
        val delayed = timeline(listOf(notes.first(), notes.last().copy(timestamp = before.timestamp + 600)), null, ZoneOffset.ofHours(1))
        assertFalse(delayed.first().above)
        assertFalse(delayed.last().below)
    }

    @Test fun onlyFirstCanQuoteAndOnlyLastCanHaveACaption() {
        val start = before.copy(quote = MessageQuote("JustText", "When?"))
        fun rows(a: ChatMessage, b: ChatMessage) = timeline(listOf(a, b), null, ZoneOffset.ofHours(1))
        assertEquals(1, rows(start, after).size)
        assertEquals(2, rows(start.copy(text = "Girona"), after).size)
        assertEquals(2, rows(start, after.copy(quote = start.quote)).size)
        assertEquals(2, rows(start, after.copy(isForwarded = true)).size)
        assertEquals(2, rows(start, after.copy(isInfo = true)).size)
        assertEquals(2, rows(start, after.copy(timestamp = after.timestamp + 1)).size)
        assertEquals(2, rows(start, after.copy(fromId = 21)).size)
    }

    @Test fun albumsStopAtTenAndTheBoundaryAboveTheFirstItemHasNoUnreadDivider() {
        val photos = (1L..11).map { photo(it, 100 + it) }
        val rows = timeline(photos, 1, ZoneOffset.UTC)
        assertEquals(listOf(1, 10), rows.map { it.messages.size })
        assertFalse(rows.last().unread)
        assertTrue(rows.first().above)
        assertTrue(rows.last().below)
    }
}
