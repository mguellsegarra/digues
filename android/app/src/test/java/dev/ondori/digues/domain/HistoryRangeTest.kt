package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
class HistoryRangeTest {
    private val all = (1L..100_000L).toList()

    @Test fun farSearchJumpsAreBoundedAndStableDuringNewArrivals() {
        val target = HistoryRange(7012L)
        val window = target.slice(all)
        assertEquals(80, window.ids.size)
        assertTrue(window.ids.contains(7012L))
        assertTrue(window.hasEarlier && window.hasLater)
        assertEquals(window, target.slice(all + 100_001L))
        assertEquals(window.ids, target.earlier().slice(all).ids.takeLast(80))
        assertEquals(window.ids, target.later().slice(all).ids.take(80))
    }

    @Test fun newMessagesDoNotPushSelectionsOutOfTheWindow() {
        val previous = HistoryRange().slice(all)
        val selection = setOf(previous.ids.first(), previous.ids.last())
        val arrived = all + (100_001L..100_010L)
        val kept = HistoryRange().slice(arrived, selection)
        assertEquals(90, kept.ids.size)
        assertTrue(kept.ids.containsAll(selection))
        assertEquals(80, HistoryRange().slice(arrived, setOf(-1)).ids.size)
    }

    @Test fun newerAndOlderEdgesAndDeletedTargets() {
        assertFalse(HistoryRange(1).slice(all).hasEarlier)
        assertFalse(HistoryRange(all.last()).slice(all).hasLater)
        assertTrue(HistoryRange().slice(emptyList()).ids.isEmpty())
        assertEquals(all.takeLast(80), HistoryRange(-1L).slice(all).ids)
        assertEquals(all.takeLast(160), HistoryRange().earlier().slice(all).ids)
        assertEquals(all.take(12), HistoryRange(4).slice(all.take(12)).ids)
    }
}
