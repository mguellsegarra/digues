package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*

internal class PendingAttachmentsTest {
    private val sender = ContactInfo(20, "Ada", "", "#ff0000")
    private val photo = ChatMessage(42, 17, 20, " [Image – 1.10 MiB]", 10, 5, 5, 5, sender, "Text",
        dimensionsWidth = 800, dimensionsHeight = 600, fileBytes = 1153433, downloadState = "Available")

    @Test fun reservesTheImageRectangleBeforeTheFileArrives() {
        assertEquals(photo.copy(text = "", viewType = "Image"), photo.showingPendingAttachment())
        val movie = photo.copy(text = "look [Video – 3 MiB]", duration = 5000, downloadState = "InProgress",
            quote = MessageQuote("JustText", "When?"))
        assertEquals(movie.copy(text = "look", viewType = "Video"), movie.showingPendingAttachment())
        assertFalse(movie.canDownload)
        assertTrue(movie.downloading)
    }

    @Test fun respectsStockLanguageWhenTheVideoHasNoDimensions() {
        val movie = photo.copy(text = "Avui [Vídeo – 3 MiB]", dimensionsWidth = 0, dimensionsHeight = 0)
        val labels = mapOf("10" to "Vídeo", "9" to "Imatge", "23" to "GIF")
        assertEquals(movie.copy(text = "Avui", viewType = "Video"), movie.showingPendingAttachment(labels))
        val named = movie.copy(fileName = "Vídeo")
        assertEquals(named.copy(text = "Avui", viewType = "File"), named.showingPendingAttachment(labels))
    }

    @Test fun fileCanRetryAndKeepsBracketsInTheCaptionAndFilename() {
        val file = photo.copy(fileName = "ruta [3] – tren.pdf", dimensionsWidth = 0, dimensionsHeight = 0,
            text = "[notes – itinerari]  [ruta [3] – tren.pdf – 2 MiB]", downloadState = "Failure")
        assertEquals(file.copy(text = "[notes – itinerari] ", viewType = "File"), file.showingPendingAttachment())
        assertTrue(file.canDownload)
        val plain = file.copy(text = "notes [one – two] received")
        assertEquals(plain.text, plain.showingPendingAttachment().text)
    }

    @Test fun noTransferForFinishedUndecipherableOrUnknownAndNoInventedSize() {
        for (state in listOf("Done", "Undecipherable", "Unknown", null)) {
            val ordinary = photo.copy(downloadState = state)
            assertFalse(ordinary.canDownload)
            assertFalse(ordinary.transferable)
            assertSame(ordinary, ordinary.showingPendingAttachment())
        }
        val empty = photo.copy(fileBytes = 0)
        assertSame(empty, empty.showingPendingAttachment())
    }

    @Test fun albumAndUnreadBoundariesAreStableDuringTheDownload() {
        val next = photo.copy(id = 43, text = "Girona [Image – 2 MiB]")
        val before = timeline(listOf(photo, next).map { it.showingPendingAttachment() }, null)
        val after = timeline(before.single().messages.map { it.copy(downloadState = "Done", file = "photo") }, null)
        assertEquals(listOf(42L, 43L), before.single().messages.map { it.id })
        assertEquals("Girona", after.single().last.text)
        assertEquals(before.single().first.id, after.single().first.id)
        assertTrue(timeline(before.single().messages, 43).first().unread)
    }
}
