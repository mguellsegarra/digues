package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.graphics.Bitmap
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import dev.ondori.digues.DiguesApplication
import dev.ondori.digues.R
import dev.ondori.digues.domain.MediaSize
import dev.ondori.digues.media.*
import java.io.ByteArrayOutputStream
import java.io.File
import org.junit.Rule

@OptIn(ExperimentalTestApi::class)
internal class MediaFailureTest {
    @get:Rule val ui = createComposeRule()
    private val app get() = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as DiguesApplication
    private fun text(id: Int) = hasText(app.getString(id))

    @Test fun failedPhotoCanBeReopenedOrRetriedWithoutLosingItsPage() {
        val bitmap = Bitmap.createBitmap(10, 10, Bitmap.Config.ARGB_8888)
        bitmap.eraseColor(android.graphics.Color.YELLOW)
        val data = ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
        val source = File.createTempFile("photo", ".png", app.cacheDir)
        try {
            source.writeBytes(ByteArray(data.size))
            val image = MediaFile(5000L, source.path, source.lastModified(), "Image", MediaSize(10, 10), 0L, source.length())
            var opened = 0
            var moved = false
            ui.setContent {
                CompositionLocalProvider(LocalStore provides app.store) {
                    ZoomPage(image, null, {}, open = { opened++ }) { moved = true }
                }
            }
            ui.waitUntilExactlyOneExists(text(R.string.d_photo_unavailable), 5_000)
            ui.onNode(text(R.string.d_open)).assertIsDisplayed().performClick()
            ui.runOnIdle { assertEquals(1, opened) }
            source.writeBytes(data)
            assertTrue(source.setLastModified(image.modified))
            ui.onNode(text(R.string.d_retry)).performClick()
            ui.waitUntil(5_000) { MediaCache.warm(image, 2048) != null }
            ui.onNode(text(R.string.d_photo_unavailable)).assertDoesNotExist()
            ui.onNode(text(R.string.d_retry)).assertDoesNotExist()
            ui.runOnIdle { assertFalse(moved) }
        } finally { source.delete() }
    }

    @Test fun playbackFailureBelongsToOneVideoAndDoesNotPersistWhenChangingPages() {
        org.junit.Assume.assumeTrue(InstrumentationRegistry.getArguments().getString("diguesBadVideo") == "true")
        runBlocking { withTimeout(12_000) { app.store.awaitStarted() } }
        check(app.store.profile?.name == "Ada Digues")
        val source = File.createTempFile("broken", ".mp4", app.cacheDir)
        try {
            source.writeText("undecodable")
            val file = MediaFile(requireNotNull(app.store.accountId), source.path, source.lastModified(), "Video",
                MediaSize(200, 150), 5000L, source.length())
            val next = mutableStateOf(false)
            lateinit var player: Playback
            ui.setContent {
                CompositionLocalProvider(LocalStore provides app.store) {
                    player = rememberPlayback()
                    val data = if (!next.value) file else file.copy(type = "Image")
                    LaunchedEffect(data) { if (data.video) player.open(data) else player.stop() }
                    ZoomPage(data, if (data.video) player else null, {}) {}
                }
            }
            ui.waitUntilExactlyOneExists(text(R.string.d_video_unavailable), 12_000)
            ui.runOnIdle {
                assertEquals(file, player.failed)
                assertFalse(player.playing)
                assertNull(player.file)
                assertNull(app.store.error)
                next.value = true
            }
            ui.waitUntilExactlyOneExists(text(R.string.d_photo_unavailable), 5_000)
            ui.onNode(text(R.string.d_video_unavailable)).assertDoesNotExist()
            ui.runOnIdle { assertNull(player.failed) }
        } finally { source.delete() }
    }
}
