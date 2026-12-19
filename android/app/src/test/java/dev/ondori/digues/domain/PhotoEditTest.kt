package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
class PhotoEditTest {
    @Test fun rotatingAndFlippingCarryTheCropAndInkWithThePhoto() {
        val stroke = PhotoMark(PaintTool.Pen, 0, listOf(ImagePoint(.25f, .5f)))
        val edit = PhotoEdit(crop = Crop(.25f, .125f, .5f, .875f), marks = listOf(stroke))
        assertEquals(edit, edit.rotate().rotate().rotate().rotate())
        assertEquals(edit, edit.mirror().mirror())
        assertEquals(edit.rotate().rotate().rotate(), edit.mirror().rotate().mirror())
        assertEquals(ImagePoint(.50f, .25f), edit.rotate().marks.single().points.single())
        assertEquals(.5f, edit.rotate().aspect(140, 70), .00001f)
    }

    @Test fun draggingHandlesProtectsTheMinimumAndKeepsTheCropInside() {
        val crop = Crop.centered(1f, 2f)
        assertEquals(Crop(.25f, 0f, .75f, 1f), crop)
        val moved = crop.move(2f, -23f, 0, 0)
        assertEquals(Crop(.5f, 0f, 1f, 1f), moved)
        val smaller = crop.move(.99f, .99f, -1, -1)
        assertEquals(.08f, smaller.width, .0001f)
        assertEquals(.08f, smaller.height, .0001f)
        assertEquals(crop, crop.move(0f, 0f, 0, 0))
    }
}
