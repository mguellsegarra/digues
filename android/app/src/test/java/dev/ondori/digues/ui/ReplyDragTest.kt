package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
internal class ReplyDragTest {
    @Test fun physicalStartDiscardsInitialDisplacement() {
        val drag = ReplyDrag(2.625f, 420f, 564f, 2153f)
        drag.move(498f, 2153f)
        assertFalse(drag.started)
        drag.move(497f, 2153f)
        assertTrue(drag.started)
        assertEquals(0, drag.offset)
        drag.move(445f, 2153f)
        assertFalse(drag.visible)
        drag.move(444f, 2153f)
        assertTrue(drag.visible)
        assertEquals(0f, drag.progress, .0001f)
        drag.move(365f, 2153f)
        assertTrue(drag.ready)
        assertEquals(1f, drag.progress, .0001f)
        drag.move(0f, 2153f)
        assertEquals(-210, drag.offset)
        drag.move(366f, 2153f)
        assertFalse(drag.ready)
        drag.move(650f, 2153f)
        assertEquals(0, drag.offset)
        assertFalse(drag.visible)
    }

    @Test fun verticalAndRightwardMotionCannotQuote() {
        val drag = ReplyDrag(3f, 480f, 340f, 92f)
        drag.move(600f, 92f)
        assertFalse(drag.started)
        drag.move(230f, 131f)
        assertFalse(drag.started)
        drag.move(40f, 228f)
        assertFalse(drag.started)
        assertFalse(drag.ready)
    }

    @Test fun accessibilityTextScaleDoesNotChangePhysicalStartOrRelease() {
        val drag = ReplyDrag(1f, 0f, 100f, 15f)
        drag.move(75f, 15f)
        assertFalse(drag.started)
        drag.move(74f, 15f)
        assertTrue(drag.started)
        drag.move(25f, 20f)
        assertFalse(drag.ready)
        drag.move(24f, 20f)
        assertTrue(drag.ready)
    }
}
