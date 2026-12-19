package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import kotlin.math.*

class PhotoGestureTest {
    private val point = ImagePoint(.5f, .5f)
    private val mark = PhotoMark(PaintTool.Sticker, 0, listOf(point), sticker = "star")

    @Test fun rotatedSelectionHandlesFollowTheirVisiblePositionsAndOverlapOnlyWhenSelected() {
        val box = MarkBounds(160f, 140f, 70f, 45f, 90f, false)
        assertEquals(PhotoHandle.Left, box.handle(160f, 70f, 1f, true))
        assertEquals(PhotoHandle.Right, box.handle(160f, 221f, 1f, true))
        assertNull(box.handle(160f, 221f, 1f, false))
        assertEquals(PhotoHandle.Body, box.handle(160f, 140f, 1f, true))
        assertNull(box.handle(250f, 140f, 1f, true))
    }

    @Test fun dragUsesCumulativeSlopButPinchCanMoveImmediately() {
        val gesture = PhotoGesture(mark, 1000f, 500f)
        gesture.move(5f, 5f, false)
        assertEquals(point, gesture.mark.points.first())
        gesture.move(15f, 0f, false)
        assertEquals(ImagePoint(.52f, .51f), gesture.mark.points.first())
        gesture.move(1f, -2f, true)
        assertEquals(.521f, gesture.mark.points.first().x, .0001f)
        assertEquals(.506f, gesture.mark.points.first().y, .0001f)
        gesture.move(-2000f, 1200f, true)
        assertEquals(ImagePoint(0f, 1f), gesture.mark.points.first())
    }

    @Test fun handleScalesAboutCenterAndUnwrapsHalfTurns() {
        val gesture = PhotoGesture(mark, 540f, 640f)
        gesture.dragHandle(370f, 320f, 270f, 520f)
        assertEquals(90f, gesture.mark.rotation, .001f)
        assertEquals(.5f, gesture.mark.scale, .0001f)
        assertEquals(point, gesture.mark.points.first())
        gesture.dragHandle(170f, 321f, 170f, 319f)
        assertEquals(91.146f, gesture.mark.rotation, .01f)
        gesture.dragHandle(270f, 320f, 270f, 320f)
        assertTrue(gesture.mark.weight.isFinite())
    }

    @Test fun angleSnapUsesDifferentEntryAndReleaseThresholds() {
        val gesture = PhotoGesture(mark, 500f, 500f)
        gesture.transform(1f, 86.5f, false)
        assertEquals(90f, gesture.nearAngle)
        assertFalse(gesture.snap(0f))
        assertTrue(gesture.snap(90f))
        gesture.transform(1f, 10.5f, false)
        assertEquals(90f, gesture.mark.rotation)
        gesture.transform(1f, 5f, false)
        assertEquals(102f, gesture.mark.rotation)
        assertNull(gesture.snapped)
        gesture.transform(1f, -12f, false)
        assertTrue(gesture.snap(90f))
        gesture.transform(1f, -.3f, true)
        assertNull(gesture.snapped)
    }

    @Test fun pinchLimitsMatchThePhoneEditorAndBrokenInputsAreIgnored() {
        val gesture = PhotoGesture(mark, 700f, 480f)
        gesture.transform(.0001f, Float.NaN, true)
        assertEquals(.025f, gesture.mark.scale, .0001f)
        gesture.transform(900f, -15f, true)
        assertEquals(1.5f, gesture.mark.scale, .0001f)
        val valid = gesture.mark
        gesture.transform(Float.POSITIVE_INFINITY, Float.NaN, true)
        gesture.move(Float.NaN, 0f, false)
        assertEquals(valid, gesture.mark)
    }

    @Test fun wholePhotoRotationAndFlipAlsoReorientTextAndStickers() {
        val angled = mark.copy(rotation = 25f, points = listOf(ImagePoint(.25f, .75f)))
        val text = angled.copy(tool = PaintTool.Text, sticker = null, label = "Besalú", font = MarkFont.Serif, framed = true)
        val start = PhotoEdit(marks = listOf(angled, text))
        assertEquals(115f, start.rotate().marks.last().rotation)
        assertEquals(-25f, start.mirror().marks.first().rotation)
        assertEquals(start, start.mirror().mirror())
        assertEquals(start, start.rotate().rotate().rotate().rotate())
        assertEquals(listOf(text), start.without(0).marks)
    }
}
