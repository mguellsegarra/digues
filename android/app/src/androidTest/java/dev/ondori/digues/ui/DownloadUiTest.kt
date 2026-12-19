package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import java.util.zip.ZipInputStream
import kotlinx.coroutines.*
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import android.icu.text.MeasureFormat
import android.icu.util.Measure
import android.icu.util.MeasureUnit
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import dev.ondori.digues.media.*
import java.io.File
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

@OptIn(ExperimentalTestApi::class)
internal class DownloadUiTest : DualProfileFlow() {
    private val videoTitle = "La posta de sol des del tren"
    private val zipTitle = "Vídeo original dins del fitxer"
    private fun tab(id: Int) = text(id) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)
    private fun setup(): Pair<ChatKey, ChatKey> {
        dual()
        val primary = store.profiles.single { it.name == first }.id
        if (store.accountId != primary) switch(first)
        val chat = testGroup(active(first))
        return chat to testGroup(store.profiles.single { it.id != primary }.id)
    }

    private fun changeLimit() {
        click(tab(R.string.d_settings))
        ui.onNode(text(R.string.d_data_and_storage)).performScrollTo().performClick()
        click(text(R.string.d_auto_download) and hasClickAction())
        val fmt = MeasureFormat.getInstance(app.resources.configuration.locales[0], MeasureFormat.FormatWidth.SHORT)
        val choice = app.getString(R.string.d_up_to_arg, fmt.format(Measure(160.0, MeasureUnit.KILOBYTE)))
        click(hasText(choice) and hasClickAction() and hasAnyAncestor(isDialog()))
        click(icon(R.string.d_back))
        click(tab(R.string.d_chats))
        visible(icon(R.string.d_new_message))
    }

    private fun offline(enabled: Boolean) {
        check(store.options.offline != enabled)
        click(tab(R.string.d_settings))
        ui.onNode(text(R.string.d_language) and hasClickAction()).performScrollTo()
        click(text(R.string.d_offline_mode) and isToggleable())
        ui.waitForIdle()
        assertEquals(enabled, store.options.offline)
        click(tab(R.string.d_chats))
        visible(icon(R.string.d_new_message))
    }

    private suspend fun source(account: Long): File {
        val chat = store.client.loadDialogs(account).all.single { it.isEncrypted && it.name == "Test Peer" }
        val message = history(ChatKey(account, chat.id)).first { it.viewType == "Video" && it.fileBytes > 163_840 }
        return File(requireNotNull(message.file)).also { check(it.isFile && it.length() < 1_000_000) }
    }

    private fun stage(here: ChatKey, there: ChatKey): List<ChatMessage> {
        val old = runBlocking { store.client.getConfig(there.accountId, "download_limit") }
        val prior = runBlocking { history(there).map { it.id }.toSet() }
        switch(second)
        try {
            changeLimit()
            assertEquals("163840", runBlocking { store.client.getConfig(there.accountId, "download_limit") })
            runBlocking(Dispatchers.IO) {
                val clip = source(here.accountId)
                val zip = app.outgoing(here.accountId, "zip")
                try {
                    ZipOutputStream(zip.outputStream()).use { out ->
                        out.putNextEntry(ZipEntry("Girona.mp4"))
                        clip.inputStream().use { it.copyTo(out) }
                        out.closeEntry()
                    }
                    check(zip.length() > 163_840L)
                    store.client.sendMsg(here, MessageData(zipTitle, "File", zip.path, "Tren.zip"))
                    store.client.sendMsg(here, MessageData(videoTitle, "Video", clip.path, "Girona.mp4"))
                } finally { app.discardAttachment(here.accountId, zip.path) }
            }
            val two = awaitHistory(there) { messages ->
                messages.count { it.id !in prior && it.fileBytes > 0 } >= 2
            }.filter { it.id !in prior && it.fileBytes > 0 }
            assertEquals(2, two.size)
            for (row in two) {
                assertEquals("Available", row.downloadState)
                assertNull(row.file)
                assertTrue(row.fileBytes > 163_840)
                assertTrue(row.text.startsWith(videoTitle) || row.text.startsWith(zipTitle))
                val display = row.showingPendingAttachment(store.stockStrings)
                assertEquals(if (row.text.startsWith(videoTitle)) "Video" else "File", display.viewType)
                assertEquals(if (row.text.startsWith(videoTitle)) videoTitle else zipTitle, display.text)
            }
            offline(true)
            return two
        } finally {
            runBlocking { store.client.setConfig(there.accountId, "download_limit", old) }
        }
    }

    private fun groupAtBottom() {
        openGroup()
        ui.waitForIdle()
        if (ui.onAllNodes(icon(R.string.d_scroll_to_newest_message)).fetchSemanticsNodes().isNotEmpty()) {
            click(icon(R.string.d_scroll_to_newest_message))
        }
    }

    private fun originals(there: ChatKey) = runBlocking {
        history(there).filter { it.text.startsWith(videoTitle) || it.text.startsWith(zipTitle) }
            .sortedBy { it.id }.takeLast(2)
    }

    @Test fun downloadBothAttachmentsFromOfflineQueueAndPlayInline() = launch("diguesDownload") {
        val (here, there) = setup()
        try {
            check(!store.options.offline)
            val partial = stage(here, there)
            assertEquals(2, partial.size)
            val requested = partial.map { it.id }.toSet()
            assertTrue(partial.all { it.transferable && it.file == null })
            groupAtBottom()
            val clip = icon(R.string.d_download) and !hasText("Tren.zip") and hasClickAction()
            val zip = icon(R.string.d_download) and hasText("Tren.zip") and hasClickAction()
            val before = latest(hasText(videoTitle)).fetchSemanticsNode().boundsInRoot
            fun schedule(matcher: SemanticsMatcher) {
                val target = latest(matcher)
                val center = target.fetchSemanticsNode().boundsInRoot.center
                target.performTouchInput { click() }
                ui.waitUntil(10_000) {
                    store.error != null || ui.onAllNodes(icon(R.string.d_downloading)).fetchSemanticsNodes()
                        .any { kotlin.math.abs(it.boundsInRoot.center.y - center.y) < 3f }
                }
                check(store.error == null)
            }
            if (partial.single { it.text.startsWith(videoTitle) }.canDownload) schedule(clip)
            if (partial.single { it.text.startsWith(zipTitle) }.canDownload) schedule(zip)
            assertTrue(originals(there).all { it.id in requested && it.downloading })
            val pending = latest(hasText(videoTitle)).fetchSemanticsNode().boundsInRoot
            assertEquals(before, pending)
            assertNull(store.error)
            click(icon(R.string.d_back))
            offline(false)
            val received = awaitHistory(there) { rows ->
                rows.filter { it.downloadState == "Done" && it.file != null }.map { it.id }.containsAll(requested)
            }.filter { it.id in requested }
            assertEquals(2, received.size)
            val video = received.single { it.viewType == "Video" }
            val file = received.single { it.viewType == "File" }
            assertEquals(videoTitle, video.text)
            assertEquals(zipTitle, file.text)
            assertEquals("Tren.zip", file.fileName)
            runBlocking(Dispatchers.IO) {
                val expected = source(here.accountId).readBytes()
                assertArrayEquals(expected, File(requireNotNull(video.file)).readBytes())
                ZipInputStream(File(requireNotNull(file.file)).inputStream()).use { entries ->
                    assertEquals("Girona.mp4", entries.nextEntry.name)
                    assertArrayEquals(expected, entries.readBytes())
                    assertNull(entries.nextEntry)
                }
                val media = requireNotNull(MediaCache.describe(there.accountId, video))
                assertEquals(MediaSize(640, 360), media.size)
                assertEquals(5L, media.durationMs / 1000)
            }
            groupAtBottom()
            val after = latest(hasText(videoTitle)).fetchSemanticsNode().boundsInRoot
            assertEquals(before.top, after.top, 1f)
            assertEquals(before.bottom, after.bottom, 1f)
            latest(icon(R.string.d_play) and hasClickAction()).performClick()
            click(icon(R.string.d_pause) and hasClickAction())
            latest(icon(R.string.d_file) and hasText("Tren.zip") and hasClickAction()).performClick()
            visible(text(R.string.d_open))
            visible(text(R.string.d_save_as))
            visible(text(R.string.d_share))
            assertNull(store.error)
        } finally {
            if (store.options.offline) ui.runOnIdle { store.update { it.copy(offline = false) } }
        }
    }
}
