package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.domain.timeline

internal class AlbumSelectionTest : DeviceFlow() {
    @Test fun selectOneTileThenWholeAlbumAndDeselectOnlyOneTile() = launch("diguesSelection") {
        val chat = enterTestChat()
        val caption = "Dues fotos de la passejada"
        val album = timeline(runBlocking { history(chat) }, null).single { it.last.text == caption }
        assertEquals(2, album.messages.size)
        val scroll = ui.onNode(hasScrollToIndexAction())
        val tile = hasContentDescription(caption)
        scroll.performScrollToNode(tile)
        visible(tile).performTouchInput { longClick() }
        ui.onNode(text(R.string.d_select)).performScrollTo().performClick()
        visible(icon(R.string.d_cancel))
        visible(text(R.string.d_reply)).assertIsEnabled()
        val firstTile = isToggleable() and hasContentDescription(album.first.fileName ?: value(R.string.d_photo))
        val captioned = isToggleable() and tile
        val both = isToggleable() and hasContentDescription(app.getString(R.string.d_album_arg, caption))
        visible(firstTile).assertIsOff()
        visible(captioned).assertIsOn()
        visible(both).assertIsOff().performClick()
        visible(text(R.string.d_reply)).assertIsNotEnabled()
        visible(firstTile).assertIsOn().performClick()
        visible(text(R.string.d_reply)).assertIsEnabled()
        visible(captioned).assertIsOn()
        visible(both).assertIsOff()
        click(icon(R.string.d_cancel))
        visible(icon(R.string.d_attach))
        ui.onAllNodes(captioned).assertCountEquals(0)
    }
}
