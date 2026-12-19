// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import androidx.compose.animation.core.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asAndroidPath
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.*
import dev.ondori.digues.R
import kotlin.math.hypot

internal const val spoilerTag = "digues-spoiler"

private class Concealment(hidden: Boolean) {
    val progress = Animatable(if (hidden) 0f else 1f)
    var touch = Offset.Unspecified
    private var size = Size.Zero
    val radius get() = hypot(size.width, size.height)
    private val mask = Path()
    private val circle = Path()
    private val remaining = Path()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private var brushColor = Color.Unspecified

    fun prepare(layout: TextLayoutResult, ranges: List<AnnotatedString.Range<String>>) {
        size = Size(layout.size.width.toFloat(), layout.size.height.toFloat())
        mask.rewind()
        for (range in ranges) if (range.start < range.end) {
            mask.addPath(layout.getPathForRange(range.start, range.end).asAndroidPath())
        }
    }

    fun ContentDrawScope.render(tint: Color, frames: SpoilerFrames?, hidden: Boolean) {
        val t = if (hidden) 0f else progress.value
        if (t >= 1f) return drawContent()
        if (mask.isEmpty) return
        val path = if (t <= 0f) mask else {
            circle.rewind()
            val origin = if (touch == Offset.Unspecified) center else touch
            circle.addCircle(origin.x, origin.y, radius * t, Path.Direction.CW)
            if (remaining.op(mask, circle, Path.Op.DIFFERENCE)) remaining else mask
        }
        val canvas = drawContext.canvas.nativeCanvas
        val checkpoint = canvas.save()
        canvas.clipOutPath(path)
        drawContent()
        canvas.restoreToCount(checkpoint)
        val texture = frames?.shader
        if (tint != brushColor) {
            brushColor = tint
            paint.color = tint.toArgb()
            paint.colorFilter = PorterDuffColorFilter(tint.toArgb(), PorterDuff.Mode.SRC_IN)
        }
        paint.shader = texture
        paint.alpha = ((if (texture == null) 96 else 255) * (1f - t)).toInt().coerceIn(0, 255)
        canvas.drawPath(path, paint)
    }
}

@Composable
internal fun SpoilerText(
    value: AnnotatedString, style: TextStyle, color: Color, modifier: Modifier = Modifier,
    onLayout: (TextLayoutResult) -> Unit = {}
) {
    val spans = remember(value) { value.getStringAnnotations(spoilerTag, 0, value.length) }
    if (spans.isEmpty()) {
        Text(value, modifier, style = style, color = color, onTextLayout = onLayout)
        return
    }
    val hidden = spans.first().item == "hidden"
    val state = remember(value.text) { Concealment(hidden) }
    val motion = !LocalStore.current.power.reduceMotion
    val frames = LocalSpoilers.current
    if (hidden && frames != null) DisposableEffect(frames) {
        frames.observers++
        onDispose { frames.observers-- }
    }
    LaunchedEffect(hidden, motion, state) {
        if (hidden) state.progress.snapTo(0f)
        else if (motion) state.progress.animateTo(1f, tween((state.radius * .3f).toInt().coerceIn(250, 550), easing = LinearEasing))
        else state.progress.snapTo(1f)
    }
    val controls = if (hidden) {
        val label = s(R.string.d_reveal_spoiler)
        val spoken = remember(value, label) {
            buildString {
                var last = 0
                for (span in spans) {
                    append(value.text, last, span.start)
                    if (span.start != last || last == 0) append(label)
                    last = span.end
                }
                append(value.text, last, value.length)
            }
        }
        val target = value.getLinkAnnotations(spans.first().start, spans.first().end).firstOrNull()?.item
        Modifier.pointerInput(state) {
            awaitEachGesture {
                state.touch = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial).position
            }
        }.clearAndSetSemantics {
            text = AnnotatedString(spoken)
            if (target != null) customActions = listOf(CustomAccessibilityAction(label) {
                target.linkInteractionListener?.onClick(target)
                true
            })
        }
    } else Modifier
    Text(value, modifier.then(controls).drawWithContent { with(state) { render(color, frames, hidden) } },
        style = style, color = color, onTextLayout = {
            state.prepare(it, spans)
            onLayout(it)
        })
}
