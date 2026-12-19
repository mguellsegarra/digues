// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import androidx.compose.animation.core.*
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material.icons.outlined.Subtitles
import androidx.compose.material3.Icon
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import androidx.interpolator.view.animation.FastOutSlowInInterpolator
import dev.ondori.digues.R
import kotlin.math.*

@Composable
internal fun TranscribeButton(open: Boolean, busy: Boolean, tint: Color, modifier: Modifier, toggle: () -> Unit) {
    val store = LocalStore.current
    val animate = !store.power.reduceMotion && store.foreground && LocalAnimateMedia.current
    val label = s(when {
        busy -> R.string.d_transcribing
        open -> R.string.d_hide_transcription
        else -> R.string.d_transcribe_voice_message
    })
    var previous by remember { mutableStateOf(open) }
    val expand = remember(open, animate) { if (previous != open && animate) open else true }
    val target = remember(open, animate) { Animatable(if (open && (!animate || previous == open)) 1f else 0f) }
    val clip = TabIcon.clip(if (expand) R.raw.transcribe_out else R.raw.transcribe_in)
    LaunchedEffect(open, animate, clip) {
        val changed = previous != open
        previous = open
        if (clip != null && changed && animate) {
            target.snapTo(0f)
            target.animateTo(1f, tween(clip.duration.roundToInt(), easing = LinearEasing))
        } else target.snapTo(if (open == expand) 1f else 0f)
    }
    val loading by animateFloatAsState(if (busy) 1f else 0f,
        if (animate) tween(250, easing = EaseOut) else snap(), label = "transcribing")
    val time = if ((busy || loading > 0) && animate) rememberInfiniteTransition(label = "transcribing")
        .animateFloat(0f, 5400f, infiniteRepeatable(tween(7200, easing = LinearEasing)), label = "edge") else null
    Box(modifier.size(30.dp, 24.dp).drawWithCache {
        val border = TranscribeBorder(size.width, size.height, ceil(8.dp.toPx()))
        val stroke = Stroke(ceil(1.5.dp.toPx()), cap = StrokeCap.Round)
        onDrawBehind {
            drawRoundRect(tint.copy(alpha = tint.alpha * .156f), cornerRadius = CornerRadius(border.radius))
            if (loading > 0f) drawPath(border.trace(time?.value ?: 0f, loading, busy), tint, style = stroke)
        }
    }.clickable(enabled = !busy, role = Role.Button, onClick = toggle).semantics {
        contentDescription = label
        if (busy) progressBarRangeInfo = ProgressBarRangeInfo.Indeterminate
    }, contentAlignment = Alignment.Center) {
        if (clip != null) TintedMotion(clip, tint, Modifier.requiredSize(26.dp)) { target.value }
        else Icon(if (open) Icons.Outlined.KeyboardArrowUp else Icons.Outlined.Subtitles, null, Modifier.size(19.dp), tint)
    }
}

private class TranscribeBorder(private val w: Float, private val h: Float, val radius: Float) {
    private val a = Math.toDegrees(atan(((w / 2f - radius) / (h / 2f)).toDouble())).toFloat()
    private val b = Math.toDegrees(atan(((w / 2f) / (h / 2f - radius)).toDouble())).toFloat()
    private val path = Path()
    private val ease = FastOutSlowInInterpolator()
    private val d = radius * 2f
    private val corners = arrayOf(Rect(w - d, 0f, w, d), Rect(w - d, h - d, w, h),
        Rect(0f, h - d, d, h), Rect(0f, 0f, d, d))

    fun trace(millis: Float, loading: Float, entering: Boolean): Path {
        val t = millis.toLong() % 5400L
        var end = 1520f * t / 5400f
        var start = end - 20f
        repeat(4) { i ->
            end += ease.getInterpolation((t - i * 1350) / 667f) * 250
            start += ease.getInterpolation((t - 667 - i * 1350) / 667f) * 250
        }
        val span = max(40f * loading, end - start)
        val from = ((start + if (entering) 0f else span * (1f - loading)) % 360 + 360) % 360
        val to = from + span * loading
        path.rewind()
        portion(from, to.coerceAtMost(360f))
        if (to > 360f) portion(0f, to - 360f)
        return path
    }

    private fun portion(from: Float, to: Float) {
        fun line(l: Float, r: Float, x: Float, y: Float, x2: Float, y2: Float) {
            if (r <= from || l >= to) return
            val begin = ((from - l) / (r - l)).coerceAtLeast(0f)
            val end = ((to - l) / (r - l)).coerceAtMost(1f)
            path.moveTo(x + begin * (x2 - x), y + begin * (y2 - y))
            path.lineTo(x + end * (x2 - x), y + end * (y2 - y))
        }
        fun arc(l: Float, r: Float, index: Int) {
            if (r <= from || l >= to) return
            val begin = ((from - l) / (r - l)).coerceAtLeast(0f)
            val end = ((to - l) / (r - l)).coerceAtMost(1f)
            path.arcTo(corners[index], -90f + index * 90f + 90f * begin, 90f * (end - begin), true)
        }
        line(0f, a, w / 2f, 0f, w - radius, 0f)
        arc(a, b, 0)
        line(b, 180f - b, w, radius, w, h - radius)
        arc(180f - b, 180f - a, 1)
        line(180f - a, 180f + a, w - radius, h, radius, h)
        arc(180f + a, 180f + b, 2)
        line(180f + b, 360f - b, 0f, h - radius, 0f, radius)
        arc(360f - b, 360f - a, 3)
        line(360f - a, 360f, radius, 0f, w / 2f, 0f)
    }
}
