// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import dev.ondori.digues.ChatController
import dev.ondori.digues.R
import dev.ondori.digues.domain.MessageGroup
import kotlin.math.*

@Composable
internal fun selectionOffset(visible: Boolean): State<Float>? {
    val progress = animateFloatAsState(if (visible) 1f else 0f,
        if (LocalStore.current.power.reduceMotion) snap() else tween(200, easing = tickEasing), label = "message selection")
    val present by remember { derivedStateOf { progress.value > 0f } }
    return progress.takeIf { visible || present }
}

internal fun Modifier.selectionShift(progress: State<Float>?, mine: Boolean) =
    if (progress == null || mine) this else graphicsLayer { translationX = ceil(progress.value * ceil(35.dp.toPx())) }

@Composable
internal fun BoxScope.MessageSelection(c: ChatController, group: MessageGroup, progress: State<Float>) {
    val checked = group.messages.all { it.id in c.selected }
    val enabled = c.selected.isNotEmpty()
    val album = group.messages.size > 1
    val summary = group.last.preview(c.bodies[group.last.id])
    val row = if (album) s(R.string.d_album_arg, summary) else summary
    val target = Modifier.toggleable(checked, enabled = enabled, role = Role.Checkbox,
        interactionSource = null, indication = null) {
        val ids = group.messages.map { it.id }
        c.selected = if (checked) c.selected - ids.toSet() else c.selected + ids
    }.semantics { contentDescription = row }
    Box(Modifier.matchParentSize().then(if (album) Modifier else target)) {
        Box(Modifier.align(Alignment.BottomStart).size(27.dp, 33.dp).graphicsLayer {
            translationX = -ceil(35.dp.toPx()) + ceil(progress.value * ceil(35.dp.toPx()))
        }.then(if (album) target else Modifier), contentAlignment = Alignment.Center) {
            MessageCheck(checked, Modifier)
        }
    }
}

@Composable
internal fun MessageCheck(checked: Boolean, modifier: Modifier) {
    val fill = accent
    val step = animateFloatAsState(if (checked) 1f else 0f,
        if (LocalStore.current.power.reduceMotion) snap() else tween(200, easing = tickEasing), label = "check mark")
    Canvas(modifier.size(21.dp)) {
        fun dp(value: Float) = ceil(value * density)
        val radius = size.minDimension / 2f
        val circle = min(1f, step.value * 2f)
        val check = max(0f, step.value * 2f - 1f)
        drawCircle(Color.Black.copy(.22f), radius)
        if (circle > 0f) drawCircle(fill, radius * circle)
        drawCircle(Color.White, radius, style = Stroke(dp(1.2f)))
        if (check > 0f) {
            val p = center + Offset(-dp(1.5f), dp(4f))
            val small = dp(4f) * check / sqrt(2f)
            val long = dp(9f) * check / sqrt(2f)
            drawLine(Color.White, p - Offset(small, small), p, dp(1.9f), StrokeCap.Round)
            drawLine(Color.White, p, p + Offset(long, -long), dp(1.9f), StrokeCap.Round)
        }
    }
}
