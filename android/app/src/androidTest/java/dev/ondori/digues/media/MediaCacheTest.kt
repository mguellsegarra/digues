package dev.ondori.digues.media

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.graphics.Bitmap
import android.graphics.Color
import java.io.File
import java.nio.file.Files

internal class MediaCacheTest {
    private fun imageTest(body: suspend (File) -> Unit) = runBlocking {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val directory = Files.createTempDirectory(app.cacheDir.toPath(), "media-").toFile()
        try {
            val file = File(directory, "photo.png")
            file.paint(Color.BLUE)
            body(file)
        } finally {
            directory.deleteRecursively()
        }
        Unit
    }

    private fun File.paint(color: Int) {
        val bitmap = Bitmap.createBitmap(96, 48, Bitmap.Config.ARGB_8888)
        bitmap.eraseColor(color)
        outputStream().use { assertTrue(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        bitmap.recycle()
    }

    @Test fun queuedThumbnailNeverReadsANewerFileAsTheOldMessage() = imageTest { path ->
        val old = requireNotNull(MediaCache.describe(802, path.path, "Image"))
        val previous = requireNotNull(MediaCache.thumbnail(old, 64))
        assertEquals(64, previous.width)
        assertEquals(32, previous.height)
        assertEquals(Color.BLUE, previous.getPixel(0, 0))

        path.paint(Color.GREEN)
        assertTrue(path.setLastModified(old.modified + 4_000))
        val current = requireNotNull(MediaCache.describe(802, path.path, "Image"))
        assertNotEquals(current.modified, old.modified)
        assertNull(MediaCache.thumbnail(old, 120))
        assertNull(MediaCache.warm(old, 120))
        assertSame(previous, MediaCache.warm(old, 64))
        val replacement = requireNotNull(MediaCache.thumbnail(current, 120))
        assertEquals(Color.GREEN, replacement.getPixel(0, 0))
        assertSame(replacement, MediaCache.warm(current, 120))
    }

    @Test fun retiringOneProfileInvalidatesBothMetadataAndQueuedDecodes() = imageTest { path ->
        val removed = requireNotNull(MediaCache.describe(803, path.path, "Image"))
        val other = requireNotNull(MediaCache.describe(804, path.path, "Image"))
        assertNotNull(MediaCache.thumbnail(removed, 64))
        assertNull(MediaCache.warm(other, 64))
        val keep = requireNotNull(MediaCache.thumbnail(other, 64))
        MediaCache.forget(803)
        assertNull(MediaCache.warm(removed, 64))
        assertNull(MediaCache.thumbnail(removed, 96))
        assertNull(MediaCache.describe(803, path.path, "Image"))
        assertSame(keep, MediaCache.warm(other, 64))
        assertEquals(other, MediaCache.describe(804, path.path, "Image"))
    }

    @Test fun vcardAvatarCacheSeparatesEntriesFilesMessagesAndAccounts() = imageTest { path ->
        val uri = requireNotNull(MediaCache.describe(893, path.path, "Vcard"))
        val encoded = android.util.Base64.encodeToString(path.readBytes(), android.util.Base64.NO_WRAP)
        val decoded = requireNotNull(MediaCache.cardImage(uri, 57, 0, encoded))
        assertEquals(96, decoded.width)
        assertEquals(Color.BLUE, decoded.getPixel(30, 20))
        assertSame(decoded, MediaCache.cardImage(uri, 57, 0))
        assertNull(MediaCache.cardImage(uri, 57, 1))
        assertNull(MediaCache.cardImage(uri, 58, 0))
        assertNull(MediaCache.cardImage(uri.copy(account = 894), 57, 0))
        assertNull(MediaCache.cardImage(uri.copy(modified = uri.modified + 10), 57, 0))
        assertNull(MediaCache.cardImage(uri, 57, 1, "invalid image"))
        assertNull(MediaCache.cardImage(uri, 57, 1, "a".repeat(4_000_001)))
        MediaCache.forget(893)
        assertNull(MediaCache.cardImage(uri, 57, 0))
        assertNull(MediaCache.cardImage(uri, 57, 0, encoded))
    }

    @Test fun onlyAnimatedWebpUsesTheFrameDecoderRegardlessOfExtension() = imageTest { path ->
        val assets = InstrumentationRegistry.getInstrumentation().context.assets
        val file = File(path.parentFile, "static.webp")
        fun write(name: String, target: File) {
            assets.open(name).use { input -> target.outputStream().use { input.copyTo(it) } }
        }
        write("static.webp", file)
        val frame = requireNotNull(MediaCache.describe(891, file.path, "Sticker"))
        assertFalse(frame.animated)
        val first = requireNotNull(MediaCache.thumbnail(frame, 64))
        assertEquals(4, first.width)
        assertSame(first, MediaCache.preview(frame, 64))

        write("animated.webp", file)
        assertTrue(file.setLastModified(frame.modified + 4_000))
        val animated = requireNotNull(MediaCache.describe(891, file.path, "Sticker"))
        assertTrue(animated.animated)
        assertNull(MediaCache.preview(animated, 64))
        assertNotNull(MediaCache.thumbnail(animated, 64))

        val unnamed = File(path.parentFile, "blob")
        write("animated.webp", unnamed)
        assertTrue(requireNotNull(MediaCache.describe(891, unnamed.path, "Sticker")).animated)
        assertFalse(requireNotNull(MediaCache.describe(891, path.path, "Image")).animated)
    }
}
