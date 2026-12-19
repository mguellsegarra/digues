// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.graphics.Paint
import android.graphics.Path
import androidx.compose.animation.core.*
import androidx.compose.foundation.layout.Spacer
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.semantics.*
import kotlinx.coroutines.delay
import kotlin.math.*

internal class SkipFeedback(val left: Boolean)

@Composable
internal fun SkipIndicator(feedback: SkipFeedback, modifier: Modifier, done: () -> Unit) {
    val reduce = LocalStore.current.power.reduceMotion
    val time = durationLabel(10)
    val progress = remember { Animatable(if (reduce) .5f else 0f) }
    val complete by rememberUpdatedState(done)
    LaunchedEffect(feedback) {
        if (reduce) delay(500) else progress.animateTo(1f, tween(800, easing = LinearEasing))
        complete()
    }
    Spacer(modifier.semantics {
        liveRegion = LiveRegionMode.Polite
        contentDescription = (if (feedback.left) "−" else "+") + time
    }.drawWithCache {
        val frames = SkipFrames(feedback.left, density, size.width.toInt(), size.height.toInt())
        onDrawBehind { frames.draw(drawContext.canvas.nativeCanvas, progress.value, time) }
    })
}

internal class SkipFrames(private val left: Boolean, private val density: Float, width: Int, height: Int) {
    private fun dp(n: Int) = ceil(n * density)
    private val sign = if (left) -1 else 1
    private val icon = dp(32).toInt()
    private val x = (width - icon) / 2 + sign * (width / 4) + dp(16)
    private val y = ((height - icon) / 2).toFloat()
    private val radius = max(width, height)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = android.graphics.Color.WHITE
        textSize = dp(12)
        textAlign = Paint.Align.CENTER
    }
    private val arrow = Path().apply {
        moveTo(dp(10), dp(7))
        lineTo(dp(26), dp(16))
        lineTo(dp(10), dp(25))
        close()
    }

    fun draw(canvas: android.graphics.Canvas, t: Float, time: String) {
        val visibility = min(1f, min(t, 1f - t) / .3f).coerceAtLeast(0f)
        paint.alpha = (80 * visibility).toInt()
        canvas.drawCircle(x + sign * (radius / 4), y + dp(16), (radius / 2).toFloat(), paint)
        paint.alpha = (255 * visibility).toInt()
        canvas.drawText(time, x + sign * icon, y + icon + dp(15), paint)
        val saved = canvas.save()
        canvas.translate(x, y)
        if (left) canvas.rotate(180f, 0f, (icon / 2).toFloat())
        repeat(3) { i ->
            val part = t - i * .2f
            val alpha = min(part, .6f - part) / .2f
            paint.alpha = (255 * alpha.coerceIn(0f, 1f)).toInt()
            canvas.drawPath(arrow, paint)
            canvas.translate(dp(18), 0f)
        }
        canvas.restoreToCount(saved)
    }
}
