package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
class ProfileCollapseTest {
    @Test fun halfVisibleSettlesAtTheTopAndDoesNotSnapAgainAfterCollapse() {
        val frame = ProfileCollapse(280f, -42f, 237f, 63f)
        assertNull(frame.settle(0))
        assertEquals(0, frame.settle(1))
        assertEquals(0, frame.settle(161))
        assertEquals(322, frame.settle(162))
        assertNull(frame.settle(322))
        assertNull(frame.settle(900))
        assertEquals(1f, frame.scale(frame.visible(0)), .0001f)
        assertEquals(63f / 237f, frame.scale(frame.visible(620)), .0001f)
    }

    @Test fun roundCutoutChangesTheTravelAndCameraHidesInTheFirstQuarter() {
        val frame = ProfileCollapse(281.5f, 31f, 237f, 24f)
        assertEquals(251, frame.settle(248))
        assertEquals(0f, frame.visible(251), 0f)
        assertEquals(1f, frame.cameraAlpha(frame.visible(0)), 0f)
        assertEquals(.5f, frame.cameraAlpha(.875f), .00001f)
        assertEquals(0f, frame.cameraAlpha(frame.visible(63)), 0f)
        assertEquals(24f / 237f, frame.scale(0f), .0001f)
    }
}
