package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.foundation.layout.Row
import androidx.compose.material3.Text
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import dev.ondori.digues.R
import org.junit.Rule

internal class DeliveryTest {
    @get:Rule val ui = createComposeRule()

    @Test fun changingStatusNeverMovesTheTimeOrTheBubble() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val status = mutableIntStateOf(20)
        val time = "11:08"
        val states = mapOf(20 to R.string.d_sending, 24 to R.string.d_not_sent_cd5f943d,
            26 to R.string.d_delivered, 28 to R.string.d_delivery_read)
        ui.setContent {
            Row {
                Text(time)
                Delivery(status.intValue, Color.White, inBubble = true, animate = true)
            }
        }
        val stamp = ui.onNodeWithText(time)
        val initial = stamp.fetchSemanticsNode().boundsInRoot
        val bounds = stamp.onParent().fetchSemanticsNode().boundsInRoot
        val marker = ui.onNodeWithContentDescription(ctx.getString(R.string.d_sending)).fetchSemanticsNode().boundsInRoot
        ui.mainClock.autoAdvance = false
        try {
            for (next in listOf(24, 20, 26, 28, 20, 28)) {
                ui.runOnIdle { status.intValue = next }
                for (elapsed in listOf(16L, 48L, 100L, 200L)) {
                    ui.mainClock.advanceTimeBy(elapsed)
                    ui.waitForIdle()
                    val label = ctx.getString(states.getValue(next))
                    val box = ui.onNodeWithContentDescription(label).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
                    assertEquals(marker, box)
                    assertEquals(initial, stamp.fetchSemanticsNode().boundsInRoot)
                    assertEquals(bounds, stamp.onParent().fetchSemanticsNode().boundsInRoot)
                }
            }
        } finally {
            ui.mainClock.autoAdvance = true
        }
    }

    @Test fun reducedMotionDoesNotCycleTheClock() {
        ui.setContent { Delivery(20, Color.Black, animate = false) }
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val clock = ui.onNodeWithContentDescription(ctx.getString(R.string.d_sending))
        val image = clock.captureToImage()
        val before = IntArray(image.width * image.height)
        image.readPixels(before)
        assertTrue(before.toSet().size > 1)
        ui.mainClock.advanceTimeBy(875L)
        val after = IntArray(before.size)
        clock.captureToImage().readPixels(after)
        assertArrayEquals(before, after)
    }
}
