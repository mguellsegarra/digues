package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import dev.ondori.digues.R
import dev.ondori.digues.domain.RequestDecision
import org.junit.Rule

internal class RequestOptionsTest {
    @get:Rule val ui = createComposeRule()

    @Test fun cancelNeverResolvesAndDangerousActionsNeedTheMatchingConfirmation() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val received = mutableListOf<RequestDecision>()
        val busy = mutableStateOf(false)
        val name = "Núria Pujol"
        ui.setContent {
            CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, 1.3f)) {
                Box(Modifier.width(320.dp)) { RequestOptions(name, "Single", busy.value) { received.add(it) } }
            }
        }
        fun label(id: Int) = hasText(ctx.getString(id))
        fun tap(id: Int) = ui.onNode(label(id) and hasClickAction()).assertIsDisplayed().performClick()
        fun confirm(id: Int) = ui.onNode(label(id) and hasAnyAncestor(isDialog())).assertIsDisplayed().performClick()
        val del = ui.onNodeWithContentDescription(ctx.getString(R.string.d_delete))
        val accept = ui.onNode(label(R.string.d_accept))
        val block = ui.onNode(label(R.string.d_block))
        val question = ui.onNodeWithText(ctx.getString(R.string.d_arg_wants_to_chat_with_you, name))
        assertTrue(question.assertIsDisplayed().fetchSemanticsNode().boundsInRoot.bottom <=
            accept.assertIsDisplayed().fetchSemanticsNode().boundsInRoot.top)
        assertTrue(block.assertIsDisplayed().fetchSemanticsNode().boundsInRoot.right <= accept.fetchSemanticsNode().boundsInRoot.left)
        del.assertIsDisplayed().performClick()
        ui.onNode(label(R.string.d_delete_this_chat_and_its_messages_from_all_your_devices)).assertIsDisplayed()
        tap(R.string.d_cancel)
        block.performClick()
        ui.onNodeWithText(ctx.getString(R.string.d_block_arg, name)).assertIsDisplayed()
        tap(R.string.d_cancel)
        ui.runOnIdle { assertTrue(received.isEmpty()) }
        block.performClick()
        confirm(R.string.d_block)
        del.performClick()
        confirm(R.string.d_delete)
        accept.performClick()
        ui.runOnIdle {
            assertEquals(listOf(RequestDecision.Block, RequestDecision.Delete, RequestDecision.Accept), received)
            busy.value = true
        }
        del.assertIsNotEnabled()
        block.assertIsNotEnabled()
        accept.assertIsNotEnabled()
    }

    @Test fun changingARequestToAGroupClosesBlockAndKeepsExplicitDeletionSeparate() {
        val ctx = InstrumentationRegistry.getInstrumentation().targetContext
        val received = mutableListOf<RequestDecision>()
        val kind = mutableStateOf("Single")
        ui.setContent { Box(Modifier.width(320.dp)) { RequestOptions("Girona", kind.value, false) { received.add(it) } } }
        val block = ctx.getString(R.string.d_block)
        ui.onNodeWithText(block).performClick()
        ui.onNodeWithText(ctx.getString(R.string.d_block_arg, "Girona")).assertIsDisplayed()
        ui.runOnIdle { kind.value = "Group" }
        ui.onNodeWithText(block).assertDoesNotExist()
        ui.onNodeWithText(ctx.getString(R.string.d_accept)).assertIsDisplayed()
        ui.onNodeWithContentDescription(ctx.getString(R.string.d_delete)).performClick()
        ui.onNodeWithText(ctx.getString(R.string.d_delete_this_chat_and_its_messages_from_all_your_devices)).assertIsDisplayed()
        ui.runOnIdle { assertTrue(received.isEmpty()) }
        ui.onNodeWithText(ctx.getString(R.string.d_delete)).performClick()
        ui.runOnIdle { assertEquals(listOf(RequestDecision.Delete), received) }
    }
}
