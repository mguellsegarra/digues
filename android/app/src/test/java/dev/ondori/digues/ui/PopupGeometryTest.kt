package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.unit.*

internal class PopupGeometryTest {
    @Test fun bottomTouchFitsTheActionsAboveNavigation() {
        val offset = popupPosition(IntSize(1080, 2424), IntSize(798, 1468), Offset(770f, 2153f), 2.625f, 142, 168)
        assertEquals(IntOffset(48, 788), offset)
    }

    @Test fun keyboardAndCutoutConstrainTopAndBottom() {
        val viewport = IntSize(720, 1400)
        val popup = IntSize(608, 550)
        assertEquals(82, popupPosition(viewport, popup, Offset.Zero, 2f, 82, 610).y)
        assertEquals(240, popupPosition(viewport, popup, Offset(710f, 1000f), 2f, 82, 610).y)
        assertEquals(IntOffset(56, 240), popupPosition(viewport, popup, Offset.Unspecified, 2f, 82, 610))
    }

    @Test fun actionPanelFadesAsOneWhileTheReactionPillRevealsFromTheRight() {
        assertEquals(.95f, PopupMotion.scale(0f), 0f)
        assertEquals(0f, PopupMotion.alpha(0f), 0f)
        assertEquals(.5f, PopupMotion.alpha(75f), .00001f)
        assertEquals(1f, PopupMotion.alpha(150f), 0f)
        assertTrue(PopupMotion.scale(150f) > 1f)
        assertEquals(1f, PopupMotion.scale(200f), 0f)
        assertEquals(.75f, PopupMotion.left(0f), 0f)
        assertEquals(.25f, PopupMotion.left(.75f), 0f)
        assertEquals(0f, PopupMotion.left(1.02f), 0f)
        assertEquals(1f, PopupMotion.reactions(250f), 0f)
    }

    @Test fun mostOfTheSelectedCardStaysReadableWhenThereIsSpace() {
        val actions = IntRect(158, 1006, 683, 2256)
        val card = IntRect(215, 1574, 1066, 2191)
        assertEquals(150, avoidCard(853, 1403, actions, card, 63, 2256, 21))
        assertEquals(853, avoidCard(853, 1403, actions, card, 200, 2256, 21))
        assertEquals(853, avoidCard(853, 1403, actions, IntRect(745, 1574, 1066, 2191), 63, 2256, 21))
        assertEquals(721, avoidCard(85, 1403, IntRect(158, 238, 683, 1488),
            IntRect(130, 320, 867, 700), 63, 2256, 21))
    }

    @Test fun reactionPointerClearsWiderMenusAtLargeFontSizes() {
        assertEquals(110, popupInset(798 - 525, 2.625f))
        val spare = 798 - 616
        val x = popupInset(spare, 2.625f)
        assertTrue("The menu covers a pointer dot", x + 616 <= 798 - 51 * 2.625f)
        assertTrue(x >= 0)
    }

    @Test fun reactionIconsAppearFromTheRightAndTheTailGrowsAfterTheMaskIsVisible() {
        assertEquals(0f, PopupMotion.pointer(.25f), 0f)
        assertEquals(.5f, PopupMotion.pointer(.625f), 0f)
        assertEquals(1f, PopupMotion.pointer(1.02f), 0f)
        assertEquals(0f, PopupMotion.reactionScale(80f, 0, 8), 0f)
        assertTrue(PopupMotion.reactionScale(80f, 6, 8) > .9f)
        assertTrue(PopupMotion.reactionScale(190f, 7, 8) > 1f)
        for (i in 0..7) assertEquals(1f, PopupMotion.reactionScale(PopupMotion.duration.toFloat(), i, 8), .000001f)
    }
}
