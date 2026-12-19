// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.graphics.Bitmap
import android.util.LruCache
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.unit.IntSize
import dev.ondori.digues.ChatController
import dev.ondori.digues.domain.WallpaperMesh
import dev.ondori.digues.domain.WallpaperMesh.FRAMES
import dev.ondori.digues.domain.WallpaperMesh.HEIGHT
import dev.ondori.digues.domain.WallpaperMesh.WIDTH
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.filterNotNull
import kotlin.math.roundToInt

private data class MeshKey(val account: Long, val colors: List<Int>, val phase: Int = 0, val frame: Int = FRAMES)
private val cache = LruCache<MeshKey, WallpaperSample>(256)

private suspend fun MeshKey.load(): WallpaperSample = cache[this] ?: withContext(Dispatchers.Default) {
    val pixels = WallpaperMesh.render(colors, phase, frame.toFloat() / FRAMES)
    val map = Bitmap.createBitmap(pixels, WIDTH, HEIGHT, Bitmap.Config.ARGB_8888)
    map.setHasAlpha(false)
    map.prepareToDraw()
    WallpaperSample(map, pixels).also { cache.put(this@load, it) }
}

internal suspend fun warmMesh(account: Long, colors: List<Int>) {
    if (colors.size in 2..4) MeshKey(account, colors).load()
}

internal class MotionWallpaper(private val account: Long, private val colors: List<Int>) {
    private val first = MeshKey(account, colors)
    private var still by mutableStateOf(cache[first])
    private var frames by mutableStateOf<List<WallpaperSample>?>(null)
    private val progress = Animatable(1f)
    private var phase = 0

    suspend fun show(chat: ChatController?) = coroutineScope {
        if (colors.size !in 2..4) return@coroutineScope
        if (still == null) still = first.load()
        if (chat == null) return@coroutineScope
        var position: Job? = null
        snapshotFlow { chat.lastSent }.drop(1).filterNotNull().collect {
            if (chat.store.power.reduceMotion || position?.isActive == true) return@collect
            position = launch {
                val next = (phase + 7) and 7
                val images = List(FRAMES + 1) { frame ->
                    if (frame == 0) requireNotNull(still) else MeshKey(account, colors, next, frame).load()
                }
                progress.snapTo(0f)
                frames = images
                try {
                    progress.animateTo(1f, tween(500, easing = WallpaperEase))
                    phase = next
                    still = images.last()
                } finally {
                    frames = null
                }
            }
        }
    }

    val settled: WallpaperSample? get() = still

    fun frame(): WallpaperSample? {
        val sequence = frames ?: return still
        return sequence[(progress.value * FRAMES).roundToInt().coerceIn(0, FRAMES)]
    }

    fun paint(canvas: DrawScope) = with(canvas) {
        val dst = IntSize(size.width.roundToInt(), size.height.roundToInt())
        val sequence = frames
        if (sequence == null) {
            still?.image?.let { drawImage(it, dstSize = dst) }
        } else {
            val p = (progress.value * FRAMES).coerceIn(0f, FRAMES.toFloat())
            val before = p.toInt()
            drawImage(requireNotNull(sequence[before].image), dstSize = dst)
            if (before < FRAMES) drawImage(requireNotNull(sequence[before + 1].image), dstSize = dst, alpha = p - before)
        }
    }
}
