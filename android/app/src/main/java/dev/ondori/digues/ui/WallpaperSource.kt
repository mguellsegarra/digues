// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.content.Context
import android.graphics.Bitmap
import android.util.LruCache
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.toArgb
import coil3.BitmapImage
import coil3.imageLoader
import coil3.request.ImageRequest
import coil3.request.SuccessResult
import coil3.request.allowHardware
import coil3.size.Scale
import dev.ondori.digues.ChatController
import dev.ondori.digues.domain.Appearance
import dev.ondori.digues.domain.ChatBars
import dev.ondori.digues.domain.backdropColors
import dev.ondori.digues.optional
import java.io.File
import kotlinx.coroutines.*

internal data class WallpaperPhoto(val account: Long, val source: Any, val dimmed: Boolean)

internal fun Appearance.photoKey(account: Long): WallpaperPhoto? {
    val data = wallpaperPhotos[wallpaper] ?: image?.takeIf { wallpaper == "photo" }?.let(::File) ?: return null
    return WallpaperPhoto(account, data, dimmed)
}

internal object WallpaperSamples {
    private val photos = LruCache<WallpaperPhoto, WallpaperSample>(12)
    private var generation = 0

    @Synchronized fun forget(account: Long) {
        generation++
        photos.snapshot().keys.filter { it.account == account }.forEach(photos::remove)
    }
    fun warm(key: WallpaperPhoto) = photos[key]

    suspend fun load(context: Context, key: WallpaperPhoto): WallpaperSample? {
        warm(key)?.let { return it }
        val started = synchronized(this) { generation }
        val request = ImageRequest.Builder(context).data(key.source)
            .memoryCacheKey("wallpaper/${key.account}/${key.source}/sample")
            .allowHardware(false).size(90, 120).scale(Scale.FIT).build()
        val result = context.imageLoader.execute(request) as? SuccessResult ?: return null
        val image = (result.image as? BitmapImage)?.bitmap ?: return null
        return withContext(Dispatchers.Default) {
            val scale = maxOf(1f, image.width / 90f, image.height / 120f)
            val w = maxOf(1, (image.width / scale).toInt())
            val h = maxOf(1, (image.height / scale).toInt())
            val small = Bitmap.createScaledBitmap(image, w, h, true)
            val pixels = IntArray(w * h)
            small.getPixels(pixels, 0, w, 0, 0, w, h)
            soften(pixels, w, h, key.dimmed)
            val map = Bitmap.createBitmap(pixels, w, h, Bitmap.Config.ARGB_8888)
            map.setHasAlpha(false)
            map.prepareToDraw()
            val sample = WallpaperSample(map, pixels)
            ensureActive()
            synchronized(this@WallpaperSamples) { if (started == generation) photos.put(key, sample) }
            sample
        }
    }

    private fun soften(pixels: IntArray, w: Int, h: Int, dimmed: Boolean) {
        val tmp = IntArray(pixels.size)
        fun filter(input: IntArray, output: IntArray, count: Int, length: Int, step: Int, stride: Int, scale: Float) {
            for (row in 0 until count) for (pos in 0 until length) {
                var r = 0
                var g = 0
                var b = 0
                for (d in -10..10) {
                    val pixel = input[row * stride + (pos + d).coerceIn(0, length - 1) * step]
                    val weight = 11 - kotlin.math.abs(d)
                    r += (pixel shr 16 and 255) * weight
                    g += (pixel shr 8 and 255) * weight
                    b += (pixel and 255) * weight
                }
                output[row * stride + pos * step] = android.graphics.Color.rgb(
                    (r * scale / 121).toInt(), (g * scale / 121).toInt(), (b * scale / 121).toInt())
            }
        }
        filter(pixels, tmp, h, w, 1, w, 1f)
        filter(tmp, pixels, w, h, w, 1, if (dimmed) .58f else 1f)
    }
}

internal class ChatBackdrop(val motion: MotionWallpaper?, private val fixed: WallpaperSample?, private val fallback: WallpaperSample) {
    val bars get() = (fixed ?: motion?.settled ?: fallback).bars
    fun frame(): WallpaperSample = fixed ?: motion?.frame() ?: fallback
}

@Composable
internal fun rememberChatBackdrop(c: ChatController, style: Appearance, active: Boolean): ChatBackdrop {
    val night = dark
    val shades = remember(style, night) { style.backdropColors(night) }
    val photo = remember(style, c.account) { style.photoKey(c.account) }
    val motion = if (photo == null) remember(c.account, shades) { MotionWallpaper(c.account, shades) } else null
    val negative = style.tile != null && (style.intensity ?: if (night) -.40f else .50f) < 0
    val fixed = when {
        photo != null -> key(photo) {
            produceState(WallpaperSamples.warm(photo)) {
                if (value == null) {
                    val sample = optional { WallpaperSamples.load(c.store.app, photo) }
                    ensureActive()
                    if (c.store.accountId == photo.account) value = sample
                }
            }.value
        }
        negative -> remember { WallpaperSample(android.graphics.Color.BLACK) }
        shades.size == 1 -> remember(shades) { WallpaperSample(shades.first()) }
        else -> null
    }
    val base = if (photo == null) shades.first() else colors.surface.toArgb()
    val backdrop = remember(motion, fixed, base) { ChatBackdrop(motion, fixed, WallpaperSample(base)) }
    if (active) {
        val icons = backdrop.bars
        DisposableEffect(c, icons) {
            val bars = ChatBars(c.key, icons)
            c.store.chatBars = bars
            onDispose { if (c.store.chatBars === bars) c.store.chatBars = null }
        }
    }
    return backdrop
}
