// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.view.HapticFeedbackConstants
import android.view.View
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateRotation
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import androidx.compose.ui.unit.dp
import dev.ondori.digues.domain.*
import dev.ondori.digues.media.PhotoCaptions
import kotlinx.coroutines.*
import kotlin.math.*

private fun PhotoMark.bounds(w: Float, h: Float, density: Float, captions: PhotoCaptions): MarkBounds {
    val point = points.first()
    val size = scale * min(w, h)
    val caption = if (tool == PaintTool.Text) captions[this] else null
    val radius = max(24f * density, (size + min(w, h) * .25f) * .5f - 21.66f * density)
    val halfWidth = caption?.let { max(it.width(size) / 2f + 12f * density, 24f * density) } ?: radius
    val halfHeight = caption?.let { it.height(size) / 2f + 6f * density } ?: radius
    return MarkBounds(point.x * w, point.y * h, halfWidth, halfHeight, rotation, caption == null)
}

internal fun EditorState.hitMark(point: Offset, w: Float, h: Float, density: Float): Pair<Int, PhotoHandle>? {
    selection?.bounds(w, h, density, captions)?.handle(point.x, point.y, density, true)?.let { return selected to it }
    for (index in edit.marks.indices.reversed()) {
        val mark = edit.marks[index]
        if (index == selected || !mark.movable) continue
        val handle = mark.bounds(w, h, density, captions).handle(point.x, point.y, density, false) ?: continue
        return index to handle
    }
    return null
}

internal fun DrawScope.drawPhotoHandles(mark: PhotoMark, tint: Color, captions: PhotoCaptions) {
    val bounds = mark.bounds(size.width, size.height, density, captions)
    val center = Offset(bounds.x, bounds.y)
    val dash = PathEffect.dashPathEffect(floatArrayOf(10.dp.toPx(), 10.dp.toPx()), .5f)
    val line = Stroke(width = 2.dp.toPx(), cap = StrokeCap.Round, pathEffect = dash)
    rotate(mark.rotation, center) {
        if (bounds.sticker) drawCircle(Color.White, bounds.halfWidth, center, style = line)
        else drawRoundRect(Color.White, center - Offset(bounds.halfWidth, bounds.halfHeight),
            Size(2 * bounds.halfWidth, 2 * bounds.halfHeight), CornerRadius(min(12.dp.toPx(), bounds.halfHeight)),
            style = line)
        for (side in listOf(-1f, 1f)) {
            val p = center + Offset(bounds.halfWidth * side, 0f)
            drawCircle(Color.White, 5.66.dp.toPx(), p, style = Stroke(2.66.dp.toPx()))
            drawCircle(tint, 4.66.dp.toPx(), p)
        }
    }
}

internal suspend fun AwaitPointerEventScope.transformMark(
    state: EditorState, index: Int, handle: PhotoHandle, original: PhotoEdit, w: Float, h: Float,
    scope: CoroutineScope, view: View
) {
    val mark = original.marks[index]
    val gesture = PhotoGesture(mark, w, h)
    val wasSelected = index == state.selected
    state.selected = index
    var completed = false
    var multitouch = false
    var target: Float? = null
    var snap: Job? = null
    try {
        while (true) {
            val event = awaitPointerEvent()
            if (event.changes.any { it.isConsumed }) break
            if (event.changes.none { it.pressed }) {
                completed = true
                event.changes.forEach { it.consume() }
                break
            }
            val moving = event.changes.filter { it.pressed && it.previousPressed }
            if (moving.size >= 2) {
                multitouch = true
                state.hideHandles = true
                val delta = event.calculatePan()
                gesture.move(delta.x, delta.y, true)
                gesture.transform(event.calculateZoom(), event.calculateRotation(), true)
            } else if (moving.size == 1) {
                val previous = moving.first().previousPosition
                val next = moving.first().position
                if (handle == PhotoHandle.Body || multitouch) {
                    gesture.move(next.x - previous.x, next.y - previous.y, false)
                } else gesture.dragHandle(previous.x, previous.y, next.x, next.y)
            }
            event.changes.forEach { it.consume() }
            val near = if (multitouch || handle == PhotoHandle.Body) null else gesture.nearAngle
            if (near != target) {
                snap?.cancel()
                target = near
                if (near != null) snap = scope.launch {
                    delay(250)
                    if (gesture.snap(near)) {
                        view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                        animate(gesture.angle, near, animationSpec = tween(150, easing = DefaultEase)) { angle, _ ->
                            state.edit = original.replacing(index, gesture.mark.copy(rotation = angle))
                        }
                    }
                }
            }
            state.edit = original.replacing(index, gesture.mark)
        }
    } finally {
        snap?.cancel()
        state.hideHandles = false
        if (!completed) state.edit = original
        else {
            val changed = gesture.mark
            if (mark != changed) state.commit(original.replacing(index, changed), original)
            else if (wasSelected && mark.tool == PaintTool.Text && !multitouch) state.writing = mark
        }
    }
}
