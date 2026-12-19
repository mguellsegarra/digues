// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import androidx.core.graphics.ColorUtils
import kotlin.math.*

internal fun voiceTones(accent: Int, dark: Boolean): IntArray {
    val mix = if (dark) floatArrayOf(0f, .10f, .22f, -.06f, .30f, .14f, -.03f, .40f)
        else floatArrayOf(0f, -.08f, .10f, -.04f, .18f, -.12f, .05f, .28f)
    return IntArray(mix.size) { i ->
        ColorUtils.blendARGB(accent, if (mix[i] >= 0f) Color.WHITE else Color.BLACK, abs(mix[i]))
    }
}

internal class VoiceRandom(private var state: Int) {
    operator fun invoke(): Float {
        var x = state
        x = x xor (x shl 13)
        x = x xor (x ushr 17)
        x = x xor (x shl 5)
        state = x
        return (x ushr 8) / 16777216f
    }
}

/** Short-lived particles emitted when a bar crosses a handle. */
internal class TrimBurst(private val density: Float, private val dark: Boolean, accent: Int) {
    private val colors = voiceTones(accent, dark)
    private val count = 2400
    private val life = FloatArray(count)
    private val age = FloatArray(count)
    private val x = FloatArray(count)
    private val y = FloatArray(count)
    private val vx = FloatArray(count)
    private val vy = FloatArray(count)
    private val phase = FloatArray(count)
    private val hue = FloatArray(count)
    private val sizes = IntArray(count)
    private val glint = BooleanArray(count)
    private val key = IntArray(count)
    private val offsets = IntArray(3 * colors.size * 3)
    private val counts = IntArray(offsets.size)
    private val points = FloatArray(count * 2)
    private val shine = FloatArray(count * 2)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { strokeCap = Paint.Cap.ROUND }
    private var next = 0
    private var alive = 0
    private var clock = 0f
    private var started = false
    private val random = VoiceRandom(0x2F6E2B1)
    private fun dp(value: Int) = ceil(value * density)

    fun emit(cx: Float, cy: Float, pitch: Float, height: Float, direction: Float, level: Float) {
        repeat((16f + 44f * level).roundToInt()) {
            val dy = random() - .5f
            val i = next
            next = (next + 1) % count
            if (life[i] <= 0f) alive++
            x[i] = cx + (random() - .5f) * pitch * 1.1f
            y[i] = cy + dy * height * 1.05f
            val speed = (.3f + random()) * dp(13)
            vx[i] = direction * speed * (.4f + random() * .8f)
            vy[i] = -dp(5) - random() * dp(17) + dy * dp(8)
            life[i] = .55f + random() * .45f
            age[i] = -random() * .05f
            phase[i] = random() * 6.2832f
            hue[i] = random() * colors.size
            val size = random()
            sizes[i] = if (size < .5f) 0 else if (size < .86f) 1 else 2
            glint[i] = random() < .07f
        }
    }

    fun draw(canvas: Canvas, elapsed: Float) {
        if (alive == 0) {
            started = false
            return
        }
        val dt = if (!started) .016f else min(.05f, elapsed / 1000f)
        started = true
        clock += dt
        val damping = .35.pow(dt.toDouble()).toFloat()
        val lift = dp(16)
        counts.fill(0)
        var highlights = 0
        for (i in life.indices) {
            key[i] = -1
            if (life[i] <= 0f) continue
            age[i] += dt
            if (age[i] >= life[i]) {
                life[i] = 0f
                alive--
                continue
            }
            if (age[i] < 0f) continue
            val u = age[i] / life[i]
            val ph = phase[i]
            vx[i] *= damping
            vy[i] = vy[i] * damping - lift * dt
            x[i] += (vx[i] + 9f * density * sin(ph + age[i] * 6.5f)) * dt
            y[i] += (vy[i] + 7f * density * cos(ph * 1.7f + age[i] * 5.5f)) * dt
            var a = min(1f, u / .07f) * (1f - u) * (1f - u * .35f)
            a *= .78f + .22f * sin(ph * 2f + age[i] * 11f)
            if (a < .03f) continue
            val color = (hue[i] + clock * 5f).toInt() % colors.size
            val alpha = if (a > .66f) 2 else if (a > .33f) 1 else 0
            key[i] = (sizes[i] * colors.size + color) * 3 + alpha
            counts[key[i]]++
            if (!dark && glint[i] && a > .3f && sin(ph * 3f + age[i] * 24f) > .35f) {
                shine[highlights++] = x[i]
                shine[highlights++] = y[i]
            }
        }
        var first = 0
        for (i in counts.indices) {
            offsets[i] = first
            first += counts[i] * 2
            counts[i] = 0
        }
        for (i in key.indices) {
            val k = key[i]
            if (k < 0) continue
            val slot = offsets[k] + counts[k] * 2
            points[slot] = x[i]
            points[slot + 1] = y[i]
            counts[k]++
        }
        for (k in counts.indices) {
            if (counts[k] == 0) continue
            val width = when (k / (colors.size * 3)) {
                0 -> .6f
                1 -> 1f
                else -> 1.5f
            }
            paint.color = colors[k / 3 % colors.size]
            val opacity = .3f + .35f * (k % 3)
            paint.alpha = (255f * min(1f, opacity * if (dark) 1f else 1.15f)).toInt()
            paint.strokeWidth = max(1f, width * density)
            canvas.drawPoints(points, offsets[k], counts[k] * 2, paint)
        }
        if (highlights > 0) {
            paint.color = colors.last()
            paint.alpha = 100
            paint.strokeWidth = density * 2
            canvas.drawPoints(shine, 0, highlights, paint)
            paint.color = Color.WHITE
            paint.strokeWidth = max(1f, density * .9f)
            canvas.drawPoints(shine, 0, highlights, paint)
        }
    }
}
