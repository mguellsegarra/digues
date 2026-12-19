package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.ui.test.*
import androidx.compose.ui.graphics.toPixelMap
import kotlin.math.abs
import dev.ondori.digues.R
import dev.ondori.digues.core.*

internal class SavedMessagesTest : DualProfileFlow() {
    @Test fun composeAndReopenFromTheSameProfile() = launch("diguesSaved") {
        val account = if (store.profiles.size == 1) paired().accountId else {
            dual()
            check(store.profile?.name == first)
            active(first)
        }
        val row = requireNotNull(store.dialogs).all.single { it.isSelfTalk }
        val chat = ChatKey(account, row.id)
        check(runBlocking { store.client.getDraft(chat) } == null)
        val trip = listOf(
            """
               Prova de Digues · Girona

               Dissabte
               09.15  Arribada a l’estació
               09.30  Esmorzar al barri vell
               10.15  Banys Àrabs
               11.00  Passeig de la muralla
               12.00  Jardins dels Alemanys
               13.00  Pont de Pedra
               14.00  Dinar a la plaça del Vi

               A la tarda
               16.00  Cases de l’Onyar
               16.30  Rambla de la Llibertat
               17.30  El Call
               18.15  Plaça dels Jurats
               19.00  Pont de les Peixateries
               19.30  Fotos al riu
               20.00  Tornada cap a l’estació

               Per a la motxilla
               • Aigua
               • Bateria de la càmera
               • Targeta de memòria
               • Jaqueta fina
               • Ulleres de sol
               • Bitllets del tren

               Si plou
               Comencem pel museu i deixem la muralla per a la tarda.
               """.trimIndent(),
            """
               Prova de Digues · Passeig

               La ruta a peu
               1. Pont de Pedra
               2. Plaça del Vi
               3. Pujada de Sant Domènec
               4. Catedral
               5. Passeig Arqueològic
               6. Banys Àrabs
               7. Sant Feliu
               8. Plaça de la Independència
               9. Devesa

               Ens trobem al pont a les set?
               """.trimIndent(),
            "Sortim a les set"
        )
        val previous = runBlocking { history(chat) }.map { it.text }
        fun openChat() {
            visibleDialog(row.name).performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.OnClick)
            visible(icon(R.string.d_attach))
        }
        openChat()
        for (body in trip) {
            if (body in previous) continue
            visible(hasSetTextAction()).performTextReplacement(body)
            click(icon(R.string.d_send))
            awaitHistory(chat) { messages -> messages.any { it.text == body && it.isOutgoing } }
        }
        click(icon(R.string.d_back))
        visible(icon(R.string.d_new_message))
        openChat()
        val message = hasText(trip.last())
        fun openMenu() {
            val bounds = visible(message).fetchSemanticsNode().boundsInRoot
            val before = ui.onRoot().captureToImage().toPixelMap()
            visible(message).performTouchInput { longClick() }
            visible(text(R.string.d_read_aloud))
            ui.waitForIdle()
            val lifted = ui.onRoot().captureToImage().toPixelMap()
            val right = bounds.right.toInt()
            val bottom = bounds.bottom.toInt()
            var samples = 0
            var unchanged = 0
            for (x in (right - (bounds.width * .35f).toInt()) until right - (bounds.width * .10f).toInt()) {
                for (y in (bottom - (bounds.height * .85f).toInt()) until bottom - (bounds.height * .15f).toInt()) {
                    val a = before[x, y]
                    val b = lifted[x, y]
                    if (abs(a.red - b.red) + abs(a.green - b.green) + abs(a.blue - b.blue) < .085f) unchanged++
                    samples++
                }
            }
            assertTrue("The menu must preserve the bubble under the finger ($unchanged/$samples)", unchanged > samples * .90f)
        }

        openMenu()
        ui.onRoot().performTouchInput { click(topRight - androidx.compose.ui.geometry.Offset(42f, -160f)) }
        visible(message)
        visible(message).performTouchInput { swipe(center, centerLeft + androidx.compose.ui.geometry.Offset(8f, 0f), 250) }
        click(icon(R.string.d_cancel_reply))
        visible(message).performTouchInput {
            down(center)
            moveBy(androidx.compose.ui.geometry.Offset(-80f, 0f))
            moveBy(androidx.compose.ui.geometry.Offset(-32f, 0f))
            up()
        }
        ui.onNode(icon(R.string.d_cancel_reply)).assertDoesNotExist()
        visible(message).performTouchInput {
            down(centerRight - androidx.compose.ui.geometry.Offset(24f, 0f))
            moveBy(androidx.compose.ui.geometry.Offset(-120f, 0f))
            moveBy(androidx.compose.ui.geometry.Offset(-220f, 0f))
            cancel()
        }
        ui.onNode(icon(R.string.d_cancel_reply)).assertDoesNotExist()
        openMenu()
        ui.onNode(text(R.string.d_original_message)).performScrollTo().assertIsDisplayed()
        click(text(R.string.d_reply))
        click(icon(R.string.d_cancel_reply))
        val itinerary = hasText("Prova de Digues · Passeig", substring = true)
        fun gap() = visible(message).fetchSemanticsNode().boundsInRoot.top -
            visible(itinerary).fetchSemanticsNode().boundsInRoot.bottom
        val beforeSelection = gap()
        visible(message).performTouchInput { click() }
        click(icon(R.string.d_emoji))
        val selectButton = ui.onNode(text(R.string.d_select)).performScrollTo().assertIsDisplayed()
        val select = selectButton.fetchSemanticsNode()
        assertTrue("The whole Select row must scroll above the keyboard", select.boundsInWindow.height >= select.size.height - 1f)
        selectButton.performTouchInput { click() }
        visible(icon(R.string.d_cancel))
        ui.waitForIdle()
        assertEquals(beforeSelection, gap(), 1f)
        visible(hasContentDescription(trip.last()) and isToggleable()).assertIsOn()
        visible(itinerary).performTouchInput { click() }
        visible(text(R.string.d_reply)).assertIsNotEnabled()
        click(icon(R.string.d_cancel))
        visible(message)
        val saved = runBlocking { history(chat) }
        assertTrue(trip.all { expected -> saved.count { it.text == expected && it.isOutgoing } == 1 })
    }
}
