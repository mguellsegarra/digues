package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import dev.ondori.digues.R

internal class GlassTabTest : DeviceFlow() {
    @Test fun tabsCommitOnlyOnReleaseAndPreserveSelectionOnCancel() = launch("diguesTabs") {
        paired()
        fun tab(label: Int) = text(label) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)
        val chats = tab(R.string.d_chats)
        val contacts = tab(R.string.d_contacts)
        val settings = tab(R.string.d_settings)
        val from = visible(chats).assertIsSelected().fetchSemanticsNode().boundsInRoot.center
        val to = visible(settings).assertIsNotSelected().fetchSemanticsNode().boundsInRoot.center
        val mid = visible(contacts).assertIsNotSelected().fetchSemanticsNode().boundsInRoot.center
        assertTrue(from.x < mid.x && mid.x < to.x)
        assertEquals(from.y, to.y, 1f)

        fun slide(cancelDrag: Boolean) {
            ui.onRoot().performTouchInput {
                down(from)
                advanceEventTime(viewConfiguration.longPressTimeoutMillis + 80)
                moveBy(Offset(1f, 0f))
                moveTo(mid, 110)
                moveTo(to, 110)
                if (cancelDrag) cancel() else up()
            }
            ui.waitForIdle()
        }

        slide(true)
        visible(chats).assertIsSelected()
        slide(false)
        visible(settings).assertIsSelected()
        visible(text(R.string.d_profiles))
        click(contacts)
        visible(contacts).assertIsSelected()
        visible(text(R.string.d_new_group))
        click(chats)
        visible(chats).assertIsSelected()
        visible(hasText("Test Peer") and hasClickAction())
        visible(icon(R.string.d_new_message))
    }
}
