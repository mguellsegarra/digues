package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import androidx.compose.foundation.layout.Column
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import dev.ondori.digues.R
import java.time.LocalDate
import org.junit.Rule

internal class HistorySeparatorsTest {
    @get:Rule val ui = createComposeRule()

    @Test fun anUnreadDayBeginsWithTheDividerThenTheDate() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        ui.setContent { Column { HistorySeparators(unread = true, date = LocalDate.now()) } }
        fun bounds(id: Int) = ui.onNodeWithText(app.getString(id)).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val divider = bounds(R.string.d_unread_messages)
        val day = bounds(R.string.d_today)
        assertTrue(divider.bottom < day.top)
        assertEquals(divider.center.x, day.center.x, 1f)
    }
}
