package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import dev.ondori.digues.R
import android.graphics.Color as SystemColor
import androidx.compose.foundation.gestures.*
import androidx.compose.material.icons.automirrored.outlined.RotateRight
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.IntSize
import kotlin.math.*

@Composable
internal fun ValueSlider(label: String, value: Float, range: ClosedFloatingPointRange<Float>, display: String,
                         steps: Int = 0, update: (Float) -> Unit) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp)) {
        Row(Modifier.fillMaxWidth().padding(top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(label, Modifier.weight(1f), color = ink, fontSize = 16.sp)
            Text(display, fontSize = 15.sp, color = accent)
        }
        SliderTrack(label, value, range, steps, update = update)
    }
}

@Composable
internal fun SliderTrack(label: String, value: Float, range: ClosedFloatingPointRange<Float>, steps: Int,
                         photo: Boolean = false, centered: Boolean = false, finish: (() -> Unit)? = null, update: (Float) -> Unit) {
    val on = if (photo) Color.White else accent
    val off = if (photo) Color(0xFF4D4D4D) else secondary.copy(.24f)
    val radius = if (photo) 8.dp else 10.dp
    val fraction = (value - range.start) / (range.endInclusive - range.start)
    val state = rememberUpdatedState(update)
    val ended = rememberUpdatedState(finish)
    Canvas(Modifier.fillMaxWidth().height(44.dp).semantics {
        contentDescription = label
        progressBarRangeInfo = ProgressBarRangeInfo(value, range, steps)
        setProgress { update(it.coerceIn(range)); finish?.invoke(); true }
    }.pointerInput(range, steps, radius) {
        val padding = radius.toPx()
        fun apply(x: Float) {
            val p = ((x - padding) / max(1f, size.width - padding * 2f)).coerceIn(0f, 1f)
            val rounded = if (steps > 0) (p * (steps + 1)).roundToInt().toFloat() / (steps + 1) else p
            state.value(range.start + (range.endInclusive - range.start) * rounded)
        }
        awaitEachGesture {
            val down = awaitFirstDown()
            try {
                val moving = awaitHorizontalTouchSlopOrCancellation(down.id) { change, _ ->
                    change.consume()
                    apply(change.position.x)
                }
                if (moving != null) horizontalDrag(moving.id) { it.consume(); apply(it.position.x) }
                else if (currentEvent.changes.none { it.isConsumed }) apply(down.position.x)
            } finally { ended.value?.invoke() }
        }
    }) {
        val start = Offset(radius.toPx(), center.y)
        val end = Offset(size.width - start.x, center.y)
        val thumb = androidx.compose.ui.geometry.lerp(start, end, fraction.coerceIn(0f, 1f))
        val thickness = (if (photo) 2.dp else 3.dp).toPx()
        drawLine(off, start, end, thickness, StrokeCap.Round)
        drawLine(on, if (centered) center else start, thumb, thickness, StrokeCap.Round)
        if (centered) drawLine(on, center - Offset(0f, 8.dp.toPx()), center + Offset(0f, 8.dp.toPx()), 1.dp.toPx())
        if (steps in 1..16) repeat(steps + 2) {
            val f = it.toFloat() / (steps + 1)
            drawCircle(if (fraction >= f) on else off, 2.5.dp.toPx(), androidx.compose.ui.geometry.lerp(start, end, f))
        }
        drawCircle(on, 8.dp.toPx(), thumb)
    }
}

@Composable
private fun Modifier.colorGesture(move: (Offset, IntSize) -> Unit): Modifier {
    val update = rememberUpdatedState(move)
    return pointerInput(Unit) {
        awaitEachGesture {
            val down = awaitFirstDown()
            down.consume()
            update.value(down.position, size)
            drag(down.id) { change -> update.value(change.position, size); change.consume() }
        }
    }
}

@Composable
internal fun ColorEditor(initial: Int, close: () -> Unit, save: (Int) -> Unit) {
    val hsv = remember(initial) { FloatArray(3).also { SystemColor.colorToHSV(initial, it) } }
    var hue by remember { mutableFloatStateOf(hsv[0]) }
    var sat by remember { mutableFloatStateOf(hsv[1]) }
    var brightness by remember { mutableFloatStateOf(hsv[2]) }
    val shade = Color.hsv(hue, sat, brightness)
    fun format(value: Int) = "%06X".format(rgb(value))
    var text by remember { mutableStateOf(format(initial)) }
    fun changed() { text = format(Color.hsv(hue, sat, brightness).toArgb()) }
    Sheet(close) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 18.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(s(R.string.d_edit_color), Modifier.weight(1f), fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
                TextButton(onClick = { save(shade.toArgb()); close() }, enabled = text.length == 6) { Text(s(R.string.d_done)) }
            }
            val satLabel = s(R.string.d_saturation)
            val lightLabel = s(R.string.d_brightness)
            Canvas(Modifier.fillMaxWidth().height(174.dp).clip(RoundedCornerShape(14.dp))
                .semantics { contentDescription = "$satLabel, $lightLabel" }
                .colorGesture { p, bounds ->
                    sat = (p.x / bounds.width).coerceIn(0f, 1f)
                    brightness = 1f - (p.y / bounds.height).coerceIn(0f, 1f)
                    changed()
                }) {
                drawRect(Brush.horizontalGradient(listOf(Color.White, Color.hsv(hue, 1f, 1f))))
                drawRect(Brush.verticalGradient(listOf(Color.Transparent, Color.Black)))
                val marker = Offset(sat * size.width, (1 - brightness) * size.height)
                drawCircle(Color.Black.copy(.35f), 11.dp.toPx(), marker, style = Stroke(3.dp.toPx()))
                drawCircle(Color.White, 10.dp.toPx(), marker, style = Stroke(2.dp.toPx()))
            }
            val rainbow = remember { (0..6).map { Color.hsv(it * 60f, 1f, 1f) } }
            val colorLabel = s(R.string.d_color)
            Canvas(Modifier.fillMaxWidth().height(32.dp)
                .semantics { contentDescription = colorLabel; progressBarRangeInfo = ProgressBarRangeInfo(hue, 0f..360f)
                    setProgress { hue = it.coerceIn(0f, 360f); changed(); true } }
                .colorGesture { p, bounds -> hue = (360f * p.x / bounds.width).coerceIn(0f, 360f); changed() }) {
                val h = 8.dp.toPx()
                drawRoundRect(Brush.horizontalGradient(rainbow), Offset(0f, center.y - h), Size(size.width, 2 * h), CornerRadius(h))
                val marker = Offset(hue / 360f * size.width, center.y)
                drawCircle(Color.Black.copy(.18f), 13.dp.toPx(), marker)
                drawCircle(Color.White, 12.dp.toPx(), marker)
                drawCircle(Color.hsv(hue, 1f, 1f), 9.dp.toPx(), marker)
            }
            Row(Modifier.padding(bottom = 14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                Box(Modifier.size(48.dp).clip(CircleShape).background(shade).border(1.dp, colors.outlineVariant, CircleShape))
                OutlinedTextField(text, { entered ->
                    val clean = entered.removePrefix("#").uppercase()
                    if (clean.length <= 6 && clean.all { it in "0123456789ABCDEF" }) {
                        text = clean
                        if (clean.length == 6) {
                            val value = FloatArray(3)
                            SystemColor.colorToHSV(argb(clean.toInt(16)), value)
                            hue = value[0]
                            sat = value[1]
                            brightness = value[2]
                        }
                    }
                }, label = { Text(s(R.string.d_hex_color)) }, modifier = Modifier.weight(1f), prefix = { Text("#") }, singleLine = true)
            }
        }
    }
}

@Composable
internal fun ColorSlots(shades: List<Int>, multiple: Boolean = true, change: (List<Int>) -> Unit) {
    var edit by remember { mutableStateOf<Pair<Int, Int>?>(null) }
    var selected by remember { mutableIntStateOf(0) }
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 13.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically) {
        shades.forEachIndexed { index, value ->
            val label = s(R.string.d_color_count, index + 1)
            Box(Modifier.size(48.dp).clip(CircleShape).clickable { selected = index; edit = index to value }
                .semantics { contentDescription = label }.padding(5.dp)
                .border(if (index == selected) 2.dp else 1.dp, if (index == selected) accent else colors.outlineVariant, CircleShape)
                .padding(4.dp).background(Color(value), CircleShape))
        }
        if (multiple && shades.size < 4) Tool(Icons.Outlined.AddCircleOutline, R.string.d_add_color) {
            val hsv = FloatArray(3)
            SystemColor.colorToHSV(shades.last(), hsv)
            val new = Color.hsv((hsv[0] + 30f) % 360f, hsv[1].coerceAtLeast(.4f), hsv[2].coerceAtLeast(.6f))
            edit = shades.size to new.toArgb()
        }
        if (multiple && shades.size > 1) Tool(Icons.Outlined.RemoveCircleOutline, R.string.d_remove_color) {
            val remove = selected.coerceAtMost(shades.lastIndex)
            selected = (remove - 1).coerceAtLeast(0)
            change(shades.filterIndexed { idx, _ -> idx != remove })
        }
        if (multiple && shades.size > 1) Tool(Icons.AutoMirrored.Outlined.RotateRight, R.string.d_rotate) {
            change(shades.drop(1) + shades.first())
        }
    }
    edit?.let { (index, initial) ->
        ColorEditor(initial, { edit = null }) { value ->
            if (index <= shades.size) {
                selected = index
                change(if (index == shades.size) shades + value else shades.toMutableList().apply { set(index, value) })
            }
        }
    }
}
