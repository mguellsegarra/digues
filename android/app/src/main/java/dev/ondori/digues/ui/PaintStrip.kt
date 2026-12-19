// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import androidx.compose.animation.core.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.Icon
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import dev.ondori.digues.R
import dev.ondori.digues.domain.PaintTool
import kotlin.math.*

internal val brushClips = listOf(R.raw.photo_pen, R.raw.photo_arrow, R.raw.photo_marker,
    R.raw.photo_neon, R.raw.photo_blur, R.raw.photo_eraser)
private val paintLabels = listOf(R.string.d_pen, R.string.d_arrow, R.string.d_marker, R.string.d_neon,
    R.string.d_blur, R.string.d_eraser, R.string.d_text, R.string.d_sticker)
private val fallback = listOf(Icons.Outlined.Edit, Icons.AutoMirrored.Outlined.ArrowForward, Icons.Outlined.Brush,
    Icons.Outlined.Flare, Icons.Outlined.BlurOn, Icons.Outlined.AutoFixHigh, Icons.Outlined.Title,
    Icons.AutoMirrored.Outlined.StickyNote2)

@Composable
internal fun PaintStrip(state: EditorState) {
    val index = (state.selection?.tool ?: state.tool).ordinal
    val motion = !LocalStore.current.power.reduceMotion
    val progress = remember { Animatable(1f) }
    var from by remember { mutableFloatStateOf(index.toFloat()) }
    var to by remember { mutableIntStateOf(index) }
    var replay by remember { mutableIntStateOf(0) }
    fun select(i: Int) {
        val tool = PaintTool.entries[i]
        when (tool) {
            PaintTool.Sticker -> state.choosing = true
            PaintTool.Text -> {
                state.selected = -1
                state.writing = state.caption()
            }
            else -> {
                state.choose(tool)
                replay++
            }
        }
    }
    LaunchedEffect(index, motion) {
        if (to == index || !motion) {
            to = index
            progress.snapTo(1f)
        } else {
            from += (to - from) * progress.value
            to = index
            progress.snapTo(0f)
            progress.animateTo(1f, tween(250, easing = DefaultEase))
        }
    }
    val tint = accentOnBlack
    val count = PaintTool.entries.size
    Row(Modifier.fillMaxWidth().height(46.dp).selectableGroup().drawBehind {
        val width = size.width / count
        val p = progress.value
        val scale = min(1f, abs(.5f - p) * 4f)
        val radius = min(width - 16.dp.toPx(), 24.dp.toPx()) * .5f + 3.dp.toPx() * (1f + scale)
        val cx = (from + (to - from) * p + .5f) * width
        drawCircle(tint.copy(48f / 255f), radius, Offset(cx, size.height / 2f))
    }.pointerInput(state) {
        awaitEachGesture {
            val down = awaitFirstDown(false, PointerEventPass.Initial)
            fun indexAt(x: Float) = floor(x * count / size.width).toInt()
            var last = indexAt(down.position.x)
            if (last !in brushClips.indices) return@awaitEachGesture
            down.consume()
            select(last)
            while (true) {
                val event = awaitPointerEvent(PointerEventPass.Initial)
                val primary = event.changes.find { it.id == down.id } ?: break
                val next = indexAt(primary.position.x)
                if (primary.pressed && next != last && next in brushClips.indices) {
                    last = next
                    select(next)
                }
                primary.consume()
                if (!primary.pressed) break
            }
        }
    }, verticalAlignment = Alignment.CenterVertically) {
        for (i in PaintTool.entries.indices) {
            val label = s(paintLabels[i])
            val active = index == i
            val color = if (active) tint else Color.White
            Box(Modifier.weight(1f).fillMaxHeight().semantics { contentDescription = label }
                .selectable(active, role = Role.RadioButton) { select(i) }, contentAlignment = Alignment.Center) {
                val clip = brushClips.getOrNull(i)?.let(TabIcon::clip)
                if (clip == null) Icon(fallback[i], null, Modifier.size(24.dp), tint = color)
                else {
                    val part = remember { Animatable(0f) }
                    LaunchedEffect(active, motion, replay) {
                        part.snapTo(0f)
                        if (active && motion && replay != 0)
                            part.animateTo(1f, tween(clip.duration.roundToInt(), easing = LinearEasing))
                    }
                    TintedMotion(clip, color, Modifier.size(28.dp)) { part.value }
                }
            }
        }
    }
}
