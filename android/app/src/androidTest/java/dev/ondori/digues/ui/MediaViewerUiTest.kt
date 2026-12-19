package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import dev.ondori.digues.media.*
import kotlin.math.*
import android.content.Intent
import android.media.MediaExtractor
import android.media.MediaCodec
import android.media.MediaMuxer
import java.io.File
import java.nio.ByteBuffer
import androidx.compose.ui.semantics.SemanticsActions

@OptIn(ExperimentalTestApi::class)
internal class MediaViewerUiTest : DualProfileFlow() {
    private val caption = "Dues fotos de la passejada"

    private fun openAlbum(): Pair<Int, Int> {
        val account = requireNotNull(store.accountId)
        check(store.profiles.single { it.id == account }.name == "Ada Digues")
        val chat = requireNotNull(store.dialogs).all.single { it.name == "Test Peer" && it.isEncrypted }
        val messages = runBlocking { history(ChatKey(account, chat.id)) }.sortedBy { it.sortTimestamp }
        val pages = timeline(messages, null).asReversed().flatMap { it.messages }.filter {
            it.visual && !it.needsDownload && it.file != null
        }
        val index = pages.indexOfFirst { it.text == caption }
        check(index > 0 && pages[index - 1].viewType == "Image")
        click(hasText(chat.name) and hasClickAction())
        visible(icon(R.string.d_attach))
        val tile = hasContentDescription(caption)
        ui.onNode(hasScrollToIndexAction()).performScrollToNode(tile)
        visible(tile).performTouchInput { click() }
        visible(hasText("${index + 1} / ${pages.size}"))
        return (index + 1) to pages.size
    }

    private fun page(): SemanticsNodeInteraction {
        val match = icon(R.string.d_zoom)
        ui.waitUntilAtLeastOneExists(match, 10_000)
        ui.waitForIdle()
        val nodes = ui.onAllNodes(match)
        return nodes[nodes.fetchSemanticsNodes().indices.maxBy { nodes[it].fetchSemanticsNode().boundsInRoot.width }]
            .assertIsDisplayed()
    }

    private fun zoom() = page().fetchSemanticsNode().config[SemanticsProperties.ProgressBarRangeInfo].current

    @Test fun edgesPinchResetCancellationAndVerticalDismissal() = launch("diguesViewerGestures") {
        check(store.options.tapEdges)
        val (last, count) = openAlbum()
        visible(icon(R.string.d_save))
        visible(icon(R.string.d_share))
        page().performTouchInput { click(Offset(width * .09f, centerY)) }
        visible(hasText("${last - 1} / $count"))
        page().performTouchInput { click(Offset(width * .92f, centerY)) }
        visible(hasText("$last / $count"))
        page().performTouchInput {
            val x = width * .65f
            down(0, Offset(x - 80f, centerY))
            down(1, Offset(x + 80f, centerY))
            for (i in 1..8) {
                val d = 80f + 10f * i
                updatePointerTo(0, Offset(x - d, centerY))
                updatePointerTo(1, Offset(x + d, centerY))
                move()
            }
            up(1)
            up(0)
        }
        assertEquals(2f, zoom(), .001f)
        page().performTouchInput { swipeLeft() }
        visible(hasText("$last / $count"))
        assertEquals(2f, zoom(), .001f)
        page().performTouchInput { doubleClick() }
        assertEquals(1f, zoom(), .001f)
        page().performTouchInput { doubleClick(Offset(width * .64f, centerY)) }
        assertTrue(zoom() >= 3f)
        page().performTouchInput { doubleClick() }
        assertEquals(1f, zoom(), .001f)
        page().performTouchInput {
            down(center)
            moveBy(Offset(0f, height * .08f))
            moveBy(Offset(0f, height * .35f))
            cancel()
        }
        visible(hasText("$last / $count"))
        page().performTouchInput { swipe(center, center + Offset(0f, height * .12f), 210) }
        visible(hasText("$last / $count"))
        page().performTouchInput { swipe(center, center + Offset(0f, height * .4f), 360) }
        ui.waitUntilDoesNotExist(icon(R.string.d_zoom), 6_000)
        visible(hasContentDescription(caption))
        assertNull(store.error)
    }

    @Test fun fifthsDoNotStealCentralTapsAndPinchAlwaysKeepsTheSelectedPixel() {
        for ((x, expected) in listOf(199f to -1, 200f to 0, 265f to 0, 800f to 0, 801f to 1))
            assertEquals(expected, mediaEdge(x, 1000f))
        val viewport = Size(1080f, 2424f)
        val state = ViewerZoom(4f / 3)
        state.resize(viewport)
        assertEquals(3f, state.maximum, .01f)
        assertEquals(6.733333f, fillZoom(viewport, 3f), .001f)
        val touch = Offset(732f, 1180f)
        val at = touch - Offset(540f, 1212f)
        for (i in 1..24) {
            val factor = 1f + i / 12f
            state.pinch(1f, Offset.Zero, touch, factor)
            val shown = at * state.scale + state.translation
            assertEquals(at.x, shown.x, .001f)
            assertEquals(at.y, shown.y, .001f)
        }
    }

    private fun longerVideo(source: File, output: File) {
        val muxer = MediaMuxer(output.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        val buffer = ByteBuffer.allocateDirect(1024 * 1024)
        val info = MediaCodec.BufferInfo()
        try {
            repeat(5) { segment ->
                val input = MediaExtractor()
                try {
                    input.setDataSource(source.path)
                    repeat(input.trackCount) { track ->
                        input.selectTrack(track)
                        if (segment == 0) check(track == muxer.addTrack(input.getTrackFormat(track)))
                    }
                    if (segment == 0) muxer.start()
                    while (input.sampleTrackIndex >= 0) {
                        buffer.clear()
                        val size = input.readSampleData(buffer, 0)
                        if (size < 0) break
                        val flags = if (input.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0)
                            MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
                        info.set(0, size, segment * 5_000_000L + input.sampleTime, flags)
                        if (input.sampleTime in 0 until 5_000_000L) muxer.writeSampleData(input.sampleTrackIndex, buffer, info)
                        if (!input.advance()) break
                    }
                } finally { input.release() }
            }
            muxer.stop()
        } finally { muxer.release() }
    }

    private fun postVideo(title: String): File {
        dual()
        val primary = active(first)
        val here = testGroup(primary)
        val there = testGroup(store.profiles.single { it.name == second }.id)
        runBlocking(Dispatchers.IO) {
            if (history(here).none { it.text == title }) {
                val peer = store.client.loadDialogs(primary).all.single { it.isEncrypted && it.name == "Test Peer" }
                val video = history(ChatKey(primary, peer.id)).first { it.viewType == "Video" && it.fileBytes > 163_840 }
                val source = File(requireNotNull(video.file))
                check(source.isFile && source.length() < 1_000_000)
                val output = app.outgoing(primary, "mp4")
                try {
                    longerVideo(source, output)
                    store.client.sendMsg(here, MessageData(title, "Video", output.path, "Tren.mp4"))
                } finally { app.discardAttachment(primary, output.path) }
            }
        }
        val received = awaitHistory(there) { messages -> messages.any { it.text == title && it.file != null } }
        val other = File(requireNotNull(received.single { it.text == title }.file))
        val mine = runBlocking { history(here) }.single { it.text == title }
        val file = File(requireNotNull(mine.file))
        assertArrayEquals(file.readBytes(), other.readBytes())
        return file
    }

    @Test fun videoDoubleTapScrubbingPauseResumeAndSave() = launch("diguesVideoViewer") {
        val title = "Camí de Girona des de la finestra"
        val file = postVideo(title)
        openGroup()
        val tile = hasContentDescription(title)
        ui.onNode(hasScrollToIndexAction()).performScrollToNode(tile)
        visible(tile).performTouchInput { click(Offset(width * .2f, centerY)) }
        val seek = icon(R.string.d_playback_position)
        fun track() = visible(seek)
        fun current() = track().fetchSemanticsNode().config[SemanticsProperties.ProgressBarRangeInfo].current
        fun move(to: Float) = track().performSemanticsAction(SemanticsActions.SetProgress) { assertTrue(it(to)) }
        fun control(id: Int) = icon(id) and hasClickAction()
        track()
        if (store.power.videos) click(control(R.string.d_pause))
        visible(control(R.string.d_play))
        val bounds = track().fetchSemanticsNode().boundsInRoot
        assertTrue(bounds.width >= 100f * app.resources.displayMetrics.density)
        move(.2f)
        visible(hasText("00:05 / 00:25"))
        assertEquals(bounds, track().fetchSemanticsNode().boundsInRoot)
        assertEquals(.2f, current(), .001f)
        page().performTouchInput { doubleClick(Offset(width * .9f, centerY)) }
        assertEquals(.6f, current(), .01f)
        page().performTouchInput { doubleClick(Offset(width * .1f, centerY)) }
        assertEquals(.2f, current(), .01f)
        track().performTouchInput {
            down(center)
            moveTo(Offset(width * .8f, centerY))
            cancel()
        }
        assertEquals(.2f, current(), .01f)
        track().performTouchInput { swipeLeft() }
        assertTrue(current() < .08f)
        visible(control(R.string.d_play))
        click(control(R.string.d_play))
        visible(control(R.string.d_pause))
        track().performTouchInput { down(center) }
        visible(control(R.string.d_play))
        track().performTouchInput {
            moveTo(Offset(width * .68f, centerY))
            up()
        }
        visible(control(R.string.d_pause))
        click(control(R.string.d_pause))
        assertTrue(current() in .64f..0.82f)
        for (next in listOf("1.5×", "2×", "1×")) {
            click(icon(R.string.d_playback_speed))
            visible(hasText(next))
            assertEquals(bounds, track().fetchSemanticsNode().boundsInRoot)
        }
        val folder = File(app.cacheDir, "shared").also { it.mkdirs() }
        val target = File.createTempFile("video-", ".mp4", folder)
        try {
            choose(Intent.ACTION_CREATE_DOCUMENT, target) { click(icon(R.string.d_save)) }
            ui.waitUntil(7_000) { target.length() == file.length() }
            assertArrayEquals(file.readBytes(), target.readBytes())
        } finally { target.delete() }
        visible(icon(R.string.d_share))
        click(icon(R.string.d_close))
        ui.waitUntilDoesNotExist(seek, 7000)
    }
}
