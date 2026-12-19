// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.domain

import kotlin.math.cos
import kotlin.math.sin
import kotlin.math.sqrt

internal object WallpaperMesh {
    const val WIDTH = 60
    const val HEIGHT = 80
    const val FRAMES = 3

    private val anchors = floatArrayOf(
        .80f, .10f, .60f, .20f, .35f, .25f, .25f, .60f,
        .20f, .90f, .40f, .80f, .65f, .75f, .75f, .40f
    )

    private val points = FloatArray(WIDTH * HEIGHT * 2).apply {
        for (y in 0 until HEIGHT) {
            val dy = y.toFloat() / HEIGHT - .5f
            for (x in 0 until WIDTH) {
                val dx = x.toFloat() / WIDTH - .5f
                val swirl = .35f * sqrt(dx * dx + dy * dy)
                val theta = swirl * swirl * .8f * 8f
                val sin = sin(theta)
                val cos = cos(theta)
                val index = (y * WIDTH + x) * 2
                this[index] = (.5f + dx * cos - dy * sin).coerceIn(0f, 1f)
                this[index + 1] = (.5f + dx * sin + dy * cos).coerceIn(0f, 1f)
            }
        }
    }

    private fun positions(phase: Int) = FloatArray(8).apply {
        for (i in 0..3) {
            val at = ((phase + i * 2) and 7) * 2
            this[i * 2] = anchors[at]
            this[i * 2 + 1] = 1f - anchors[at + 1]
        }
    }

    fun render(colors: List<Int>, phase: Int, progress: Float): IntArray {
        require(colors.size in 1..4 && phase in 0..7 && progress in 0f..1f)
        val stops = when (colors.size) {
            1, 2 -> intArrayOf(colors.first(), colors.first(), colors.last(), colors.last())
            else -> colors.toIntArray()
        }
        val from = positions(phase + 1)
        val to = positions(phase)
        for (i in from.indices) from[i] += (to[i] - from[i]) * progress
        val red = FloatArray(stops.size) { (stops[it] shr 16 and 255) / 255f }
        val green = FloatArray(stops.size) { (stops[it] shr 8 and 255) / 255f }
        val blue = FloatArray(stops.size) { (stops[it] and 255) / 255f }
        return IntArray(WIDTH * HEIGHT) { index ->
            val px = points[index * 2]
            val py = points[index * 2 + 1]
            var sum = 0f
            var r = 0f
            var g = 0f
            var b = 0f
            for (i in stops.indices) {
                val dx = px - from[i * 2]
                val dy = py - from[i * 2 + 1]
                val d = (.9f - sqrt(dx * dx + dy * dy)).coerceAtLeast(0f)
                val w = d * d * d * d
                sum += w
                r += red[i] * w
                g += green[i] * w
                b += blue[i] * w
            }
            argb(((r / sum * 255f).toInt() shl 16) or ((g / sum * 255f).toInt() shl 8) or (b / sum * 255f).toInt())
        }
    }
}
