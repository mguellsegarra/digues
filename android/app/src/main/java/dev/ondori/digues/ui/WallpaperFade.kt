// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ComposeShader
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.Shader
import android.os.Build
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.unit.dp
import dev.ondori.digues.domain.WallpaperBars
import kotlin.math.ceil

internal class WallpaperSample(val color: Int, val bars: WallpaperBars, val bitmap: Bitmap? = null) {
    val image = bitmap?.asImageBitmap()

    constructor(color: Int) : this(color, WallpaperBars.solid(color))

    constructor(bitmap: Bitmap, pixels: IntArray) :
        this(Color.BLACK, WallpaperBars.from(pixels, bitmap.width), bitmap)
}

internal class WallpaperFade(
    private val width: Int,
    private val height: Int,
    private val top: Int,
    private val bottom: Int,
    fade: Int
) {
    private val matrix = Matrix()
    private val upper = Paint(Paint.FILTER_BITMAP_FLAG)
    private val lower = Paint(Paint.FILTER_BITMAP_FLAG)
    private val status = Paint(Paint.FILTER_BITMAP_FLAG)
    private val navigation = Paint(Paint.FILTER_BITMAP_FLAG)
    private val span = fade.toFloat().coerceAtLeast(1f)
    private var last: WallpaperSample? = null

    private fun mask(color: Int, start: Float, end: Float): LinearGradient {
        val alpha = Color.alpha(color)
        val rgb = color and 0xffffff
        val stops = intArrayOf(0, 0x60, 0xb0, 0xe8)
        for (i in stops.indices) stops[i] = rgb or ((stops[i] * alpha / 285) shl 24)
        return LinearGradient(0f, start, 0f, end, stops, null, Shader.TileMode.CLAMP)
    }

    private fun shader(sample: WallpaperSample): BitmapShader? {
        val bitmap = sample.bitmap ?: return null
        val scale = maxOf(width.toFloat() / bitmap.width, height.toFloat() / bitmap.height)
        matrix.setScale(scale, scale)
        matrix.postTranslate((width - bitmap.width * scale) * .5f, (height - bitmap.height * scale) * .5f)
        return BitmapShader(bitmap, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply {
            if (Build.VERSION.SDK_INT >= 33) setFilterMode(BitmapShader.FILTER_MODE_LINEAR)
            setLocalMatrix(matrix)
        }
    }

    fun draw(canvas: Canvas, sample: WallpaperSample) {
        if (sample !== last) {
            last = sample
            val bitmap = shader(sample)
            fun masked(gradient: Shader): Shader =
                if (bitmap == null) gradient else ComposeShader(bitmap, gradient, PorterDuff.Mode.DST_IN)

            fun edge(start: Float, end: Float) = masked(LinearGradient(
                0f, start, 0f, end, sample.color and 0xffffff, sample.color, Shader.TileMode.CLAMP
            ))
            upper.shader = masked(mask(sample.color, top.toFloat(), top - span))
            lower.shader = masked(mask(sample.color, (height - bottom).toFloat(), height - bottom + span))
            status.shader = edge(top - span, top - span - span / 6f)
            navigation.shader = edge(height - bottom + span, height - bottom + span + span / 6f)
        }
        if (top > 0) canvas.drawRect(0f, 0f, width.toFloat(), top.toFloat(), upper)
        if (bottom > 0) canvas.drawRect(0f, (height - bottom).toFloat(), width.toFloat(), height.toFloat(), lower)
    }

    // Only the area beyond the 48 dp fade reaches full opacity under the system icons.
    fun protectSystemBars(canvas: Canvas) {
        if (top > span) canvas.drawRect(0f, 0f, width.toFloat(), top - span, status)
        if (bottom > span) canvas.drawRect(0f, height - bottom + span, width.toFloat(), height.toFloat(), navigation)
    }
}

internal fun Modifier.wallpaperFade(top: Int, bottom: Int, frame: () -> WallpaperSample) = drawWithCache {
    val renderer = WallpaperFade(size.width.toInt(), size.height.toInt(), top, bottom, ceil(48.dp.toPx()).toInt())
    onDrawWithContent {
        drawContent()
        drawIntoCanvas {
            renderer.draw(it.nativeCanvas, frame())
            renderer.protectSystemBars(it.nativeCanvas)
        }
    }
}
