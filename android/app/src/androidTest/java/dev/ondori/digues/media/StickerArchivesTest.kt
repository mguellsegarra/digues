package dev.ondori.digues.media

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.graphics.Bitmap
import android.graphics.Color
import dev.ondori.digues.cacheEntries
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class StickerArchivesTest {
    private fun png(color: Int): ByteArray {
        val image = Bitmap.createBitmap(6, 9, Bitmap.Config.ARGB_8888)
        return try {
            image.eraseColor(color)
            ByteArrayOutputStream().also { check(image.compress(Bitmap.CompressFormat.PNG, 100, it)) }.toByteArray()
        } finally { image.recycle() }
    }

    private fun archive(file: File, data: ByteArray, name: String = "wave.png") {
        ZipOutputStream(file.outputStream()).use {
            it.putNextEntry(ZipEntry("stickers.json"))
            it.write("""{"v":1,"title":"Jazz","files":[{"n":"$name","f":"assets/opaque","e":"👋👋"}]}""".toByteArray())
            it.closeEntry()
            it.putNextEntry(ZipEntry("assets/opaque"))
            it.write(data)
            it.closeEntry()
        }
    }

    private fun isolated(body: suspend CoroutineScope.(File, StickerArchives) -> Unit) = runBlocking {
        val root = Files.createTempDirectory(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir.toPath(),
            "sticker-").toFile()
        try {
            val store = StickerArchives { root }
            withTimeout(12_000) { body(root, store) }
        } finally {
            root.deleteRecursively()
        }
        Unit
    }

    @Test fun formatsFollowTheManifestAndClearOnlyRemovesCachedMaterial() = isolated { root, store ->
        val file = root.resolve("opaque.xdc")
        val data = png(Color.MAGENTA)
        archive(file, data)
        val source = StickerSource(9201, 13, file.path, file.length())
        val key = StickerAsset(source, "assets/opaque", "wave.png")
        val pending = List(3) { async { store.image(key) } }
        val picture = pending.awaitAll().first()
        for (request in pending) assertSame(picture, request.await())
        assertEquals("👋", store.warm(source)?.manifest?.entries?.single()?.emoji)
        assertSame(picture, store.warm(key))
        assertEquals(6, picture.size.width)
        assertArrayEquals(data, File(picture.path).readBytes())
        assertNull(store.warm(key.copy(source = source.copy(account = 9202))))
        assertTrue(runCatching { store.image(key.copy(name = "wrong.jpg")) }.isFailure)
        assertTrue(validSticker("ok.png", data))
        for (extension in listOf("tgs", "jpg", "gif", "webp", "heic")) assertFalse(validSticker("x.$extension", data))
        assertEquals(1, root.cacheEntries().count())
        val other = root.resolve("not-a-preview").apply { writeText("keep") }
        val link = Files.createSymbolicLink(root.resolve("stickers/9201/link").toPath(), other.toPath())
        store.clear()
        assertTrue(root.cacheEntries().none())
        assertTrue(Files.isSymbolicLink(link))
        assertEquals("keep", other.readText())
        assertFalse(File(picture.path).exists())
        assertNull(store.warm(key))
        assertNull(store.warm(source))
        assertTrue(file.isFile)
        assertTrue(File(store.image(key).path).exists())
    }

    @Test fun staleSourceRetirementAndUnreadableEntriesCannotRepopulateAnOldKey() = isolated { root, store ->
        val file = root.resolve("source.xdc")
        val source = StickerSource(9203, 10, file.path, 0)
        val key = StickerAsset(source, "assets/opaque", "wave.png")
        assertTrue(runCatching { store.read(source) }.isFailure)
        assertNull(store.warm(source))
        archive(file, png(Color.RED))
        val old = store.image(key)
        val stamp = file.lastModified()
        archive(file, png(Color.GREEN))
        check(file.setLastModified(stamp + 2000))
        val current = store.image(key)
        assertNotEquals(old.path, current.path)
        assertSame(current, store.warm(key))
        check(File(current.path).delete())
        assertArrayEquals(png(Color.GREEN), File(store.image(key).path).readBytes())
        val other = key.copy(source = source.copy(account = 9204))
        val next = store.image(other)
        assertNotEquals(next.path, current.path)
        store.forget(source.account)
        assertNull(store.warm(source))
        assertNull(store.warm(key))
        assertSame(next, store.warm(other))
        assertTrue(runCatching { store.image(key) }.isFailure)
        assertTrue(file.delete())
        assertTrue(runCatching { store.read(other.source) }.isFailure)
        assertNull(store.warm(other))
    }
}
