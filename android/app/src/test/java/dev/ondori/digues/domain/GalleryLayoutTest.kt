package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
class GalleryLayoutTest {
    @Test fun portraitMatchesCameraAndPhotoSlotsAt420Dpi() {
        val single = GalleryLayout(1080, 2.625f, false, 2, true)
        assertEquals(352, single.side)
        assertEquals(6, single.gap)
        assertEquals(6, single.inset)
        assertEquals(364, single.height)
        assertEquals(1, single.cameraRows)
        val two = GalleryLayout(1080, 2.625f, false, 3, true)
        assertEquals(2, two.cameraRows)
        assertEquals(722, two.height)
        assertEquals(3, two.besideCamera)
        assertEquals(0, two.plainRows)
        val multiple = GalleryLayout(1080, 2.625f, false, 8, true)
        assertEquals(4, multiple.besideCamera)
        assertEquals(4, multiple.plainStart(0))
        assertEquals(7, multiple.plainStart(1))
        assertEquals(2, multiple.plainRows)
    }

    @Test fun noCellIsClippedSkippedOrRepeatedOnEitherSideOfTheCamera() {
        for (density in listOf(1f, 1.5f, 2.625f, 3f, 3.5f, 4f)) {
            for (width in listOf(320, 411, 530, 600, 640)) for (landscape in listOf(false, true)) {
                val px = (width * density).toInt()
                for (camera in listOf(false, true)) for (count in 0..68) {
                    val grid = GalleryLayout(px, density, landscape, count, camera)
                    assertEquals(if (landscape || width >= 600) 4 else 3, grid.columns)
                    assertTrue(grid.inset >= grid.gap)
                    assertTrue(2 * grid.inset + grid.columns * (grid.side + grid.gap) - grid.gap in px - 1..px)
                    val order = buildList {
                        addAll(0 until grid.besideCamera)
                        repeat(grid.plainRows) { row ->
                            val start = grid.plainStart(row)
                            addAll(start until minOf(start + grid.columns, count))
                        }
                    }
                    assertEquals((0 until count).toList(), order)
                }
            }
        }
    }
}
