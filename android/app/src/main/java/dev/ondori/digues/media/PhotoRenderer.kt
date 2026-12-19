package dev.ondori.digues.media

import android.content.Context
import android.graphics.*
import dev.ondori.digues.domain.*
import java.io.File
import kotlin.math.*
import kotlinx.coroutines.*

internal object PhotoRenderer {
    private const val quality = Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG

    private fun color(edit: PhotoEdit): ColorMatrixColorFilter {
        val c = edit.contrast
        val b = edit.brightness * 255f + (1f - c) * 127.5f
        val matrix = ColorMatrix()
        matrix.setSaturation(edit.saturation)
        matrix.postConcat(ColorMatrix(floatArrayOf(
            c, 0f, 0f, 0f, b, 0f, c, 0f, 0f, b, 0f, 0f, c, 0f, b, 0f, 0f, 0f, 1f, 0f
        )))
        return ColorMatrixColorFilter(matrix)
    }

    private fun transform(bitmap: Bitmap, w: Float, h: Float, edit: PhotoEdit): Matrix {
        val m = Matrix()
        m.postTranslate(-bitmap.width / 2f, -bitmap.height / 2f)
        if (edit.flip) m.postScale(-1f, 1f)
        m.postRotate(edit.turns * 90f)
        if (edit.turns % 2 == 0) m.postScale(w / bitmap.width, h / bitmap.height)
        else m.postScale(w / bitmap.height, h / bitmap.width)
        m.postTranslate(w / 2, h / 2)
        return m
    }

    fun blurred(bitmap: Bitmap): Bitmap {
        val factor = 42f / minOf(bitmap.width, bitmap.height)
        return Bitmap.createScaledBitmap(bitmap, (bitmap.width * factor).roundToInt().coerceIn(1, 200),
            (bitmap.height * factor).roundToInt().coerceIn(1, 200), true)
    }

    fun draw(canvas: Canvas, bitmap: Bitmap, w: Float, h: Float, edit: PhotoEdit, blur: Bitmap?,
             stickers: Map<String, Bitmap>, live: PhotoMark? = null, captions: PhotoCaptions = PhotoCaptions()) {
        val tint = color(edit)
        val paint = Paint(quality).apply { colorFilter = tint }
        canvas.drawBitmap(bitmap, transform(bitmap, w, h, edit), paint)
        if (edit.marks.isEmpty() && live == null) return
        val saved = canvas.saveLayer(0f, 0f, w, h, null)
        val soft = blur?.let { small ->
            BitmapShader(small, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply {
                setLocalMatrix(transform(small, w, h, edit))
            }
        }
        for (mark in edit.marks) stroke(canvas, mark, w, h, tint, soft, stickers, captions)
        if (live != null) stroke(canvas, live, w, h, tint, soft, stickers, captions)
        canvas.restoreToCount(saved)
    }

    private fun stroke(canvas: Canvas, mark: PhotoMark, w: Float, h: Float, tint: ColorFilter, blur: Shader?,
                       stickers: Map<String, Bitmap>, captions: PhotoCaptions) {
        val from = mark.points.firstOrNull() ?: return
        val to = mark.points.last()
        val x0 = from.x * w
        val y0 = from.y * h
        val x = to.x * w
        val y = to.y * h
        val width = minOf(w, h) * mark.weight * mark.tool.thickness
        val brush = Paint(quality).apply {
            color = mark.color
            strokeWidth = width
            strokeJoin = Paint.Join.ROUND
            strokeCap = Paint.Cap.ROUND
            style = Paint.Style.STROKE
        }
        when (mark.tool) {
            PaintTool.Text, PaintTool.Sticker -> {
                val save = canvas.save()
                canvas.translate(x, y)
                canvas.rotate(mark.rotation)
                if (mark.mirror) canvas.scale(-1f, 1f)
                try {
                    if (mark.tool == PaintTool.Text) {
                        captions[mark].draw(canvas, width)
                    } else {
                        val image = stickers[mark.sticker] ?: return
                        val ratio = image.width.toFloat() / image.height
                        val dx = width * min(1f, ratio) / 2
                        val dy = width * min(1f, 1 / ratio) / 2
                        canvas.drawBitmap(image, null, RectF(-dx, -dy, dx, dy), brush)
                    }
                } finally {
                    canvas.restoreToCount(save)
                }
                return
            }
            PaintTool.Arrow -> {
                canvas.drawLine(x0, y0, x, y, brush)
                val theta = atan2(y - y0, x - x0)
                val length = minOf(width * 5, hypot(x - x0, y - y0) * .55f)
                for (a in listOf(theta - .54f, theta + .54f)) canvas.drawLine(x, y, x - length * cos(a), y - length * sin(a), brush)
                return
            }
            PaintTool.Blur -> {
                brush.shader = blur ?: return
                brush.colorFilter = tint
            }
            PaintTool.Eraser -> brush.xfermode = PorterDuffXfermode(PorterDuff.Mode.CLEAR)
            PaintTool.Marker -> brush.alpha = 140
            PaintTool.Neon -> brush.setShadowLayer(width, 0f, 0f, brush.color)
            PaintTool.Pen -> Unit
        }
        val path = Path().apply {
            moveTo(x0, y0)
            for (i in 1 until mark.points.size) {
                val prev = mark.points[i - 1]
                val next = mark.points[i]
                quadTo(prev.x * w, prev.y * h, (prev.x + next.x) * w / 2, (prev.y + next.y) * h / 2)
            }
            lineTo(x + .01f, y)
        }
        canvas.drawPath(path, brush)
        if (mark.tool == PaintTool.Neon) {
            brush.clearShadowLayer()
            brush.strokeWidth *= .43f
            brush.color = Color.WHITE
            canvas.drawPath(path, brush)
        }
    }

    fun render(source: Bitmap, edit: PhotoEdit, stickers: Map<String, Bitmap>): Bitmap {
        val w = if (edit.turns % 2 == 0) source.width else source.height
        val h = if (edit.turns % 2 == 0) source.height else source.width
        val crop = edit.crop
        val bitmap = Bitmap.createBitmap((w * crop.width).roundToInt().coerceAtLeast(1),
            (h * crop.height).roundToInt().coerceAtLeast(1), Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawColor(Color.WHITE)
        canvas.translate(-crop.left * w, -crop.top * h)
        val blur = if (edit.marks.any { it.tool == PaintTool.Blur }) blurred(source) else null
        draw(canvas, source, w.toFloat(), h.toFloat(), edit, blur, stickers)
        return bitmap
    }

    suspend fun export(context: Context, account: Long, path: String, edit: PhotoEdit, stickers: Map<String, Bitmap>): LibraryItem {
        var pending: File? = null
        try {
            return withContext(Dispatchers.IO) {
                val source = requireNotNull(MediaCache.decode(path, 3072))
                val image = try { render(source, edit, stickers) } finally { source.recycle() }
                try {
                    ensureActive()
                    val file = context.outgoing(account, "jpg")
                    pending = file
                    writeJpeg(image, file)
                    ensureActive()
                    LibraryItem.privateFile(file, "image/jpeg", File(path).nameWithoutExtension + ".jpg")
                } finally { image.recycle() }
            }
        } catch (e: Exception) {
            context.discardAttachment(account, pending?.path)
            throw e
        }
    }
}
