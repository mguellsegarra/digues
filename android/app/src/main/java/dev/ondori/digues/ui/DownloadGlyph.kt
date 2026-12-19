// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import dev.ondori.digues.R
import dev.ondori.digues.core.ChatMessage
import kotlin.math.ceil

@Composable
internal fun ChatMessage.downloadLabel() = s(when {
    downloading -> R.string.d_downloading
    downloadState == "Failure" -> R.string.d_retry
    viewType == "Voice" -> R.string.d_download_voice_message
    else -> R.string.d_download
})

@Composable
internal fun DownloadGlyph(message: ChatMessage, background: Color, modifier: Modifier) {
    val store = LocalStore.current
    val progress = message.downloading
    val animate = !store.power.reduceMotion && store.foreground && LocalAnimateMedia.current
    val label = message.downloadLabel()
    val stage by animateFloatAsState(if (progress) 1f else 0f, if (!animate) snap() else
        tween(if (progress) 400 else 220, easing = LinearEasing), label = "download")
    val rotation = if (progress && animate) {
        rememberInfiniteTransition(label = "download").animateFloat(0f, 360f,
            infiniteRepeatable(tween(2500, easing = LinearEasing)), label = "angle")
    } else null
    Canvas(modifier.background(background, CircleShape).semantics {
        contentDescription = label
        if (progress) progressBarRangeInfo = ProgressBarRangeInfo.Indeterminate
    }) {
        val scale = size.minDimension / ceil(48.dp.toPx())
        val stroke = ceil(if (scale < .7f) 2.dp.toPx() else 3.dp.toPx())
        val cx = center.x
        val cy = center.y
        val t = stage
        val tip = cy + ceil(12.dp.toPx()) * scale
        val stem = cy + ceil(1.dp.toPx()) * scale
        if (t <= .5f) {
            val p = t / .5f
            val h = ceil(9.dp.toPx()) * scale
            val x = ceil(8.dp.toPx()) * scale * (1f - p)
            val top = cy - h + (stem - cy + h) * p
            val bottom = cy + h + (tip - cy - h) * p
            val end = Offset(cx, bottom)
            drawLine(Color.White, Offset(cx, top), end, stroke, StrokeCap.Round)
            drawLine(Color.White, Offset(cx - x, bottom - x), end, stroke, StrokeCap.Round)
            drawLine(Color.White, Offset(cx + x, bottom - x), end, stroke, StrokeCap.Round)
        } else {
            val shrink = ((t - .5f) / .2f).coerceAtMost(1f)
            val appear = ((t - .7f) / .3f).coerceIn(0f, 1f)
            val pen = Stroke(stroke, cap = StrokeCap.Round)
            if (t < 1f) {
                val d = ceil(13.dp.toPx()) * scale * scale
                val start = 100f * appear
                val alpha = 1f - appear
                drawArc(Color.White, start, 104f * (t - .5f) / .5f - start, false,
                    Offset(cx - d, tip - d / 2f), Size(d, d), alpha = alpha, style = pen)
                if (shrink < 1f) drawLine(Color.White, Offset(cx, stem + (tip - stem) * shrink),
                    Offset(cx, tip), stroke, StrokeCap.Round)
            }
            // The core reports no byte count in flight and has no cancel operation.
            val inset = ceil(4.dp.toPx())
            val origin = Offset(inset, inset)
            val box = Size(size.width - 2f * inset, size.height - 2f * inset)
            drawArc(Color.White, 0f, 360f, false, origin, box, alpha = .15f * appear, style = pen)
            drawArc(Color.White, 112f + (rotation?.value ?: 0f), 104f, false, origin, box, alpha = appear, style = pen)
        }
    }
}
