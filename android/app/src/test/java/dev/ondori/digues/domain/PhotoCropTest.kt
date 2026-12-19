package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
internal class PhotoCropTest {
    private val landscape = PhotoEdit().lockCrop(CropRatio(4, 3), 2f)
    private fun ratio(crop: Crop, aspect: Float) = crop.width * aspect / crop.height

    @Test fun eightPresetsFollowOrientationAndCanBeUnlockedWithoutMovingTheEdges() {
        val wide = CropRatio.choices(true)
        assertEquals(listOf("1:1", "3:2", "5:3", "4:3", "5:4", "7:5", "16:9"), wide.drop(1).map { it.label })
        assertEquals(CropRatio.choices(false), wide.map { it.rotated() })
        assertFalse(PhotoEdit().lockCrop(CropRatio.Original, 1.5f).changed)
        for (choice in wide) {
            val edit = PhotoEdit().lockCrop(choice, 2f)
            assertEquals(choice.value(2f), ratio(edit.crop, 2f), .00001f)
            val rotated = edit.rotate()
            assertEquals(choice.rotated(), rotated.lockedRatio)
            assertEquals(1f / choice.value(2f), ratio(rotated.crop, .5f), .00001f)
            val unlocked = rotated.lockCrop(choice.rotated(), .5f)
            assertNull(unlocked.lockedRatio)
            assertEquals(rotated.crop, unlocked.crop)
            assertEquals(choice, edit.mirror().lockedRatio)
        }
    }

    @Test fun nearbyTouchesBelongToAnEdgeButDistantShadedPointsDoNotDragIt() {
        val crop = Crop(.25f, .125f, .75f, .875f)
        assertEquals(-1 to -1, crop.grip(242f, 136f, 1000f, 1000f, 16f))
        assertEquals(1 to 0, crop.grip(764f, 720f, 1000f, 1000f, 16f))
        assertEquals(0 to 0, crop.grip(331f, 271f, 1000f, 1000f, 16f))
        assertNull(crop.grip(100f, 100f, 1000f, 1000f, 16f))
    }

    @Test fun lockedEdgesAndCornersRespectPhysicalMinimumAndOppositeAnchor() {
        val start = landscape.crop
        for (x in -1..1) for (y in -1..1) if (x != 0 || y != 0) {
            for (shift in listOf(-2000f, -80f, 0f, 210f, 2000f)) {
                val moved = landscape.dragCrop(shift, shift / 2f, x, y, 1000f, 500f, 96f)
                assertEquals(4f / 3, ratio(moved, 2f), .00001f)
                assertTrue(moved.width * 1000 >= 95.999f && moved.height * 500 >= 95.999f)
                if (x < 0) assertEquals(start.right, moved.right) else assertEquals(start.left, moved.left)
                if (y < 0) assertEquals(start.bottom, moved.bottom) else assertEquals(start.top, moved.top)
            }
        }
        assertEquals(start, landscape.dragCrop(Float.NaN, 0f, 1, 0, 1000f, 500f, 96f))
    }

    @Test fun centerPanAndPinchPreserveShapeAndStayOnImage() {
        val crop = landscape.crop
        val point = ImagePoint(.5f, .5f)
        val zoomed = crop.pinch(2f, point, ImagePoint(.02f, .04f), 1000f, 500f, 96f)
        assertEquals(4f / 3, ratio(zoomed, 2f), .00001f)
        assertEquals(.48f, (zoomed.left + zoomed.right) / 2, .00001f)
        assertEquals(.46f, (zoomed.top + zoomed.bottom) / 2, .00001f)
        val min = zoomed.pinch(500f, point, ImagePoint(20f, 30f), 1000f, 500f, 96f)
        assertEquals(0f, min.left)
        assertEquals(0f, min.top)
        assertEquals(96f, min.height * 500, .00001f)
        val max = zoomed.pinch(.02f, point, ImagePoint(0f, 0f), 1000f, 500f, 96f)
        assertEquals(1f, max.height, .00001f)
        assertEquals(4f / 3, ratio(max, 2f), .00001f)
        assertEquals(zoomed, zoomed.pinch(0f, point, point, 1000f, 500f, 96f))
    }

    @Test fun unlockingRestoresIndependentAxesWithAGestureMinimum() {
        val unlocked = landscape.copy(lockedRatio = null)
        val moved = unlocked.dragCrop(900f, 400f, -1, 0, 1000f, 500f, 64f)
        assertEquals(64f, moved.width * 1000, .0001f)
        assertEquals(1f, moved.height)
        assertEquals(landscape.crop, landscape.dragCrop(0f, 0f, -1, -1, 1000f, 500f, 64f))
    }
}
