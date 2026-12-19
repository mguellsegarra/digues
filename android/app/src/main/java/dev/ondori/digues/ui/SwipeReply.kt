// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */

package dev.ondori.digues.ui

import android.view.HapticFeedbackConstants
import androidx.compose.animation.core.Easing
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.input.pointer.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import kotlinx.coroutines.*
import kotlin.math.*

internal class ReplyDrag(density: Float, xdpi: Float, x: Float, y: Float) {
    private val slop = .4f / 2.54f * xdpi.takeIf { it.isFinite() && it > 0f }.let { it ?: 160f * density }
    private val limit = ceil(-80 * density).toInt()
    private val threshold = ceil(50 * density).toInt()
    private val reveal = ceil(20 * density).toInt()
    private val distance = ceil(30 * density)
    private var start = x.toInt()
    private val top = y.toInt()

    var offset = 0
        private set
    var started = false
        private set
    val ready get() = -offset >= threshold
    val visible get() = -offset >= reveal
    val progress get() = ((-offset - reveal) / distance).coerceIn(0f, 1f)

    fun move(x: Float, y: Float) {
        val dx = (x - start).toInt().coerceIn(limit, 0)
        if (started) {
            offset = dx
        } else if (dx <= -slop && -dx / 3 > abs(y.toInt() - top)) {
            started = true
            start = x.toInt()
        }
    }
}

private val replyReturn = Easing { t -> 1f - (1f - t) * (1f - t) }

private class ReplyMotion(private val scope: CoroutineScope, private val reduced: Boolean) {
    var offset by mutableFloatStateOf(0f)
    var progress by mutableFloatStateOf(0f)
    var icon by mutableFloatStateOf(0f)
    var fill by mutableFloatStateOf(0f)
    var ring by mutableFloatStateOf(0f)
    var overshot by mutableStateOf(false)
    private var visible = false
    private var charged = false
    private var visibility: Job? = null
    private var fillAnimation: Job? = null

    private fun show(next: Boolean) {
        if (visible == next) return
        visible = next
        visibility?.cancel()
        val target = if (next) 1f else 0f
        visibility = scope.launch {
            if (reduced) icon = target else animate(icon, target, animationSpec = spring(1f, 1500f, .000375f)) { value, _ ->
                icon = value.coerceIn(0f, 1f)
            }
            if (!next) {
                fillAnimation?.cancel()
                charged = false
                overshot = false
                fill = 0f
                ring = 0f
            }
        }
    }

    fun follow(drag: ReplyDrag) {
        offset = drag.offset.toFloat()
        show(drag.visible)
        if (!charged && drag.ready) {
            charged = true
            if (reduced) fill = 1f else fillAnimation = scope.launch {
                launch {
                    animate(0f, 1f, animationSpec = spring(.5f, 400f, .000375f)) { value, _ ->
                        fill = value
                        if (value > 1f) overshot = true
                    }
                }
                animate(0f, 1f, animationSpec = spring(1f, 200f, .000375f)) { value, _ -> ring = value }
            }
        }
        progress = if (charged) 1f else drag.progress
    }

    suspend fun release(reveal: Float) {
        if (!reduced && offset != 0f) {
            animate(offset, 0f, animationSpec = tween(180, easing = replyReturn)) { value, _ ->
                offset = value
                if (-value < reveal) show(false)
            }
        }
        offset = 0f
        show(false)
        visibility?.join()
    }
}

private val replyArrow = Path().apply {
    moveTo(-23f, -3f)
    lineTo(-5f, -20f)
    cubicTo(-3f, -22f, -1f, -21f, -1f, -18f)
    lineTo(-1f, -10f)
    cubicTo(14f, -9f, 23f, 0f, 24f, 17f)
    cubicTo(24f, 19f, 22f, 20f, 21f, 18f)
    cubicTo(16f, 11f, 9f, 8f, -1f, 8f)
    lineTo(-1f, 17f)
    cubicTo(-1f, 20f, -3f, 21f, -5f, 19f)
    lineTo(-23f, 1f)
    quadraticTo(-25f, -1f, -23f, -3f)
    close()
}

private fun DrawScope.drawReply(m: ReplyMotion, outgoing: Boolean, background: Color) {
    val opacity = m.icon
    if (opacity <= 0f) return
    val x = size.width + m.offset * if (outgoing) .5f else 1f
    val y = center.y
    val scale = if (m.overshot) m.fill else opacity
    val base = ceil(16f * density)
    val radius = base * scale
    val hole = if (m.overshot) 0f else base * (1f - m.fill)
    val line = ceil(2f * density)
    translate(x, y) {
        val edge = radius - line / 2
        if (m.fill == 0f && edge > 0f) {
            drawArc(background, -90f, 360f * m.progress, false, Offset(-edge, -edge),
                Size(edge * 2, edge * 2), alpha = opacity, style = Stroke(line, cap = StrokeCap.Round))
        }
        drawCircle(background, radius, Offset.Zero, alpha = opacity * .6f * m.progress)
        if (hole < radius) {
            drawCircle(background, (radius + hole) / 2, Offset.Zero, alpha = opacity * .4f,
                style = Stroke(radius - hole))
        }
        if (m.ring > 0f && m.ring < 1f) {
            val width = (1f - m.ring) * line
            drawCircle(background, base * (1f + m.ring) - width, Offset.Zero, alpha = opacity, style = Stroke(width))
        }
        scale(density * scale / 3f, pivot = Offset.Zero) { drawPath(replyArrow, Color.White, alpha = opacity) }
    }
}

@Composable
internal fun Modifier.swipeReply(enabled: Boolean, outgoing: Boolean, reduced: Boolean, onReply: () -> Unit): Modifier {
    if (!enabled) return this
    val view = LocalView.current
    val density = LocalDensity.current.density
    val xdpi = view.resources.displayMetrics.xdpi
    val background = if (dark) colors.surface.copy(.78f) else Color(0xBC344D30)
    val latest by rememberUpdatedState(onReply)
    var motion by remember(view, density, xdpi, reduced) { mutableStateOf<ReplyMotion?>(null) }
    return pointerInput(view, density, xdpi, reduced) {
        coroutineScope {
            val gestures = this
            var animation: CompletableJob? = null
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false)
                val drag = ReplyDrag(density, xdpi, down.position.x, down.position.y)
                var current: ReplyMotion? = null
                var reply = false
                do {
                    val event = awaitPointerEvent()
                    val move = event.changes.singleOrNull { it.id == down.id } ?: break
                    if (event.changes.size > 1 || move.isConsumed) break
                    if (!move.pressed) {
                        if (current != null) move.consume()
                        reply = drag.ready && move.changedToUpIgnoreConsumed()
                        break
                    }
                    val ready = drag.ready
                    drag.move(move.position.x, move.position.y)
                    if (drag.started) {
                        if (current == null) {
                            animation?.cancel()
                            val job = Job(gestures.coroutineContext.job)
                            animation = job
                            current = ReplyMotion(CoroutineScope(gestures.coroutineContext + job), reduced)
                            motion = current
                        }
                        move.consume()
                        if (drag.ready && !ready) view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                        current.follow(drag)
                    } else if (awaitPointerEvent(PointerEventPass.Final).changes.any { it.isConsumed }) break
                } while (true)
                current?.let { active ->
                    val job = animation
                    gestures.launch {
                        active.release(ceil(20f * density))
                        if (active === motion) motion = null
                        job?.complete()
                    }
                }
                if (reply) latest()
            }
        }
    }.drawWithCache {
        onDrawWithContent {
            val active = motion
            if (active == null) drawContent() else {
                translate(left = active.offset) { this@onDrawWithContent.drawContent() }
                drawReply(active, outgoing, background)
            }
        }
    }
}
