package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.Manifest
import android.graphics.Bitmap
import androidx.core.view.allViews
import androidx.test.core.app.ActivityScenario
import dev.ondori.digues.MainActivity
import dev.ondori.digues.core.ChatKey
import org.webrtc.EglRenderer
import org.webrtc.SurfaceViewRenderer
import android.hardware.camera2.CameraManager
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.calls.*
import dev.ondori.digues.domain.CallInfo
import dev.ondori.digues.core.rpc
import kotlinx.coroutines.flow.*

internal class CallUiTest : DualProfileFlow() {
    private fun awaitState(predicate: () -> Boolean) = runBlocking {
        withTimeout(100_000) { snapshotFlow { predicate() || store.error != null }.first { it } }
        assertNull(store.error)
    }

    @Test fun answerAndWaitForHangup() = launch("diguesIncoming", listOf(Manifest.permission.RECORD_AUDIO, Manifest.permission.CAMERA)) {
        val chat = enterTestChat()
        awaitState { store.calls.current?.waiting == true }
        val call = requireNotNull(store.calls.current)
        assertEquals(chat, call.key)
        val message = requireNotNull(call.signals.messageId)
        try {
            click(icon(R.string.d_answer))
            awaitState { call.phase == CallPhase.Active }
            assertTrue(call.connectedAt > 0)
            click(icon(R.string.d_mute))
            assertTrue(call.muted)
            click(icon(R.string.d_unmute))
            assertFalse(call.muted)
            click(icon(R.string.d_video))
            awaitState { call.camera }
            val cameras = requireNotNull(app.getSystemService(CameraManager::class.java))
            if (cameras.cameraIdList.size < 2) {
                assertFalse(call.canFlip)
                ui.onNode(icon(R.string.d_flip)).assertDoesNotExist()
            }
            click(icon(R.string.d_video))
            awaitState { !call.camera }
            click(icon(R.string.d_minimize))
            val bar = icon(R.string.d_audio_call) and hasText("Test Peer")
            val bottom = visible(bar).getUnclippedBoundsInRoot().bottom
            val top = visible(icon(R.string.d_search_in_chat)).getUnclippedBoundsInRoot().top
            assertTrue("The call banner covers the chat header", bottom <= top)
            click(bar)
            visible(icon(R.string.d_end))
            awaitState { store.calls.current == null && !store.inCall }
            assertNull(store.error)
            val summary = runBlocking { store.client.rpc<CallInfo>("call_info", chat.accountId, message) }
            assertTrue(summary.terminal && (summary.state.duration ?: 0L) > 0L)
            visible(icon(R.string.d_attach))
        } finally {
            ui.runOnUiThread { if (store.calls.current === call) store.calls.end(call) }
        }
    }

    @Test fun incomingVideo() = videoCall(incoming = true)

    @Test fun outgoingVideo() = videoCall(incoming = false)

    private fun videoCall(incoming: Boolean) = launch(
        if (incoming) "diguesVideoIn" else "diguesVideoOut", listOf(Manifest.permission.RECORD_AUDIO, Manifest.permission.CAMERA)
    ) { scenario ->
        val key = if (store.profiles.size == 1) paired() else {
            dual()
            check(store.profile?.name == first)
            val account = active(first)
            val peer = requireNotNull(store.dialogs).all.single { it.isEncrypted && it.name == "Test Peer" }
            ChatKey(account, peer.id)
        }
        click(hasText("Test Peer") and hasClickAction())
        visible(icon(R.string.d_attach))
        if (incoming) {
            awaitState { store.calls.current?.waiting == true }
        } else {
            click(hasText("Test Peer") and hasClickAction())
            click(text(R.string.d_video_0cab1c96))
        }
        val call = requireNotNull(store.calls.current)
        try {
            assertEquals(key, call.key)
            assertTrue(call.hasVideo)
            if (incoming) {
                visible(text(R.string.d_incoming_video_call_eda8b675))
                click(icon(R.string.d_answer))
            }
            awaitState { call.phase == CallPhase.Active && call.camera && call.remote.videoEnabled }
            val message = requireNotNull(call.signals.messageId)
            assertTrue(call.speaker)
            scenario.remoteFrame()
            click(icon(R.string.android_swap_videos))
            scenario.remoteFrame(small = true)
            click(icon(R.string.android_swap_videos))
            scenario.remoteFrame()
            val hide = icon(R.string.android_hide_call_controls)
            val show = icon(R.string.android_show_call_controls)
            click(hide)
            visible(show)
            ui.onNode(icon(R.string.d_end)).assertIsNotDisplayed()
            click(show)
            visible(icon(R.string.d_end))
            click(icon(R.string.d_mute))
            awaitState { call.muted && !call.remote.audioEnabled && !call.remote.videoEnabled }
            visible(icon(R.string.d_muted))
            scenario.checkRenderers(1)
            click(icon(R.string.d_unmute))
            awaitState { !call.muted && call.remote.audioEnabled && call.remote.videoEnabled }
            scenario.remoteFrame()
            click(icon(R.string.d_minimize))
            val bar = icon(R.string.d_video_call) and hasText("Test Peer")
            visible(bar)
            scenario.checkRenderers(0)
            click(bar)
            scenario.remoteFrame()
            click(icon(R.string.d_end))
            awaitState { store.calls.current == null && !store.inCall }
            scenario.checkRenderers(0)
            val info = runBlocking { store.client.rpc<CallInfo>("call_info", key.accountId, message) }
            assertTrue(info.hasVideo && info.terminal)
        } finally {
            ui.runOnUiThread { if (store.calls.current === call) store.calls.end(call) }
        }
    }

    private fun ActivityScenario<MainActivity>.checkRenderers(count: Int): List<SurfaceViewRenderer> {
        ui.waitForIdle()
        var surfaces = emptyList<SurfaceViewRenderer>()
        onActivity { activity ->
            surfaces = activity.window.decorView.allViews.filterIsInstance<SurfaceViewRenderer>().filter { it.isShown }.toList()
        }
        assertEquals(count, surfaces.size)
        return surfaces
    }

    private fun ActivityScenario<MainActivity>.remoteFrame(small: Boolean = false) {
        val surfaces = checkRenderers(2)
        val surface = if (small) surfaces.minBy { it.width } else surfaces.maxBy { it.width }
        val samples = List(5) {
            val result = CompletableDeferred<Bitmap>()
            val listener = EglRenderer.FrameListener { pixels -> result.complete(pixels) }
            onActivity { surface.addFrameListener(listener, .25f) }
            val bitmap = try {
                runBlocking { withTimeout(12_000) { result.await() } }
            } finally {
                onActivity { surface.removeFrameListener(listener) }
            }
            try {
                val colors = mutableSetOf<Int>()
                var signature = 0
                for (x in 0 until bitmap.width step 2) for (y in 0 until bitmap.height step 2) {
                    val pixel = bitmap.getPixel(x, y)
                    signature = signature * 31 + pixel
                    colors.add(pixel and 0x00e0e0e0)
                }
                Sample(bitmap.width, bitmap.height, colors.size, signature)
            } finally {
                bitmap.recycle()
            }
        }
        val moving = samples.filter { kotlin.math.abs(16f / 9f - it.width.toFloat() / it.height) < .05f && it.colors > 12 }
        assertTrue("Expected moving color bars on the remote surface (small=$small) $samples",
            moving.distinctBy { it.signature }.size >= 3)
    }

    private data class Sample(val width: Int, val height: Int, val colors: Int, val signature: Int)
}
