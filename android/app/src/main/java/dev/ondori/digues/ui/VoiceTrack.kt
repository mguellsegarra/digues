// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import androidx.core.graphics.ColorUtils
import dev.ondori.digues.domain.VoiceTarget
import dev.ondori.digues.domain.VoiceWindow
import kotlin.math.*

/** Drawing buffers live for the whole recording, including when a trim moves across several bars per frame. */
internal class VoiceTrack(
    initial: VoiceWindow, private val accent: Int, dark: Boolean, private val motion: Boolean
) {
    private val density = initial.density
    private fun dp(value: Float) = ceil(value * density)
    val handleColor = Color.rgb(max(0, Color.red(accent) - 17), max(0, Color.green(accent) - 18),
        max(0, Color.blue(accent) - 18))
    private val barColor = ColorUtils.blendARGB(accent, Color.WHITE, .46f)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val rect = RectF()
    private val path = Path()
    private val radii = FloatArray(8)
    private val dust = if (motion) VoiceDust(density, initial.count, accent, dark) else null
    private val burst = if (motion) TrimBurst(density, dark, accent) else null
    private val cut = FloatArray(initial.count) { i ->
        val fraction = (i + .5f) / initial.count
        if (fraction < initial.start || fraction > initial.end) 1f else 0f
    }

    fun draw(canvas: Canvas, window: VoiceWindow, height: Float, levels: FloatArray, progress: Float, played: Float,
             target: VoiceTarget?, press: Float, dt: Float) {
        val cy = height / 2f
        val half = min(height, dp(32f)) * .5f
        val radius = min(dp(9f), half)
        val top = cy - half
        val bottom = cy + half
        val start = window.left - window.handle
        val end = window.right + window.handle
        paint.color = accent
        canvas.drawRoundRect(start, top, end, bottom, radius, radius, paint)
        val bar = window.barWidth
        val elapsed = dt.coerceIn(0f, 64f)
        val dtSec = elapsed / 1000f
        val damp = .2.pow(dtSec.toDouble()).toFloat()
        val limit = max(0f, half - dp(1.2f))
        val current = window.start + progress.coerceIn(0f, 1f) * (window.end - window.start)
        val playedColor = ColorUtils.blendARGB(barColor, Color.WHITE, played)
        val minHeight = dp(2f)
        val maxHeight = dp(13f)
        for (i in cut.indices) {
            val position = (i + .5f) / window.count
            val out = position < window.start || position > window.end
            val previous = cut[i]
            val t = when {
                !motion -> if (out) 1f else 0f
                out -> min(1f, previous + elapsed / 250f)
                else -> max(0f, previous - elapsed / 300f)
            }
            cut[i] = t
            val h = minHeight + (maxHeight - minHeight) * levels[i]
            val x = window.inset + i * window.pitch + (window.pitch - bar) * .5f
            if (previous <= 0f && t > 0f && dust != null) {
                dust.start(i)
                val bx = window.inset + i * window.pitch + window.pitch * .5f
                val direction = if (position < (window.start + window.end) / 2f) -1f else 1f
                burst?.emit(bx, cy, window.pitch, h, direction, levels[i])
            }
            if (t >= 1f && motion) continue
            val alpha: Float
            val scale: Float
            when {
                out && !motion -> {
                    scale = .8f
                    alpha = .4f
                }
                out -> {
                    val ease = tickEasing.transform(t)
                    scale = 1f - .45f * ease
                    alpha = (1f - ease) * (1f - ease)
                }
                else -> {
                    val back = (1f - t) - 1f
                    scale = max(0f, 1f + 2.4f * back * back * back + 1.4f * back * back)
                    alpha = ((1f - t) * 2.5f).coerceIn(0f, 1f)
                }
            }
            if (alpha <= 0f || scale <= 0f) continue
            val tone = when {
                out && !motion -> accent
                position <= current && position >= window.start -> playedColor
                else -> barColor
            }
            paint.color = ColorUtils.setAlphaComponent(tone, (255f * alpha).toInt().coerceIn(0, 255))
            val hh = max(bar, h * scale)
            canvas.drawRoundRect(x, cy - hh * .5f, x + bar, cy + hh * .5f, bar * .5f, bar * .5f, paint)
        }
        if (dust != null) {
            for (i in cut.indices) {
                val t = cut[i]
                if (t <= 0f) continue
                val h = minHeight + (maxHeight - minHeight) * levels[i]
                val bx = window.inset + i * window.pitch + window.pitch * .5f
                val distance = if (bx < window.center) start - bx else bx - end
                dust.step(i, bx, cy, levels[i], h, bar, distance, limit, dtSec, damp, t >= 1f)
            }
            canvas.save()
            canvas.clipRect(0f, top, window.inset * 2 + window.span, bottom)
            canvas.clipOutRect(start + dp(2f), top, end - dp(2f), bottom)
            dust.draw(canvas)
            canvas.restore()
            canvas.save()
            canvas.clipOutRect(start, top - dp(40f), end, bottom + dp(40f))
            burst?.draw(canvas, elapsed)
            canvas.restore()
        }
        for (side in 0..1) {
            val l = if (side == 0) start else window.right
            val r = l + window.handle
            radii.fill(0f)
            if (side == 0) {
                radii.fill(radius, 0, 2)
                radii.fill(radius, 6, 8)
            } else radii.fill(radius, 2, 6)
            path.rewind()
            rect.set(l, top, r, bottom)
            path.addRoundRect(rect, radii, Path.Direction.CW)
            paint.color = handleColor
            canvas.drawPath(path, paint)
            val active = target == if (side == 0) VoiceTarget.Start else VoiceTarget.End
            val grip = dp(10f) * (if (active) 1f + .2f * press else 1f) * .5f
            val center = (l + r) * .5f
            paint.color = 0xccffffff.toInt()
            canvas.drawRoundRect(center - dp(.8f), cy - grip, center + dp(.8f), cy + grip, dp(1f), dp(1f), paint)
        }
    }
}
