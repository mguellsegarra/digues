package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.Manifest
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.media.*
import dev.ondori.digues.domain.*

@OptIn(ExperimentalTestApi::class)
internal class SpeechUiTest : DualProfileFlow() {
    private fun primary(): Long {
        val owner = store.profiles.single { it.name == first && it.address.endsWith("@nine.testrun.org") }
        if (owner.id != store.accountId) switch(first)
        check(store.options.transcription == "device" && !store.options.offline)
        return owner.id
    }

    @Test fun readAloudPauseResumeChangeSpeedAndRecord() =
        launch("diguesReader", listOf(Manifest.permission.RECORD_AUDIO)) {
            primary()
            val chat = requireNotNull(store.dialogs).all.single { it.isSelfTalk }
            click(hasText(chat.name) and hasClickAction())
            visible(icon(R.string.d_attach))
            val trip = hasText("Prova de Digues · Passeig", substring = true)
            latest(trip).performTouchInput { longClick() }
            ui.onNode(text(R.string.d_read_aloud) and hasClickAction()).performScrollTo().performClick()
            val active = SemanticsMatcher("on-device reader advanced to its next word") {
                val v = it.config.getOrNull(SemanticsProperties.ProgressBarRangeInfo)
                v != null && v.current > 0f && v.current < 1f
            }
            visible(icon(R.string.d_stop))
            ui.waitUntil(20_000) {
                store.error != null || ui.onAllNodes(active).fetchSemanticsNodes().isNotEmpty()
            }
            assertNull(store.error)
            click(icon(R.string.d_pause))
            click(hasText("1×"))
            click(hasText("1.5×"))
            visible(hasText("2×"))
            click(icon(R.string.d_play))
            visible(icon(R.string.d_pause))
            val mic = icon(R.string.d_record_voice_message)
            visible(mic).performTouchInput { swipe(center, center - Offset(0f, height * 3.5f), 540) }
            visible(icon(R.string.d_discard_voice_message))
            ui.waitUntilDoesNotExist(icon(R.string.d_stop), 4_000)
            ui.waitUntilExactlyOneExists(icon(R.string.d_pause), 3_000)
            click(icon(R.string.d_discard_voice_message))
            visible(mic)
            assertNull(store.error)
        }

    @Test fun transcribeActualEncodedSpeechFromEncryptedTestPeer() =
        launch("diguesRecognizer", listOf(Manifest.permission.RECORD_AUDIO)) {
            val account = primary()
            val peer = requireNotNull(store.dialogs).all.single { it.name == "Test Peer" && it.isEncrypted }
            val key = ChatKey(account, peer.id)
            val voice = awaitHistory(key) { rows -> rows.maxByOrNull { it.id }?.viewType == "Voice" }
                .maxBy { it.id }
            check(!voice.isOutgoing)
            val file = runBlocking { requireNotNull(MediaCache.describe(account, voice)) }
            check(file.durationMs in 6000L..9000L)
            assertTrue(Transcription.deviceAvailable(store))
            click(hasText(peer.name) and hasClickAction())
            visible(icon(R.string.d_attach))
            val show = icon(R.string.d_transcribe_voice_message)
            val hide = icon(R.string.d_hide_transcription)
            latest(show).performClick()
            ui.waitUntil(130_000) {
                store.error != null || ui.onAllNodes(hide).fetchSemanticsNodes().isNotEmpty()
            }
            store.error?.let { fail(app.resources.getResourceEntryName(it)) }
            visible(hide)
            val words = hasText("test", substring = true, ignoreCase = true) and
                hasText("message", substring = true, ignoreCase = true)
            latest(words)
            click(hide)
            ui.onAllNodes(words).assertCountEquals(0)
            latest(show).performClick()
            visible(hide)
            latest(words)
            assertNull(store.error)
        }

    @Test fun verticalScrollAndCancelNeverStartPlaybackAndScrubbingDoes() = launch("diguesAudioSeek") {
        primary()
        val peer = requireNotNull(store.dialogs).all.single { it.name == "Test Peer" && it.isEncrypted }
        click(hasText(peer.name) and hasClickAction())
        visible(icon(R.string.d_attach))
        val wave = icon(R.string.d_voice_message_position)
        val saved = VoicePlaybackRate.valid(store.options.voicePlaybackSpeed)
        val speed = icon(R.string.d_playback_speed)
        val stop = icon(R.string.d_stop)
        val pause = icon(R.string.d_pause)
        fun bottomWave(): SemanticsNodeInteraction {
            ui.waitUntil(7_000) { ui.onAllNodes(wave, useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
            val nodes = ui.onAllNodes(wave, useUnmergedTree = true)
            val index = nodes.fetchSemanticsNodes().withIndex().maxBy { it.value.boundsInRoot.top }.index
            return nodes[index].assertIsDisplayed()
        }
        fun noPlayback() {
            ui.waitForIdle()
            ui.onAllNodes(stop).assertCountEquals(0)
            ui.onAllNodes(speed).assertCountEquals(0)
        }
        val start = bottomWave().fetchSemanticsNode().config
        assertEquals("0:00", start[SemanticsProperties.StateDescription])
        assertTrue(start[SemanticsProperties.ProgressBarRangeInfo].steps > 0)
        latest(icon(R.string.d_play_voice_message) and hasClickAction())
        bottomWave().performTouchInput { down(center); moveBy(Offset(0f, 5f)); cancel() }
        noPlayback()
        bottomWave().performTouchInput { down(center); moveBy(Offset(-width * .3f, 0f)); cancel() }
        noPlayback()
        bottomWave().performTouchInput { longClick() }
        visible(text(R.string.d_reply))
        noPlayback()
        androidx.test.espresso.Espresso.pressBack()
        ui.waitUntilDoesNotExist(text(R.string.d_reply), 4_000)
        bottomWave().performTouchInput { swipe(Offset(width * .86f, centerY), Offset(width * .21f, centerY), 340) }
        visible(stop)
        ui.onAllNodes(icon(R.string.d_cancel_reply)).assertCountEquals(0)
        val bar = hasAnySibling(speed)
        visible(speed and hasText(speedLabel(saved)))
        latest(icon(R.string.d_pause_voice_message) and hasClickAction())
        click(pause and bar)
        visible(icon(R.string.d_play) and bar)
        ui.onAllNodes(pause).assertCountEquals(0)
        fun position() = bottomWave().fetchSemanticsNode().config[SemanticsProperties.ProgressBarRangeInfo].current
        assertTrue("Scrub did not seek the voice note", position() in .17f.. .56f)
        bottomWave().performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.SetProgress) { assertTrue(it(.51f)) }
        ui.waitUntil(4_000) { position() in .50f.. .52f }
        bottomWave().performTouchInput { click(Offset(width * .72f, centerY)) }
        ui.waitUntil(4_000) { position() in .67f.. .77f }
        ui.onAllNodes(pause).assertCountEquals(0)
        var rate = saved
        repeat(3) {
            click(speed and hasText(speedLabel(rate)))
            rate = VoicePlaybackRate.next(rate)
            visible(speed and hasText(speedLabel(rate)))
            assertEquals(rate, store.options.voicePlaybackSpeed)
        }
        assertEquals(saved, rate)
        click(stop)
        noPlayback()
        val top = bottomWave().fetchSemanticsNode().boundsInRoot.top
        bottomWave().performTouchInput { swipe(center, center + Offset(0f, 175f), 500) }
        ui.waitForIdle()
        assertTrue("Vertical drag must reach the history", bottomWave().fetchSemanticsNode().boundsInRoot.top > top + 50f)
        noPlayback()
        assertNull(store.error)
    }

    @Test fun musicUsesItsTagsAndSwitchesToAnInteractiveTrackWithoutMovingRows() = launch("diguesMusic") {
        primary()
        val peer = requireNotNull(store.dialogs).all.single { it.name == "Test Peer" && it.isEncrypted }
        click(hasText(peer.name) and hasClickAction())
        visible(icon(R.string.d_attach))
        val song = hasText("Test Tune") and hasClickAction()
        val track = icon(R.string.d_playback_position) and
            hasAnyAncestor(hasClickAction() and hasAnyDescendant(hasText("Test Tune")))
        fun bounds() = latest(song).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val initial = bounds()
        latest(song).assert(hasText("Test Peer")).assert(hasText("0:00 / 0:08"))
        ui.onAllNodes(track, useUnmergedTree = true).assertCountEquals(0)
        latest(song).performClick()
        val speed = icon(R.string.d_playback_speed)
        visible(speed)
        click(icon(R.string.d_pause) and hasAnySibling(speed))
        visible(icon(R.string.d_play) and hasAnySibling(speed))
        fun seek() = ui.onAllNodes(track, useUnmergedTree = true).onFirst().assertIsDisplayed()
        fun progress() = seek().fetchSemanticsNode().config[SemanticsProperties.ProgressBarRangeInfo].current
        val paused = progress()
        seek().performTouchInput { down(center); moveBy(Offset(width * .32f, 0f)); cancel() }
        ui.waitForIdle()
        assertEquals(paused, progress(), .03f)
        seek().performTouchInput { swipe(Offset(width * .12f, centerY), Offset(width * .71f, centerY), 300) }
        ui.waitUntil(5_000) { progress() in .68f.. .79f }
        assertEquals(initial.height, bounds().height, 1f)
        ui.onAllNodes(icon(R.string.d_pause)).assertCountEquals(0)
        click(icon(R.string.d_stop))
        ui.waitForIdle()
        latest(song).assert(hasText("Test Peer"))
        assertEquals(initial.height, bounds().height, 1f)
        ui.onAllNodes(track, useUnmergedTree = true).assertCountEquals(0)
        assertNull(store.error)
    }

    @Test fun attachmentOverflowExportsTheChosenDocumentAfterTheMenuCloses() = launch("diguesExportDocument") {
        val account = primary()
        val peer = requireNotNull(store.dialogs).all.single { it.name == "Test Peer" && it.isEncrypted }
        val newest = runBlocking {
            history(ChatKey(account, peer.id)).last { it.fileName == "document.pdf" && it.file != null }
        }
        val source = java.io.File(requireNotNull(newest.file))
        assertEquals(641L, source.length())
        click(hasText(peer.name) and hasClickAction())
        visible(icon(R.string.d_attach))
        val document = latest(hasText("document.pdf") and hasClickAction())
        document.assert(hasText("641 B PDF"))
        val row = document.fetchSemanticsNode().boundsInRoot
        val stamp = hasText(DisplayTime.time(newest.timestamp, app.resources.configuration.locales[0])) and
            hasAnyAncestor(hasClickAction() and hasAnyDescendant(hasText("document.pdf")))
        val time = ui.onAllNodes(stamp, useUnmergedTree = true).fetchSemanticsNodes().maxBy { it.boundsInRoot.top }
        assertEquals("file time clipped", time.size.height.toFloat(), time.boundsInRoot.height, 1f)
        assertTrue("file time outside the row", time.boundsInRoot.bottom <= row.bottom + 1f)
        val more = icon(R.string.d_more) and SemanticsMatcher("same row") {
            it.boundsInRoot.center.y in row.top..row.bottom
        }
        visible(more).performTouchInput { click() }
        visible(text(R.string.d_share))
        val folder = java.io.File(app.cacheDir, "shared").also { it.mkdirs() }
        val target = java.io.File.createTempFile("attachment-", ".pdf", folder)
        try {
            choose(android.content.Intent.ACTION_CREATE_DOCUMENT, target) { click(text(R.string.d_save_as)) }
            ui.waitUntil(7_000) { target.length() == source.length() }
            assertArrayEquals(source.readBytes(), target.readBytes())
            ui.waitUntilDoesNotExist(text(R.string.d_save_as), 5_000)
            assertNull(store.error)
            assertEquals(account, store.accountId)
        } finally { target.delete() }
    }
}
