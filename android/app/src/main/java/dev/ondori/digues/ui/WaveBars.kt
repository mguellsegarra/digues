// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */

package dev.ondori.digues.ui

import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.asAndroidPath
import androidx.compose.ui.graphics.drawscope.clipRect
import kotlin.math.ceil
import kotlin.math.roundToInt

internal object WaveBars {
    fun calculateHeights(peaks: List<Float>, count: Int): FloatArray {
        val heights = FloatArray(count)
        if (peaks.isEmpty() || count == 0) return heights
        val samplesPerBar = peaks.size.toFloat() / count
        var counter = 0f
        var next = 0
        var bar = 0
        while (next < peaks.size && bar < count) {
            val current = next
            val sample = peaks[current].takeIf { it.isFinite() }?.coerceIn(0f, 1f) ?: 0f
            val height = 7 * (sample * 31).roundToInt() / 31f
            do {
                heights[bar++] = height
                counter += samplesPerBar
                next = counter.toInt()
            } while (next == current && bar < count)
        }
        return heights
    }

    fun path(path: Path, heights: FloatArray, density: Float, height: Int, appear: Float, total: Float) {
        val stroke = 2f * density
        val origin = (height - ceil(14f * density).toInt()) / 2 + ceil(7f * density)
        val native = path.asAndroidPath()
        native.rewind()
        for (i in heights.indices) {
            val fraction = (appear * total - i).coerceIn(0f, 1f)
            val h = density * heights[i] * fraction - density * (1f - fraction)
            val x = i * (3f * density) + density
            native.addRoundRect(x - density, origin + (-h - density), x + density, origin + (h + density),
                stroke, stroke, android.graphics.Path.Direction.CW)
        }
    }
}

internal fun Modifier.waveBars(peaks: List<Float>, progress: () -> Float, tint: Color, track: Color, appear: () -> Float) =
    drawWithCache {
        val count = size.width / (3f * density)
        val heights = WaveBars.calculateHeights(peaks, count.toInt())
        val path = Path()
        var last = -1f
        onDrawBehind {
            val fraction = appear()
            if (last != fraction) {
                WaveBars.path(path, heights, density, size.height.roundToInt(), fraction, count)
                last = fraction
            }
            drawPath(path, track)
            val edge = progress().coerceIn(0f, 1f) * (size.width + 2f * density)
            if (edge > 0) clipRect(right = edge) { drawPath(path, tint) }
        }
    }
