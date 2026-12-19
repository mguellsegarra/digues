// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.graphics.Canvas as AndroidCanvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import androidx.compose.foundation.layout.offset
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Typeface
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import kotlin.math.*

internal class SelectionCheck(private val density: Float, private val dialog: Boolean) {
    private fun dp(value: Float) = ceil(value * density)
    private val diameter = if (dialog) 21f else 24f
    val pixels = dp(if (dialog) 24f else 26f).toInt()
    private val center = (pixels / 2).toFloat()
    private val radius = dp(diameter / 2f)
    private val tick = Path()
    private val white = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
        strokeWidth = dp(1.9f)
        color = Color.WHITE
    }
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = dp(if (dialog) 3f else 1.5f)
    }
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
    }
    private val clear = Paint(Paint.ANTI_ALIAS_FLAG).apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.CLEAR) }

    fun draw(canvas: AndroidCanvas, progress: Float, number: String, fill: Int, surface: Int) {
        val c = center
        if (dialog) {
            if (progress <= 0f) return
            val arc = radius - dp(.2f)
            fun component(channel: Int) = (255 + (channel - 255) * progress).toInt()
            stroke.color = Color.argb((Color.alpha(surface) * progress).toInt(), component(Color.red(surface)),
                component(Color.green(surface)), component(Color.blue(surface)))
            canvas.drawArc(c - arc, c - arc, c + arc, c + arc, 90f, (270 * progress).toInt().toFloat(), false, stroke)
        } else drawGalleryRing(canvas, progress, surface)
        if (progress <= 0f) return
        drawDisk(canvas, progress, fill)
        if (progress <= .5f) return
        if (dialog) drawTick(canvas, 2 * progress - 1f) else drawNumber(canvas, progress, number)
    }

    private fun drawGalleryRing(canvas: AndroidCanvas, progress: Float, surface: Int) {
        val c = center
        val under = 0x0C000000
        paint.color = under
        canvas.drawCircle(c, c, radius - dp(1f), paint)
        stroke.color = Color.WHITE
        canvas.drawCircle(c, c, radius - dp(1.5f), stroke)
        if (progress <= 0f) return

        val arc = radius - dp(.2f)
        val degrees = (-360 * progress).toInt().toFloat()
        stroke.color = surface
        stroke.alpha = (Color.alpha(surface) * progress).toInt()
        canvas.drawArc(c - arc, c - arc, c + arc, c + arc, 0f, degrees, false, stroke)
        stroke.color = under
        stroke.alpha = (Color.alpha(under) * progress).toInt()
        canvas.drawArc(c - arc, c - arc, c + arc, c + arc, 0f, degrees, false, stroke)
    }

    private fun drawDisk(canvas: AndroidCanvas, progress: Float, fill: Int) {
        val c = center
        val circle = min(1f, 2 * progress)
        val disk = radius - dp(.5f)
        val span = dp(diameter)
        val half = span / 2f
        val layer = canvas.save()
        canvas.translate(c - half, c - half)
        if (circle < 1f) canvas.saveLayerAlpha(0f, 0f, span, span, 255)
        paint.color = fill
        canvas.drawCircle(half, half, disk, paint)
        if (circle < 1f) canvas.drawCircle(half, half, disk * (1f - circle), clear)
        canvas.restoreToCount(layer)
    }

    private fun drawTick(canvas: AndroidCanvas, scale: Float) {
        fun side(dp: Float): Float {
            val value = dp(dp) * scale
            return sqrt(value * value / 2f)
        }
        val x = center - dp(1.5f)
        val y = center + dp(4f)
        val short = side(4f)
        val long = side(9f)
        tick.reset()
        tick.moveTo(x - short, y - short)
        tick.lineTo(x, y)
        tick.lineTo(x + long, y - long)
        canvas.drawPath(tick, white)
    }

    private fun drawNumber(canvas: AndroidCanvas, progress: Float, number: String) {
        val c = center
        val length = number.length
        paint.textSize = dp(if (length <= 2) 14f else if (length == 3) 10f else 8f)
        paint.color = Color.WHITE
        val baseline = dp(if (length <= 2) 18f else if (length == 3) 16.5f else 15.75f)
        val save = canvas.save()
        canvas.scale(2 * progress - 1f, 1f, c, c)
        canvas.drawText(number, c - paint.measureText(number) / 2, baseline, paint)
        canvas.restoreToCount(save)
    }
}

@Composable
internal fun NumberCheck(index: Int) {
    val density = LocalDensity.current
    val badge = remember(density) { SelectionCheck(density.density, dialog = false) }
    val tint = accent.toArgb()
    val under = colors.surface.toArgb()
    val progress = animateFloatAsState(if (index < 0) 0f else 1f,
        if (LocalStore.current.power.reduceMotion) snap() else tween(200, easing = tickEasing), label = "photo number")
    var last by remember { mutableIntStateOf(index) }
    if (index >= 0 && last != index) SideEffect { last = index }
    val number = ((if (index >= 0) index else last) + 1).toString()
    Canvas(Modifier.size(with(density) { badge.pixels.toDp() })) {
        badge.draw(drawContext.canvas.nativeCanvas, progress.value, number, tint, under)
    }
}

@Composable
internal fun DialogCheck(checked: Boolean, modifier: Modifier = Modifier.offset(34.dp, 31.dp)) {
    val progress = selectionOffset(checked) ?: return
    val density = LocalDensity.current
    val badge = remember(density) { SelectionCheck(density.density, dialog = true) }
    val tint = accent.toArgb()
    val under = colors.surface.toArgb()
    Canvas(modifier.size(with(density) { badge.pixels.toDp() })) {
        badge.draw(drawContext.canvas.nativeCanvas, progress.value, "", tint, under)
    }
}
