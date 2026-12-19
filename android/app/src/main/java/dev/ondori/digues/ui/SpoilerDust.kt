// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Shader
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalDensity
import kotlin.math.*
import kotlin.random.Random
import kotlinx.coroutines.*

internal val LocalSpoilers = staticCompositionLocalOf<SpoilerFrames?> { null }

internal class SpoilerFrames {
    var observers by mutableIntStateOf(0)
    var shader by mutableStateOf<BitmapShader?>(null)
}

@Composable
internal fun rememberSpoilers(active: Boolean, motion: Boolean): SpoilerFrames {
    val density = LocalDensity.current.density
    val viewport = viewportSize()
    val extent = min(viewport.width.value, viewport.height.value) / 2f
    val pixels = ceil(extent.coerceIn(80f, 150f) * density).toInt()
    val frames = remember(pixels, density) { SpoilerFrames() }
    val observed by remember(frames) { derivedStateOf { frames.observers > 0 } }
    LaunchedEffect(frames, observed, active, motion) {
        if (!observed || !active) return@LaunchedEffect
        val tile = withContext(Dispatchers.Default) { DustTile(pixels, density) }
        do {
            val now = withFrameMillis { it }
            val shader = withContext(Dispatchers.Default) { tile.update(now) }
            ensureActive()
            frames.shader = shader
            if (motion) delay(1000L / 30 - 2)
        } while (motion && isActive)
    }
    return frames
}

private class DustTile(private val size: Int, private val density: Float) {
    private fun dp(value: Float) = ceil(value * density).toInt()
    private val buffers = Array(3) { Bitmap.createBitmap(size, size, Bitmap.Config.ALPHA_8) }
    private val shaders = buffers.map { BitmapShader(it, Shader.TileMode.REPEAT, Shader.TileMode.REPEAT) }
    private val canvas = buffers.map { Canvas(it) }
    private var cursor = 0
    private var previous = 0L
    private val step = size / 10
    private val particles = (60 * (size.toFloat() / dp(200f))).toInt().coerceAtLeast(1)
    private val levels = floatArrayOf(.3f, .6f, 1f)
    private val counts = IntArray(levels.size)
    private val points = Array(levels.size) { FloatArray(particles * 100 * 8) }
    private val brushes = Array(levels.size) { i ->
        Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            color = Color.WHITE
            alpha = (255 * levels[i]).toInt()
            strokeCap = Paint.Cap.ROUND
            strokeWidth = dp(if (i == 0) 1.4f else 1.2f).toFloat()
        }
    }
    private val random = Random(System.nanoTime())
    private val angles = FloatArray(14)
    private val dust = Array(particles * 100) { Particle() }

    private class Particle {
        var x = 0f
        var y = 0f
        var velocityX = 0f
        var velocityY = 0f
        var remaining = 0
        var alpha = 0
    }

    private fun emit(level: Int, x: Float, y: Float) {
        val n = counts[level]
        points[level][n] = x
        points[level][n + 1] = y
        counts[level] = n + 2
    }

    fun update(time: Long): BitmapShader {
        val dt = (time - previous).coerceIn(0, 34).toInt()
        previous = time
        counts.fill(0)
        val height = step + 2 * dp(5f)
        val width = step + dp(3f)
        val padding = dp(2.5f)
        val start = dp(5f)
        for (tile in 0 until 100) {
            val left = (tile / 10) * step
            val top = (tile % 10) * step - start
            var born = 0
            for (i in 0 until particles) {
                val p = dust[tile * particles + i]
                p.remaining -= dt
                if (p.remaining <= 0 || p.x < left || p.x > left + width ||
                    p.y < top + padding || p.y > top + height - padding) {
                    if (born < angles.size) angles[born] = random.nextFloat()
                    val value = angles[born++ % angles.size]
                    var attempts = 0
                    do {
                        p.x = left + random.nextFloat() * width
                        p.y = top + random.nextFloat() * height
                    } while ((p.y < top + padding || p.y > top + height - padding) && ++attempts < 4)
                    val angle = value * PI * 2 - PI
                    val speed = (4 + value * 6) / 500f
                    p.velocityX = cos(angle).toFloat() * speed
                    p.velocityY = sin(angle).toFloat() * speed
                    p.remaining = 1000 + random.nextInt(2000)
                    p.alpha = random.nextInt(levels.size)
                } else {
                    p.x += p.velocityX * dt
                    p.y += p.velocityY * dt
                }
                val half = brushes[p.alpha].strokeWidth * .5f
                emit(p.alpha, p.x, p.y)
                if (p.x < half) emit(p.alpha, p.x + size, p.y)
                else if (p.x > size - half) emit(p.alpha, p.x - size, p.y)
                if (p.y < half) emit(p.alpha, p.x, p.y + size)
                else if (p.y > size - half) emit(p.alpha, p.x, p.y - size)
            }
        }
        cursor = (cursor + 1) % buffers.size
        buffers[cursor].eraseColor(Color.TRANSPARENT)
        for (i in levels.indices) canvas[cursor].drawPoints(points[i], 0, counts[i], brushes[i])
        return shaders[cursor]
    }
}
