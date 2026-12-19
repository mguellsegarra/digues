package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.Manifest
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.getDraft
import dev.ondori.digues.core.ChatKey

internal class VoiceUiTest : DualProfileFlow() {
    @Test fun lockTrimResetResumeAndDiscardPreserveHistory() = launch("diguesVoice", listOf(Manifest.permission.RECORD_AUDIO)) {
        val chat = if (store.profiles.size == 1) enterTestChat() else {
            dual()
            val id = active(first)
            val peer = requireNotNull(store.dialogs).all.single { it.name == "Test Peer" && it.isEncrypted }
            click(hasText(peer.name) and hasClickAction())
            visible(icon(R.string.d_attach))
            ChatKey(id, peer.id)
        }
        val before = runBlocking { history(chat) }.filter { it.isOutgoing }.map { it.id }.toSet()
        check(runBlocking { store.client.getDraft(chat) } == null)
        val mic = icon(R.string.d_record_voice_message)
        val cancel = icon(R.string.d_discard_voice_message)
        val delayPassed = SemanticsMatcher("recorder displays at least 1 second") { node ->
            node.config.getOrElseNullable(SemanticsProperties.Text) { null }?.any {
                Regex("""0:(0[1-9]|[1-5]\d)\.\d""").matches(it.text)
            } == true
        }
        val left = icon(R.string.d_trim_start)
        val right = icon(R.string.d_trim_end)
        val trim = icon(R.string.d_voice_message_position) and hasAnySibling(left)
        fun range(m: SemanticsMatcher) = visible(m).fetchSemanticsNode().config[SemanticsProperties.ProgressBarRangeInfo]
        fun move(m: SemanticsMatcher, value: Float) {
            visible(m).performSemanticsAction(SemanticsActions.SetProgress) { assertTrue(it(value)) }
            ui.waitForIdle()
            assertEquals(value, range(m).current, 2f)
        }
        visible(mic).performTouchInput { swipe(center, center - Offset(0f, height * 3.5f), 540) }
        visible(delayPassed)
        click(icon(R.string.d_pause))
        val beforeTrim = visible(trim).fetchSemanticsNode().boundsInRoot
        val initialEnd = range(right).current
        assertTrue(initialEnd >= 950f)
        assertTrue(range(left).steps >= 3)
        move(left, 100f)
        move(right, initialEnd - 100f)
        assertEquals(initialEnd - 200f, range(trim).range.endInclusive, 1f)
        move(trim, 260f)
        visible(icon(R.string.d_play_voice_message) and hasAnySibling(left))
        assertEquals(100f, range(left).current, 0f)
        click(icon(R.string.d_reset))
        assertEquals(0f, range(left).current, 0f)
        assertEquals(initialEnd, range(right).current, 0f)
        visible(trim).performTouchInput { down(Offset(4f, centerY)); moveBy(Offset(width * .36f, 0f)); cancel() }
        ui.waitForIdle()
        assertEquals(0f, range(left).current, 0f)
        visible(trim).performTouchInput { swipe(Offset(3f, centerY), Offset(width * .26f, centerY), 340) }
        visible(icon(R.string.d_reset))
        assertEquals(beforeTrim, visible(trim).fetchSemanticsNode().boundsInRoot)
        visible(trim).performTouchInput { swipe(Offset(width - 3f, centerY), Offset(width * .86f, centerY), 320) }
        assertEquals(beforeTrim, visible(trim).fetchSemanticsNode().boundsInRoot)
        click(icon(R.string.d_reset))
        click(mic)
        val sixSeconds = SemanticsMatcher("recording long enough to make a narrow selection") { node ->
            node.config.getOrElseNullable(SemanticsProperties.Text) { null }?.any {
                Regex("""0:(0[6-9]|[1-5]\d)\.\d""").matches(it.text)
            } == true
        }
        visible(sixSeconds)
        click(icon(R.string.d_pause))
        val end = range(right).current
        move(left, end - 500f)
        val play = icon(R.string.d_play_voice_message) and hasAnySibling(left)
        val button = visible(play).fetchSemanticsNode().boundsInRoot
        assertTrue("The chip must not cover the trim handle",
            button.right < visible(left).fetchSemanticsNode().boundsInRoot.left)
        visible(play).performTouchInput { click(center) }
        visible(icon(R.string.d_pause_voice_message) and hasAnySibling(left))
        click(cancel)
        visible(mic).performTouchInput { swipe(center, center - Offset(width * 3.5f, 0f), 520) }
        visible(icon(R.string.d_attach))
        ui.onNode(cancel).assertDoesNotExist()
        val after = runBlocking { history(chat) }.filter { it.isOutgoing }.map { it.id }.toSet()
        assertEquals(before, after)
    }
}
