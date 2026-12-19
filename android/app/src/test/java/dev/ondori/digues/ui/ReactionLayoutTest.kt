package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
class ReactionLayoutTest {
    private val layout = ReactionLayout(1f)
    private val all = layout.arrange(115, mapOf("a" to 55, "b" to 55, "c" to 55))

    @Test fun removingTheMiddleChipFadesItInPlaceAndMovesTheNextOneAcrossLines() {
        val fewer = layout.arrange(115, mapOf("a" to 55, "c" to 55))
        val halfway = all.towards(fewer, .5f)
        assertEquals(ReactionSlot(59f, 0f, 55, .5f), halfway.positions["b"])
        assertEquals(ReactionSlot(29.5f, 15f, 55), halfway.positions["c"])
        assertEquals(41, halfway.height)
        assertSame(fewer, all.towards(fewer, 1f))
        assertEquals(ReactionSlot(59f, 0f, 55), fewer.positions["c"])
    }

    @Test fun restoringAChipMidFadeStartsFromTheDisplayedFrame() {
        val fewer = layout.arrange(115, mapOf("a" to 55, "c" to 55))
        val fading = all.towards(fewer, .25f)
        val restored = fading.towards(all, .5f)
        assertEquals(fading.positions, fading.towards(all, 0f).positions)
        assertEquals(.875f, restored.positions.getValue("b").alpha, 0f)
        assertEquals(.9375f, restored.positions.getValue("b").scale, 0f)
        assertEquals(26.25f, restored.positions.getValue("c").y, 0f)
    }

    @Test fun narrowBubblesAndEmptyReactionsHaveNoPhantomFirstLine() {
        val narrow = layout.arrange(34, mapOf("a" to 55))
        assertEquals(34, narrow.width)
        assertEquals(26, narrow.height)
        val start = ReactionFrame.Empty.towards(narrow, 0f)
        assertEquals(0f, start.positions.getValue("a").alpha, 0f)
        assertEquals(.5f, start.positions.getValue("a").scale, 0f)
        assertTrue(narrow.towards(ReactionFrame.Empty, 1f).positions.isEmpty())
    }

    @Test fun fractionalDensitiesRoundComponentsSeparatelyAndFitTheLastPixel() {
        val metrics = ReactionLayout(2.625f)
        assertEquals(69, metrics.height)
        assertEquals(147, metrics.width(1, 0))
        assertEquals(189, metrics.width(2, 0))
        assertEquals(231, metrics.width(3, 0))
        assertEquals(123, metrics.width(0, 17))
        val exact = metrics.arrange(347, mapOf("a" to 147, "b" to 189))
        assertEquals(347, exact.width)
        assertEquals(69, exact.height)
        assertEquals(158f, exact.positions.getValue("b").x, 0f)
    }

    @Test fun aRemainingAvatarSlidesToTheFirstSlotAsItsNeighborShrinks() {
        val retained = ReactionFace(42)
        val removing = ReactionFace(0)
        val arriving = ReactionFace(0, 0f)
        assertEquals(ReactionFace(21), retained.towards(0, .5f))
        assertEquals(ReactionFace(0, .5f), removing.towards(null, .5f))
        assertEquals(ReactionFace(0, .5f), arriving.towards(0, .5f))
        assertEquals(ReactionFace(0, .75f), removing.towards(null, .5f).towards(0, .5f))
    }
}
