package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.unit.IntSize

class CallPreviewTest {
    private val video = IntSize(248, 528)
    private fun bounds(top: Int = 374, controls: Int = 340, visible: Float = 1f) =
        PreviewBounds.measure(1080, 2298, video, top, controls, 2.625f, visible)

    @Test fun previewRestoresTheSameRelativePointAfterTheCameraOrControlsChange() {
        val old = bounds()
        val relative = Offset(.25f, .8f)
        assertEquals(Offset(42f, 395f), old.min)
        assertEquals(Offset(790f, 1388f), old.max)
        val fraction = old.relative(old.at(relative), Offset.Zero)
        assertEquals(relative.x, fraction.x, .00001f)
        assertEquals(relative.y, fraction.y, .00001f)
        val hidden = bounds(visible = 0f)
        assertEquals(Offset(42f, 42f), hidden.min)
        assertEquals(Offset(790f, 1728f), hidden.max)
        assertTrue(hidden.at(fraction).y > old.at(fraction).y)
        assertEquals(Offset(42f, 1096f), bounds(top = 1075).min)
    }

    @Test fun aDragOutsideTheWindowSettlesAboveTheButtonsAndBelowTheName() {
        val limits = bounds(top = 1075, controls = 395)
        val before = Offset(.55f, .48f)
        assertEquals(Offset(0f, 1f), limits.relative(Offset(-80f, 2500f), before))
        assertEquals(Offset(1f, 0f), limits.relative(Offset(2000f, 613f), before))
        assertTrue(limits.at(Offset(0f, 1f)).y + video.height < 2298 - 395)
        assertTrue(limits.at(Offset(0f, 0f)).y > 1075)
    }

    @Test fun tinySplitScreenBoundsDoNotLoseAPositionThatWillFitAfterRotation() {
        val tiny = PreviewBounds.measure(100, 145, IntSize(72, 64), 132, 112, 3f, 1f)
        val original = Offset(.15f, .89f)
        assertEquals(original, tiny.relative(Offset.Zero, original))
        assertEquals(Offset(14f, 40.5f), tiny.at(original))
    }
}
