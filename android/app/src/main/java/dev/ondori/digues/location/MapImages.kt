package dev.ondori.digues.location

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.LruCache
import dev.ondori.digues.*
import dev.ondori.digues.domain.*
import java.io.File
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.*
import okhttp3.*

internal class MapImages(private val context: Context) {
    private val cache = object : LruCache<Pair<Long, MapTile>, Bitmap>(15 * 1024 * 1024) {
        override fun sizeOf(key: Pair<Long, MapTile>, value: Bitmap) = value.allocationByteCount
    }
    private val loads = Array(16) { Mutex() }
    private val workers = Dispatchers.IO.limitedParallelism(3)
    private val clients = mutableMapOf<Long, OkHttpClient>()

    private fun client(id: Long) = synchronized(clients) {
        clients.getOrPut(id) {
            OkHttpClient.Builder()
                .cache(Cache(File(context.cacheDir, "tiles/$id"), 40L shl 20))
                .callTimeout(15, TimeUnit.SECONDS).followRedirects(false).build()
        }
    }

    fun warm(id: Long, tile: MapTile): Bitmap? = cache[id to tile]

    suspend fun load(id: Long, tile: MapTile, offline: Boolean): Bitmap? = withContext(workers) {
        loads[tile.hashCode() and 15].withLock {
            warm(id, tile) ?: optional {
                val url = "https://tile.openstreetmap.org/${tile.level}/${tile.column}/${tile.row}.png"
                val request = Request.Builder().url(url)
                    .header("User-Agent", "Digues/${BuildConfig.VERSION_NAME} (dev.ondori.digues; https://digues.me)")
                    .apply { if (offline) cacheControl(CacheControl.FORCE_CACHE) }.build()
                val data = client(id).newCall(request).execute().use { response ->
                    check(response.isSuccessful)
                    requireNotNull(response.body).byteStream().use { it.bounded(512 * 1024) }
                }
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(data, 0, data.size, bounds)
                require(bounds.outWidth == 256 && bounds.outHeight == 256)
                val image = requireNotNull(BitmapFactory.decodeByteArray(data, 0, data.size))
                cache.put(id to tile, image)
                image
            }
        }
    }

    suspend fun clear() = withContext(workers) {
        val folders = File(context.cacheDir, "tiles").listFiles().orEmpty()
        for (dir in folders) {
            val id = dir.name.toLongOrNull() ?: continue
            client(id).cache?.evictAll()
        }
        cache.evictAll()
    }

    suspend fun forget(id: Long) = withContext(workers) {
        for (key in cache.snapshot().keys) if (key.first == id) cache.remove(key)
        val old = synchronized(clients) { clients.remove(id) }
        old?.dispatcher?.cancelAll()
        optional { old?.cache?.delete() }
        Unit
    }
}
