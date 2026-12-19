package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*

internal class ChatUiTest : DeviceFlow() {
    @Test fun reactSwipeAndSendQuotedReply() = launch("diguesFirstReply") {
        val key = enterTestChat()
        val greeting = "Hola, Ada! 👋 Com va el viatge?"
        val reply = "Molt bé! Acabo d’arribar a Girona 🚆"
        val rows = runBlocking { history(key) }
        val original = rows.single { !it.isOutgoing && it.text == greeting }
        check(rows.none { it.isOutgoing && it.text == reply })
        check(runBlocking { store.client.getDraft(key) } == null)
        if (original.reactions?.reactions?.none { it.isFromSelf && it.emoji == "👍" } != false) {
            visible(hasText(greeting)).performTouchInput { longClick() }
            click(hasText("👍"))
            awaitHistory(key) { list -> list.any { it.id == original.id && it.reactions?.reactions?.any { r ->
                r.isFromSelf && r.emoji == "👍"
            } == true } }
        }
        visible(hasText(greeting)).performTouchInput { swipeLeft() }
        visible(icon(R.string.d_cancel_reply))
        visible(hasSetTextAction()).performTextReplacement(reply)
        click(icon(R.string.d_send))
        val history = awaitHistory(key) { list -> list.any { it.text == reply && it.isOutgoing && it.state >= 24 } }
        val sent = history.single { it.isOutgoing && it.text == reply }
        assertEquals(original.id, sent.quote?.messageId)
        assertTrue(sent.state >= 26)
        visible(hasText(reply))
        runBlocking { store.client.command("wait_for_all_work_done", key.accountId) }
    }
}
