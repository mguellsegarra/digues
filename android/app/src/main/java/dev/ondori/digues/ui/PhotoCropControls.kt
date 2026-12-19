// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.graphics.RectF
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.RotateRight
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*
import dev.ondori.digues.R
import dev.ondori.digues.domain.*

internal suspend fun AwaitPointerEventScope.trackCrop(state: EditorState, down: PointerInputChange) {
    val point = down.position
    val original = state.edit
    val crop = original.crop
    val w = size.width.toFloat().coerceAtLeast(1f)
    val h = size.height.toFloat().coerceAtLeast(1f)
    val handle = crop.grip(point.x, point.y, w, h, 16.dp.toPx())
    val minimum = 32.dp.toPx()
    var multi = false
    var ended = false
    var changed = original
    state.draggingCrop = true
    try {
        while (true) {
            val event = awaitPointerEvent()
            if (event.changes.any { it.isConsumed }) break
            if (event.changes.none { it.pressed }) {
                ended = true
                break
            }
            if (event.changes.count { it.pressed } > 1) multi = true
            val next = when {
                multi && event.changes.count { it.pressed && it.previousPressed } >= 2 -> {
                    val focus = event.calculateCentroid(useCurrent = false)
                    val pan = event.calculatePan()
                    changed.crop.pinch(event.calculateZoom(), ImagePoint(focus.x / w, focus.y / h),
                        ImagePoint(pan.x / w, pan.y / h), w, h, minimum)
                }
                multi || handle == null -> changed.crop
                else -> {
                    val delta = event.changes.first().position - point
                    original.dragCrop(delta.x, delta.y, handle.first, handle.second, w, h, minimum)
                }
            }
            if (state.edit !== changed) break
            if (next != changed.crop) {
                changed = original.copy(crop = next)
                state.edit = changed
            }
            event.changes.forEach { it.consume() }
        }
    } finally {
        state.draggingCrop = false
        if (state.edit === changed) {
            if (ended) state.commit(changed, original) else state.edit = original
        }
    }
}

@Composable
internal fun cropOverlay(state: EditorState): DrawScope.() -> Unit {
    val density = LocalDensity.current.density
    val renderer = remember(density) { PhotoCropFrame(density) }
    val bounds = remember { RectF() }
    val edit = state.edit
    val active = state.mode == EditMode.Crop
    val held = state.draggingCrop
    val motion = !LocalStore.current.power.reduceMotion
    val target = with(edit.crop) { Rect(left, top, right, bottom) }
    val frame = key(edit.turns, edit.flip) {
        animateRectAsState(target, if (held || !motion || !active) snap() else tween(250, easing = ViewerEase),
            label = "crop edges")
    }
    val grid = animateFloatAsState(if (held) 1f else 0f, if (!motion) snap() else
        tween(200, if (held) 0 else 200, ViewerEase), label = "crop grid")
    return {
        val rect = if (held) target else frame.value
        bounds.set(rect.left * size.width, rect.top * size.height, rect.right * size.width, rect.bottom * size.height)
        renderer.draw(drawContext.canvas.nativeCanvas, bounds, size.width.toInt(), size.height.toInt(), grid.value, active)
    }
}

@Composable
internal fun CropControls(state: EditorState) {
    val scroll = rememberScrollState()
    val edit = state.edit
    val aspect = state.imageSize?.let { edit.aspect(it.width, it.height) } ?: 1f
    val ratios = CropRatio.choices(aspect >= 1f)
    val lock = edit.lockedRatio
    val title = s(R.string.d_aspect_ratio)
    val square = s(R.string.d_square)
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Tool(Icons.AutoMirrored.Outlined.RotateRight, R.string.d_rotate, tint = Color.White) { state.commit(edit.rotate()) }
        Tool(Icons.Outlined.Flip, R.string.d_flip, tint = Color.White) { state.commit(edit.mirror()) }
        Row(Modifier.weight(1f).semantics { contentDescription = title }.scrollEdges(scroll, Color.Black, 18.dp)
            .horizontalScroll(scroll).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            for (ratio in ratios) key(ratio) {
                val selected = lock == ratio
                val name = if (ratio == CropRatio.Original) s(R.string.d_original) else ratio.label
                Box(Modifier.heightIn(min = 48.dp).widthIn(min = 48.dp).clip(CircleShape)
                    .toggleable(selected, enabled = state.imageSize != null, role = Role.Checkbox) {
                        state.commit(edit.lockCrop(ratio, aspect))
                    }.semantics { if (ratio == CropRatio.Square) contentDescription = square },
                    contentAlignment = Alignment.Center) {
                    Text(name, Modifier.background(if (selected) accentOnBlack.copy(.2f) else Color.Transparent, CircleShape)
                        .padding(vertical = 7.dp, horizontal = 11.dp), fontSize = 14.sp,
                        color = if (selected) accentOnBlack else Color.White, maxLines = 1)
                }
            }
        }
    }
}
