package dev.ondori.digues.media

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.util.LruCache
import dev.ondori.digues.domain.Crop
import dev.ondori.digues.domain.ImagePoint
import dev.ondori.digues.domain.MarkFont
import dev.ondori.digues.domain.PhotoMark
import kotlin.math.*

// Measure once in a fixed coordinate space so a new export resolution never reflows a line.
private const val EM = 100f

internal class PhotoCaptions {
    private data class Key(val text: String, val font: MarkFont, val color: Int, val framed: Boolean, val width: Int)
    private val cache = object : LruCache<Key, Label>(24) {
        override fun create(key: Key): Label {
            val brush = TextPaint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply {
                textSize = EM
                color = key.color
                typeface = when (key.font) {
                    MarkFont.Sans -> Typeface.DEFAULT_BOLD
                    MarkFont.Serif -> Typeface.create(Typeface.SERIF, Typeface.BOLD)
                    MarkFont.Monospace -> Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
                }
                if (!key.framed) setShadowLayer(EM * .09f, 0f, EM * .02f, Color.BLACK)
            }
            val layout = StaticLayout.Builder.obtain(key.text, 0, key.text.length, brush, key.width)
                .setAlignment(Layout.Alignment.ALIGN_CENTER)
                .setIncludePad(false)
                .setHyphenationFrequency(Layout.HYPHENATION_FREQUENCY_NONE)
                .apply { if (android.os.Build.VERSION.SDK_INT >= 28) setUseLineSpacingFromFallbacks(true) }
                .build()
            return Label(layout, key.framed)
        }
    }

    class Label(val layout: StaticLayout, framed: Boolean) {
        private val width = (0 until layout.lineCount).maxOf(layout::getLineMax) + .36f * EM
        private val height = layout.height + .14f * EM
        private val frame = if (!framed) null else Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = if (Color.luminance(layout.paint.color) < .22f) Color.WHITE else Color.BLACK
        }
        fun width(size: Float) = width * size / EM
        fun height(size: Float) = height * size / EM
        fun draw(canvas: Canvas, size: Float) {
            val save = canvas.save()
            canvas.scale(size / EM, size / EM)
            if (frame != null) canvas.drawRoundRect(-width / 2f, -height / 2f, width / 2f, height / 2f,
                .16f * EM, .16f * EM, frame)
            canvas.translate(-layout.width / 2f, -layout.height / 2f)
            layout.draw(canvas)
            canvas.restoreToCount(save)
        }
    }

    operator fun get(mark: PhotoMark): Label =
        requireNotNull(cache.get(Key(mark.label, mark.font, mark.color, mark.framed, mark.lineWidth)))

    fun fitted(mark: PhotoMark, crop: Crop, aspect: Float): PhotoMark {
        require(aspect > 0f && aspect.isFinite())
        val w = max(1f, aspect)
        val h = max(1f, 1f / aspect)
        val availableW = w * crop.width * .86f
        val availableH = h * crop.height * .86f
        val angle = Math.toRadians(mark.rotation.toDouble())
        val x = abs(cos(angle).toFloat())
        val y = abs(sin(angle).toFloat())
        val lineWidth = min(availableW / x, availableH / y)
        var size = mark.scale
        var result = mark
        var rotatedWidth = 0f
        var rotatedHeight = 0f
        // Reflow long pasted titles at a smaller size before applying the final scale.
        for (pass in 0..2) {
            result = mark.copy(lineWidth = ((lineWidth / size - .36f) * EM).toInt().coerceIn(1, 65536))
            val label = get(result)
            rotatedWidth = x * label.width(1f) + y * label.height(1f)
            rotatedHeight = y * label.width(1f) + x * label.height(1f)
            val limit = min(availableW / rotatedWidth, availableH / rotatedHeight)
            if (size <= limit) break
            if (pass == 2 || result.lineWidth < EM) {
                size = limit
                break
            }
            size = sqrt(size * limit)
        }
        val point = mark.points.first()
        val dx = rotatedWidth * size / (2 * w)
        val dy = rotatedHeight * size / (2 * h)
        val center = ImagePoint(point.x.coerceIn(crop.left + dx, crop.right - dx),
            point.y.coerceIn(crop.top + dy, crop.bottom - dy))
        return result.copy(points = listOf(center), weight = size / mark.tool.thickness)
    }
}
