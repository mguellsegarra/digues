package dev.ondori.digues.media

import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.util.AtomicFile
import dev.ondori.digues.domain.Appearance
import dev.ondori.digues.replace
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.RandomAccessFile
import java.util.UUID
import kotlin.math.max
import kotlin.math.roundToInt
import kotlinx.coroutines.*

internal class WallpaperDraft private constructor(
    private val output: File,
    private val bitmap: Bitmap,
    private val lowResolution: Bitmap?
) {
    fun preview(dimmed: Boolean) = Appearance(wallpaper = "photo", image = output.path, dimmed = dimmed)

    fun image(blur: Boolean) = if (blur) lowResolution ?: bitmap else bitmap

    suspend fun persist() = withContext(Dispatchers.IO) {
        val folder = requireNotNull(output.parentFile)
        if (!folder.mkdirs() && !folder.isDirectory) throw IOException("Wallpaper directory is unavailable")
        val bytes = ByteArrayOutputStream()
        if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 85, bytes)) throw IOException("Wallpaper encoding failed")
        ensureActive()
        AtomicFile(output).replace(bytes.toByteArray())
    }

    suspend fun discard() = withContext(NonCancellable + Dispatchers.IO) { AtomicFile(output).delete() }

    companion object {
        suspend fun load(context: Context, uri: Uri, account: Long) = withContext(Dispatchers.IO) {
            require(uri.scheme == "content")
            val input = context.contentResolver.openInputStream(uri) ?: throw IOException("Unreadable photo")
            input.use { read(it, context.cacheDir, context.noBackupFilesDir, account) }
        }

        suspend fun read(input: InputStream, cache: File, preferences: File, account: Long): WallpaperDraft =
            withContext(Dispatchers.IO) {
                require(account > 0)
                val target = File(preferences, "wallpapers/$account/${UUID.randomUUID()}.jpg")
                // A provider can give us a pipe. Use an unlinked, seekable descriptor for bounds and EXIF.
                val source = File.createTempFile("photo-", ".tmp", cache)
                val bitmap = RandomAccessFile(source, "rw").use { file ->
                    if (!source.delete()) throw IOException("Cannot unlink temporary photo")
                    val buffer = ByteArray(64 * 1024)
                    var total = 0L
                    while (true) {
                        ensureActive()
                        val size = input.read(buffer)
                        if (size == -1) break
                        total += size
                        if (total > 80L * 1024 * 1024) throw IOException("Image too large")
                        file.write(buffer, 0, size)
                    }
                    file.seek(0)
                    MediaCache.decode(file.fd, 2048) ?: throw IOException("Undecodable photo")
                }
                val small = if (Build.VERSION.SDK_INT < 31) {
                    val factor = 48f / max(bitmap.width, bitmap.height)
                    Bitmap.createScaledBitmap(bitmap, (bitmap.width * factor).roundToInt().coerceAtLeast(1),
                        (bitmap.height * factor).roundToInt().coerceAtLeast(1), true)
                } else null
                WallpaperDraft(target, bitmap, small)
            }
    }
}
