package dev.ondori.digues

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.content.ContextWrapper
import android.graphics.Bitmap
import dev.ondori.digues.domain.Downloaded
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.util.concurrent.atomic.AtomicInteger
import okhttp3.HttpUrl.Companion.toHttpUrl

internal class LinkPreviewStoreTest {
    private val page = "https://digues.me/"
    private val html = """<title>Digues</title><meta property="og:image" content="photo.png">"""

    private fun isolated(body: suspend CoroutineScope.(File, LinkPreviews, CompletableDeferred<Unit>,
        CompletableDeferred<Unit>, AtomicInteger) -> Unit) = runBlocking {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val directory = Files.createTempDirectory(app.cacheDir.toPath(), "preview-").toFile()
        val context = object : ContextWrapper(app) {
            override fun getCacheDir(): File = directory
        }
        val started = CompletableDeferred<Unit>()
        val send = CompletableDeferred<Unit>()
        val count = AtomicInteger()
        val previews = LinkPreviews(context) { url, _, _, _ ->
            if (url == page) {
                count.incrementAndGet()
                Downloaded(url.toHttpUrl(), html.encodeToByteArray(), "text/html")
            } else {
                started.complete(Unit)
                send.await()
                val bitmap = Bitmap.createBitmap(12, 8, Bitmap.Config.ARGB_8888)
                val image = ByteArrayOutputStream()
                bitmap.compress(Bitmap.CompressFormat.PNG, 100, image)
                bitmap.recycle()
                Downloaded(url.toHttpUrl(), image.toByteArray(), "image/png")
            }
        }
        try {
            withTimeout(12_000) { body(directory, previews, started, send, count) }
        } finally {
            send.complete(Unit)
            directory.deleteRecursively()
        }
        Unit
    }

    @Test fun cachedOnlyNeverQueuesBehindAPageDownload() = isolated { _, store, started, send, requests ->
        val network = async { store.fetch(1, page) }
        started.await()
        val hit = withTimeoutOrNull(1_000) { store.fetch(1, page, cachedOnly = true) == null }
        send.complete(Unit)
        val card = requireNotNull(network.await())
        assertEquals("Opening a chat waited for the network", true, hit)
        assertSame(card, store.fetch(1, page, cachedOnly = true))
        assertEquals(1, requests.get())
    }

    @Test fun clearedCacheRejectsAnImageThatArrivesLater() = isolated { folder, store, started, send, _ ->
        val old = async { store.fetch(1, page) }
        started.await()
        store.forget()
        send.complete(Unit)
        assertNull(old.await())
        assertNull(store.warm(1, page))
        assertFalse(folder.walk().any { it.isFile })
        val current = requireNotNull(store.fetch(1, page))
        assertTrue(File(requireNotNull(current.imagePath)).isFile)
        val target = folder.resolve("other").apply { writeText("outside the cache") }
        val link = Files.createSymbolicLink(folder.resolve("links/shortcut").toPath(), target.toPath())
        val entries = folder.cacheEntries().toList()
        assertEquals(setOf("json", "jpg"), entries.map { it.extension }.toSet())
        store.forget()
        assertTrue(folder.cacheEntries().none())
        assertTrue(entries.none { it.exists() })
        assertTrue(Files.isSymbolicLink(link))
        assertEquals("outside the cache", target.readText())
        assertNull(store.fetch(1, page, cachedOnly = true))
    }

    @Test fun removedProfileCannotBeRepopulatedByItsPendingDownloads() = isolated { folder, store, started, send, requests ->
        val old = async { store.fetch(1, page) }
        started.await()
        store.forget(1)
        send.complete(Unit)
        assertNull(old.await())
        assertNull(store.fetch(1, page))
        assertNotNull(store.fetch(2, page))
        assertTrue(folder.walk().filter { it.isFile }.all { it.name.startsWith("2-") })
        assertEquals(2, requests.get())
    }
}
