package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.ChatListItem

class PinnedDialogsTest {
    private fun pin(id: Long) = ChatListItem(id, "Girona", "#00BBFF", "Single", isPinned = true, lastUpdated = id)

    @Test fun newPinsKeepCoreOrderAndRegularChatsNeverMove() {
        val fixed = listOf(pin(11), pin(12), pin(13), pin(14))
        val other = pin(15).copy(isPinned = false)
        val rows = listOf(fixed[0], other, fixed[1], fixed[2], fixed[3])
        assertSame(rows, rows.orderedPins(emptyList()))
        assertEquals(listOf(12L, 15L, 13L, 14L, 11L),
            rows.orderedPins(listOf(88, 14, 11, 14, 15)).map { it.id })
    }

    @Test fun movingInsideAFolderPreservesUnrelatedPinsAndBadges() {
        val pins = (11L..15).map(::pin)
        val folder = Folder("Tren", included = setOf(11, 13, 15))
        val data = Dialogs(32, pins, emptyList(), 0)
        val order = requireNotNull(pins.pinIds().changeVisiblePins(listOf(11, 13, 15), listOf(15, 11, 13)))
        assertEquals(listOf(15L, 12L, 11L, 14L, 13L), order)
        val (custom, main) = data.folderPages(listOf(folder, null), order)
        assertEquals(listOf(15L, 11L, 13L), custom.rows.pinIds())
        assertEquals(order, main.rows.pinIds())
        assertEquals(data.unread, main.badge.count)
    }

    @Test fun staleTargetsDuplicatesAndNoOpsAreIgnored() {
        val original = listOf(11L, 12L, 13L, 14L)
        val shown = listOf(11L, 14L)
        assertNull(original.changeVisiblePins(shown, shown))
        assertNull(original.changeVisiblePins(shown.reversed(), shown))
        assertNull(original.changeVisiblePins(shown, listOf(14, 14)))
        assertNull(original.changeVisiblePins(shown, listOf(14, 12)))
        assertNull(original.changeVisiblePins(shown, listOf(14)))
        assertNull(original.changeVisiblePins(listOf(11, 11), listOf(14, 11)))
    }

    @Test fun onlySuccessfulActionsRewriteAnExistingOrder() {
        val order = ProfileOptions(pinnedOrder = listOf(15, 12, 14, 19))
        assertSame(order, order.afterPinAction(DialogOperation.Mute, listOf(12)))
        assertSame(order, order.afterPinAction(DialogOperation.Delete, emptyList()))
        assertEquals(listOf(15L, 14L, 19L), order.afterPinAction(DialogOperation.Unpin, listOf(12)).pinnedOrder)
        assertEquals(listOf(14L, 19L), order.afterPinAction(DialogOperation.Delete, listOf(12, 15)).pinnedOrder)
        assertEquals(listOf(19L, 17L, 15L, 12L, 14L), order.afterPinAction(DialogOperation.Pin, listOf(19, 17, 19)).pinnedOrder)
        assertTrue(ProfileOptions().afterPinAction(DialogOperation.Pin, listOf(15)).pinnedOrder.isEmpty())
    }

    @Test fun localOrderNeverCarriesIntoAnAccountWithMatchingIds() {
        val options = UserOptions(profiles = mapOf(1L to ProfileOptions(pinnedOrder = listOf(22, 21))))
        val pins = listOf(pin(21), pin(22))
        assertEquals(listOf(22L, 21L), pins.orderedPins(options.profile(1).pinnedOrder).pinIds())
        assertEquals(listOf(21L, 22L), pins.orderedPins(options.profile(2).pinnedOrder).pinIds())
    }
}
