// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 6.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2020.
 */

package dev.ondori.digues.ui

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import kotlin.math.ceil

internal class PlaybackContours {
    private val path = Path()
    private val shape = FloatArray(frames.first().size)

    fun at(time: Float, density: Float): Path {
        val t = time.coerceIn(times.first(), times.last())
        val i = times.indexOfFirst { it >= t }.coerceAtLeast(1)
        val f = (t - times[i - 1]) / (times[i] - times[i - 1])
        val first = normalized[i - 1]
        val last = normalized[i]
        for (j in shape.indices) {
            shape[j] = density * if (f == 1f) last[j] else first[j] + (last[j] - first[j]) * f
        }
        path.rewind()
        path.moveTo(shape[0], shape[1])
        var k = 2
        while (k < shape.size) {
            if (k == 20 || k == 28) {
                path.lineTo(shape[k], shape[k + 1])
                k += 2
            } else {
                path.cubicTo(shape[k], shape[k + 1], shape[k + 2], shape[k + 3], shape[k + 4], shape[k + 5])
                k += 6
            }
        }
        path.close()
        return path
    }
}

internal class RecordedPlayIcon(private val density: Float) {
    private fun dp(value: Int) = ceil(density * value)
    private val size = dp(12)
    private val contours = PlaybackContours()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }

    fun draw(canvas: Canvas, progress: Float, alpha: Int) {
        val ms = progress * 500f
        val rotation = when {
            ms < 100f -> -5 * EaseBoth.transform(ms / 100f)
            ms < 484f -> -5f + 95f * EaseBoth.transform((ms - 100f) / 384f)
            else -> 90f
        }
        val path = contours.at(ms, density)
        paint.alpha = alpha
        canvas.save()
        canvas.translate((size.toInt() / 2) + dp(1) * (1f - progress), 0f)
        canvas.scale(1.45f * size / dp(28), 1.5f * size / dp(28))
        canvas.rotate(rotation)
        canvas.drawPath(path, paint)
        canvas.scale(1f, -1f)
        canvas.drawPath(path, paint)
        canvas.restore()
    }
}

private val times = floatArrayOf(166f, 200f, 217f, 234f, 267f, 300f, 383f)
private val frames = arrayOf(
    floatArrayOf(
        34.141f, 16.042f,
        37.384f, 17.921f, 40.886f, 20.001f, 44.211f, 21.965f,
        46.139f, 23.104f, 49.285f, 24.729f, 49.586f, 25.917f,
        50.289f, 28.687f, 48.484f, 30f, 46.274f, 30f,
        6f, 30.021f,
        3.79f, 30.021f, 2.075f, 30.023f, 2f, 26.021f,
        2.009f, 3.417f,
        2.009f, 0.417f, 5.326f, -0.58f, 7.068f, 0.417f,
        10.545f, 2.406f, 25.024f, 10.761f, 34.141f, 16.042f,
    ),
    floatArrayOf(
        37.843f, 17.769f,
        41.143f, 19.508f, 44.131f, 21.164f, 47.429f, 23.117f,
        48.542f, 23.775f, 49.623f, 24.561f, 49.761f, 25.993f,
        50.074f, 28.708f, 48.557f, 30f, 46.347f, 30f,
        6f, 30.012f,
        3.79f, 30.012f, 2f, 28.222f, 2f, 26.012f,
        2.009f, 4.609f,
        2.009f, 1.626f, 5.276f, 0.664f, 7.074f, 1.541f,
        10.608f, 3.309f, 28.488f, 12.842f, 37.843f, 17.769f,
    ),
    floatArrayOf(
        40.644f, 18.756f,
        43.986f, 20.389f, 49.867f, 23.108f, 49.884f, 25.534f,
        49.897f, 27.154f, 49.88f, 24.441f, 49.894f, 26.059f,
        49.911f, 28.733f, 48.6f, 30f, 46.39f, 30f,
        6f, 30.013f,
        3.79f, 30.013f, 2f, 28.223f, 2f, 26.013f,
        2.008f, 5.52f,
        2.008f, 2.55f, 5.237f, 1.614f, 7.079f, 2.401f,
        10.656f, 4f, 31.106f, 14.097f, 40.644f, 18.756f,
    ),
    floatArrayOf(
        43.782f, 19.218f,
        47.117f, 20.675f, 50.075f, 21.538f, 50.041f, 24.796f,
        50.022f, 26.606f, 50.038f, 24.309f, 50.039f, 26.104f,
        50.038f, 28.736f, 48.663f, 30f, 46.453f, 30f,
        6f, 29.986f,
        3.79f, 29.986f, 2f, 28.196f, 2f, 25.986f,
        2.008f, 6.491f,
        2.008f, 3.535f, 5.196f, 2.627f, 7.085f, 3.316f,
        10.708f, 4.731f, 33.992f, 14.944f, 43.782f, 19.218f,
    ),
    floatArrayOf(
        47.421f, 16.941f,
        50.544f, 18.191f, 50.783f, 19.91f, 50.769f, 22.706f,
        50.761f, 24.484f, 50.76f, 23.953f, 50.79f, 26.073f,
        50.814f, 27.835f, 49.334f, 30f, 47.124f, 30f,
        5f, 30.01f,
        2.79f, 30.01f, 1f, 28.22f, 1f, 26.01f,
        1.001f, 10.823f,
        1.001f, 8.218f, 3.532f, 6.895f, 5.572f, 7.26f,
        7.493f, 8.01f, 47.421f, 16.941f, 47.421f, 16.941f,
    ),
    floatArrayOf(
        47.641f, 17.125f,
        50.641f, 18.207f, 51.09f, 19.935f, 51.078f, 22.653f,
        51.07f, 24.191f, 51.062f, 21.23f, 51.088f, 23.063f,
        51.109f, 24.886f, 49.587f, 27f, 47.377f, 27f,
        5f, 27.009f,
        2.79f, 27.009f, 1f, 25.219f, 1f, 23.009f,
        0.983f, 11.459f,
        0.983f, 8.908f, 3.414f, 7.522f, 5.476f, 7.838f,
        7.138f, 8.486f, 47.641f, 17.125f, 47.641f, 17.125f,
    ),
    floatArrayOf(
        48f, 7f,
        50.21f, 7f, 52f, 8.79f, 52f, 11f,
        52f, 19f, 52f, 19f, 52f, 19f,
        52f, 21.21f, 50.21f, 23f, 48f, 23f,
        4f, 23f,
        1.79f, 23f, 0f, 21.21f, 0f, 19f,
        0f, 11f,
        0f, 8.79f, 1.79f, 7f, 4f, 7f,
        48f, 7f, 48f, 7f, 48f, 7f,
    ),
)
private val normalized = Array(frames.size) { i ->
    FloatArray(frames[i].size) { j -> (frames[i][j] - if (j % 2 == 0) 26f else 28f) * .293f }
}
