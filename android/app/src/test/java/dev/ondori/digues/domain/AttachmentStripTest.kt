package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
class AttachmentStripTest {
    @Test fun centersEachSelectedTabOnSmallScreensIncludingLongTranslations() {
        for (scale in listOf(1f, 2f, 2.625f, 3.5f)) {
            val viewport = (302 * scale).toInt()
            val strip = AttachmentStrip(listOf(42, 17, 138, 29, 68, 51, 101).map { (it * scale).toInt() }, scale, viewport)
            for ((i, width) in strip.widths.withIndex()) {
                val visibleStart = strip.left(i) - strip.reveal(i)
                assertTrue(visibleStart >= 0)
                assertTrue(visibleStart + width <= viewport)
                assertTrue(width in (48 * scale).toInt()..(84 * scale).toInt() + 1)
            }
            assertEquals(0, strip.reveal(0))
            assertEquals(strip.widths.sum() - viewport, strip.reveal(strip.widths.lastIndex))
        }
    }

    @Test fun compactSixTabLayoutLeavesAllActionsVisible() {
        val strip = AttachmentStrip(listOf(69, 33, 75, 35, 83, 39), 2f, 648)
        assertEquals(648, strip.widths.sum())
        assertTrue(strip.widths.all { it >= 96 })
        assertEquals(0, strip.reveal(5))
    }

    @Test fun spreadsFractionalSpaceWithoutScrollOrTrailingGap() {
        val strip = AttachmentStrip(listOf(52, 98, 31, 10, 90), 2f, 951)
        assertEquals(951, strip.widths.sum())
        assertEquals(0, strip.reveal(4))
        assertEquals(0, strip.left(0))
    }

    @Test fun exactMenuCentersAndRemainderAt420Dpi() {
        val strip = AttachmentStrip(listOf(98, 50, 108, 54, 121, 55), 2.625f, 1022)
        assertEquals(listOf(190, 142, 197, 146, 197, 150), strip.widths)
        assertEquals(1022, strip.widths.sum())
    }
}
