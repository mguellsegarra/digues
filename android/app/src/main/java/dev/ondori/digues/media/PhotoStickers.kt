package dev.ondori.digues.media

import android.graphics.Bitmap
import android.graphics.Canvas
import com.airbnb.lottie.LottieDrawable
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt

internal suspend fun stickerFrame(file: MediaFile, side: Int = 1024): Bitmap? {
    require(side in 1..1024)
    if (!file.tgs) return MediaCache.thumbnail(file, side)
    val composition = MediaCache.animation(file) ?: return null
    return withContext(Dispatchers.Default) {
        val bounds = composition.bounds
        val scale = side.toFloat() / maxOf(bounds.width(), bounds.height()).coerceAtLeast(1)
        val width = (scale * bounds.width()).roundToInt().coerceAtLeast(1)
        val height = (scale * bounds.height()).roundToInt().coerceAtLeast(1)
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        LottieDrawable().apply {
            setComposition(composition)
            progress = 0f
            setBounds(0, 0, width, height)
            draw(Canvas(bitmap))
            clearComposition()
        }
        bitmap
    }
}
