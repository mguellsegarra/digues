package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.unit.IntSize

class TableZoomTest {
    @Test fun pinchKeepsTheCellUnderTheFingersAndPanStopsAtEveryEdge() {
        val zoom = TableZoom()
        zoom.viewport = IntSize(900, 1200)
        zoom.content = IntSize(1500, 2000)
        val point = Offset(180f, 130f)
        assertTrue(zoom.transform(point, Offset.Zero, 1.5f))
        assertEquals(point, zoom.origin + point * zoom.scale)
        zoom.transform(point, Offset(-9999f, -9999f), 5f)
        assertEquals(2f, zoom.scale)
        assertEquals(Offset(-2100f, -2800f), zoom.origin)
        zoom.transform(point, Offset(9999f, 9999f), .1f)
        assertEquals(.6f, zoom.scale)
        assertEquals(Offset.Zero, zoom.origin)
        assertFalse(zoom.transform(point, Offset.Zero, Float.NaN))
    }

    @Test fun shortTableIsCenteredByWidthAndTopAligned() {
        val zoom = TableZoom()
        zoom.viewport = IntSize(900, 1200)
        zoom.content = IntSize(670, 245)
        assertEquals(Offset(115f, 0f), zoom.origin)
        assertFalse(zoom.transform(Offset(100f, 250f), Offset(300f, 670f), .5f))
    }

    @Test fun changingTextScaleKeepsTheWholeWidthAfterChoosingFit() {
        val zoom = TableZoom()
        zoom.viewport = IntSize(900, 1200)
        zoom.content = IntSize(1500, 2000)
        assertTrue(zoom.transform(Offset.Zero, Offset.Zero, .01f))
        assertEquals(.6f, zoom.scale)
        zoom.content = IntSize(1800, 2600)
        assertEquals(.5f, zoom.scale)
        zoom.viewport = IntSize(1200, 900)
        assertEquals(2f / 3, zoom.scale)
        zoom.content = IntSize(880, 1500)
        assertEquals(1f, zoom.scale)
    }
}
