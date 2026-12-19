// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import androidx.core.graphics.ColorUtils
import kotlin.math.*

/** Per-bar particles use a fixed pool. Six opacity buckets keep the draw call count independent of track length. */
internal class VoiceDust(private val density: Float, count: Int, accent: Int, dark: Boolean) {
    private val buckets = 6
    private val perBar = 18
    private val stride = 10
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        strokeCap = Paint.Cap.ROUND
        strokeWidth = if (dark) dp(1.7f) * .8f else dp(1f)
    }
    private val points = Array(buckets) { FloatArray(count * perBar * 2) }
    private val used = IntArray(buckets)
    private val palette = run {
        val tones = voiceTones(accent, dark)
        IntArray(buckets) { i ->
            val rgb = tones[when {
                dark -> i
                i >= buckets - 2 -> 6
                i % 2 == 0 -> 1
                else -> 3
            }]
            ColorUtils.setAlphaComponent(rgb, (Color.alpha(rgb) * ((i + .5f) / buckets * .6f * 1.6f)).toInt().coerceIn(0, 255))
        }
    }
    private val p = FloatArray(count * perBar * stride)
    private val random = VoiceRandom(0x2545F491)

    init {
        repeat(count, ::start)
    }

    private fun dp(value: Float) = ceil(density * value)

    fun start(bar: Int) {
        for (i in 0 until perBar) {
            val a = (bar * perBar + i) * stride
            p[a + 9] = random() - .5f
            p[a + 5] = 0f
            p[a + 4] = 1f
            p[a + 6] = Float.NaN
        }
    }

    private fun spawn(a: Int, distance: Float, h: Float, width: Float) {
        val first = p[a + 6].isNaN()
        p[a + 6] = (random() - .5f) * (width + dp(1f) + distance * dp(10f))
        p[a + 7] = (random() - .5f) * h * (1f + .6f * distance)
        p[a] = if (first) (random() - .5f) * width else p[a + 6] + (random() - .5f) * dp(2f)
        p[a + 1] = if (first) p[a + 9] * h else p[a + 7] + (random() - .5f) * dp(2f)
        p[a + 2] = (random() - .5f) * dp(6f)
        p[a + 3] = (random() - .5f) * dp(6f)
        p[a + 5] = .7f + random() * 1.3f
        p[a + 4] = if (first) random() * p[a + 5] * .5f else 0f
        p[a + 8] = (.2f + random() * .45f) * (1f - .35f * distance)
    }

    fun step(bar: Int, x: Float, cy: Float, level: Float, h: Float, width: Float, dist: Float, limit: Float,
             elapsed: Float, damping: Float, visible: Boolean) {
        val d = (dist / dp(52f)).coerceIn(0f, 1f)
        val active = (5f + level * 13f * (1f - .35f * d)).roundToInt().coerceIn(3, perBar)
        val speed = dp(9f)
        val force = dp(70f)
        for (i in 0 until active) {
            val a = (bar * perBar + i) * stride
            p[a + 4] += elapsed
            if (p[a + 4] >= p[a + 5]) spawn(a, d, h, width)
            p[a + 2] += ((random() - .5f) * force + (p[a + 6] - p[a]) * 3.2f) * elapsed
            p[a + 3] += ((random() - .5f) * force + (p[a + 7] - p[a + 1]) * 3.2f) * elapsed
            p[a + 2] = (p[a + 2] * damping).coerceIn(-speed, speed)
            p[a + 3] = (p[a + 3] * damping).coerceIn(-speed, speed)
            p[a] += p[a + 2] * elapsed
            p[a + 1] = (p[a + 1] + p[a + 3] * elapsed).coerceIn(-limit, limit)
            if (!visible) continue
            val alpha = p[a + 8] * sin(PI * (p[a + 4] / p[a + 5]).coerceIn(0f, 1f)).toFloat()
            if (alpha < .02f) continue
            val bucket = min(buckets - 1, (alpha * buckets / .6f).toInt())
            val slot = used[bucket]
            points[bucket][slot] = x + ((x + p[a]) - x)
            val home = cy + p[a + 9] * h
            points[bucket][slot + 1] = home + ((cy + p[a + 1]) - home)
            used[bucket] += 2
        }
    }

    fun draw(canvas: Canvas) {
        for (i in used.indices) {
            if (used[i] == 0) continue
            paint.color = palette[i]
            canvas.drawPoints(points[i], 0, used[i], paint)
            used[i] = 0
        }
    }
}
