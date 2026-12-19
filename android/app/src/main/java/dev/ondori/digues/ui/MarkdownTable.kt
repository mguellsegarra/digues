package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import dev.ondori.digues.R
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import dev.ondori.digues.domain.MessageBlock.Table
import kotlin.math.*

@Composable
internal fun MarkdownTable(table: Table, style: MarkupStyle, enabled: Boolean, hold: (() -> Unit)?) {
    val account = LocalStore.current.accountId
    var open by remember(account, table) { mutableStateOf(false) }
    val shape = RoundedCornerShape(8.dp)
    val label = s(R.string.d_show_table)
    val tint = lerp(style.link, style.text, .25f)
    val scroll = rememberScrollState()
    val type = LocalMessageType.current
    val launch = if (enabled) Modifier.combinedClickable(onClickLabel = label, onLongClick = hold, onClick = { open = true })
        else Modifier
    BoxWithConstraints(Modifier.widthIn(min = 60.dp)) {
        val window = constraints.maxWidth
        Layout(modifier = Modifier.clip(shape).border(.7.dp, style.text.copy(.28f), shape).then(launch), content = {
            TableGrid(table, style, Modifier.previewEdges(scroll, type).horizontalScroll(scroll, enabled = enabled),
                available = window, preview = true, mark = table.rows.size <= 12)
            Box(Modifier.heightIn(min = 44.dp).drawBehind {
                drawLine(style.text.copy(.25f), Offset(0f, .5f), Offset(size.width, .5f))
            }.padding(6.dp), contentAlignment = Alignment.Center) {
                Text(label, color = tint, fontSize = 14.sp, fontWeight = FontWeight.Medium)
            }
            Icon(Icons.Outlined.OpenInFull, label, Modifier.padding(5.dp).size(12.dp), tint = tint)
        }) { nodes, limits ->
            val cap = type.size(380).roundToPx().coerceAtMost(limits.maxHeight)
            val grid = nodes[0].measure(limits.copy(minHeight = 0, maxHeight = cap))
            val cut = grid.height >= cap || scroll.maxValue > 0 || table.rows.size > 12
            val footer = if (cut) nodes[1].measure(Constraints.fixedWidth(grid.width)) else null
            val mark = if (!cut) nodes[2].measure(limits.copy(minWidth = 0, minHeight = 0)) else null
            layout(grid.width, grid.height + (footer?.height ?: 0)) {
                grid.place(0, 0)
                footer?.place(0, grid.height)
                mark?.place(grid.width - mark.width, 0)
            }
        }
    }
    if (open && enabled && account != null) TableDialog(account, table, style) { open = false }
}

private fun Modifier.previewEdges(scroll: ScrollState, type: MessageType) = graphicsLayer {
    compositingStrategy = if (scroll.maxValue > 0 || size.height >= type.size(380).roundToPx())
        CompositingStrategy.Offscreen else CompositingStrategy.Auto
}.drawWithCache {
    val width = min(32.dp.toPx(), size.width / 2)
    val left = Brush.horizontalGradient(listOf(Color.Transparent, Color.Black), 0f, width)
    val right = Brush.horizontalGradient(listOf(Color.Black, Color.Transparent), size.width - width, size.width)
    val bottom = Brush.verticalGradient(listOf(Color.Black, Color.Transparent), size.height - type.size(38).toPx(), size.height)
    val truncated = size.height >= type.size(380).roundToPx()
    onDrawWithContent {
        drawContent()
        if (scroll.canScrollBackward) drawRect(left, blendMode = BlendMode.DstIn)
        if (scroll.canScrollForward) drawRect(right, blendMode = BlendMode.DstIn)
        if (truncated) drawRect(bottom, blendMode = BlendMode.DstIn)
    }
}

@Composable
private fun TableGrid(
    table: Table, style: MarkupStyle, modifier: Modifier, available: Int, preview: Boolean, mark: Boolean
) {
    val type = LocalMessageType.current
    val columns = table.alignment.size
    val rows = if (preview) min(20, table.rows.size) else table.rows.size
    val border = style.text.copy(.24f)
    Layout(modifier = modifier, content = {
        for (row in 0 until rows) for (column in 0 until columns) {
            val cell = table.rows[row][column]
            val text = remember(cell, style) { style.annotated(cell) }
            val alignment = when (table.alignment[column]) {
                Table.Align.Left -> TextAlign.Start
                Table.Align.Center -> TextAlign.Center
                Table.Align.Right -> TextAlign.End
            }
            val reserve = mark && row == 0 && column == columns - 1
            val cellStyle = TextStyle(fontSize = type.size(14), lineHeight = type.size(19),
                fontWeight = if (row == 0) FontWeight.SemiBold else FontWeight.Normal, textAlign = alignment)
            SpoilerText(text, cellStyle, style.text, Modifier.drawBehind {
                if (row == 0) drawRect(style.link.copy(.12f))
                if (row > 0) drawLine(border, Offset(0f, .5f), Offset(size.width, .5f))
                if (column > 0) drawLine(border, Offset(.5f, 0f), Offset(.5f, size.height))
            }.padding(start = 12.dp, top = 8.dp, end = if (reserve) 28.dp else 12.dp, bottom = 9.dp).wrapContentHeight())
        }
    }) { all, constraints ->
        val cap = type.size(314).roundToPx().coerceIn(1, 3_900)
        val metrics = all.mapIndexed { index, cell ->
            val column = index % columns
            val pad = 12.dp.roundToPx() + (if (mark && index == columns - 1) 28.dp else 12.dp).roundToPx()
            val natural = (cell.maxIntrinsicWidth(Constraints.Infinity) - pad).coerceIn(0, cap)
            val word = (cell.minIntrinsicWidth(Constraints.Infinity) - pad).coerceIn(0, natural)
            CellWidth(column, pad, word, natural, natural.toFloat())
        }
        val widths = tableWidths(metrics, columns, available, 44.dp.roundToPx())
        val heights = IntArray(rows) { row ->
            widths.indices.maxOf { col -> all[row * columns + col].maxIntrinsicHeight(widths[col]) }.coerceIn(1, 32_000)
        }
        val cells = all.mapIndexed { i, measurable ->
            measurable.measure(Constraints.fixed(widths[i % columns], heights[i / columns]))
        }
        val height = min(heights.sum(), constraints.maxHeight)
        layout(widths.sum(), height) {
            var top = 0
            for (row in heights.indices) {
                if (top >= height) break
                var left = 0
                for (col in widths.indices) {
                    cells[row * columns + col].place(left, top)
                    left += widths[col]
                }
                top += heights[row]
            }
        }
    }
}

@Composable
private fun TableDialog(account: Long, table: Table, parent: MarkupStyle, close: () -> Unit) {
    val store = LocalStore.current
    val haptic = LocalHapticFeedback.current
    val zoom = remember(table) { TableZoom() }
    val scope = rememberCoroutineScope()
    val motion = !store.power.reduceMotion
    var revealed by remember { mutableStateOf(false) }
    var copied by remember { mutableIntStateOf(0) }
    var shown by remember { mutableStateOf(false) }
    LaunchedEffect(copied) {
        if (copied > 0) {
            shown = true
            delay(1_200)
            shown = false
        }
    }
    val link = accent
    val text = ink
    val style = remember(parent, link, text, revealed) {
        parent.copy(link = link, text = text, search = "", hide = !revealed, reveal = { revealed = true },
            open = { url, hidden -> close(); parent.open(url, hidden) },
            mention = { close(); parent.mention(it) }, command = { close(); parent.command(it) })
    }
    Dialog(close, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        DialogBars(isLight = !dark)
        Column(Modifier.fillMaxSize().background(colors.surface).navigationBarsPadding()) {
            val count = table.rows.size - 1
            Header(pluralStringResource(R.plurals.d_count_rows, count, count), close) {
                if (zoom.minimum < 1f) {
                    val fit = zoom.scale == zoom.minimum
                    Tool(if (fit) Icons.Outlined.AspectRatio else Icons.Outlined.FitScreen,
                        if (fit) R.string.android_original_size else R.string.android_fit_width) {
                        zoom.resize(scope, motion, zoom.center, if (fit) 1f else zoom.minimum)
                    }
                }
                Tool(if (zoom.scale > 1f) Icons.Outlined.ZoomOut else Icons.Outlined.ZoomIn, R.string.d_zoom) {
                    zoom.toggle(scope, motion, zoom.center)
                }
                Tool(if (shown) Icons.Outlined.Done else Icons.Outlined.ContentCopy,
                    if (shown) R.string.d_copied else R.string.d_copy_table,
                    modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }, tint = if (shown) link else text) {
                    if (store.accountId != account) return@Tool
                    val value = table.tabSeparated()
                    try {
                        store.copiedMessages.copy(account, value, value)
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        copied++
                    } catch (_: RuntimeException) {
                        close()
                        store.error = R.string.d_something_went_wrong
                    }
                }
            }
            Box(Modifier.fillMaxSize().padding(16.dp).clipToBounds()
                .onSizeChanged { zoom.viewport = it }
                .semantics {
                    stateDescription = "${(zoom.scale * 100).roundToInt()}%"
                    scrollBy { x, y -> zoom.transform(Offset.Zero, Offset(-x, -y), 1f) }
                }
                .pointerInput(zoom, motion) {
                    detectTapGestures(onDoubleTap = { zoom.toggle(scope, motion, it) })
                }.pointerInput(zoom) {
                    detectTransformGestures { point, pan, scale, _ -> zoom.transform(point, pan, scale) }
                }.wrapContentSize(Alignment.TopStart, unbounded = true)) {
                val shape = RoundedCornerShape(8.dp)
                TableGrid(table, style, Modifier.onSizeChanged { zoom.content = it }.graphicsLayer {
                    val offset = zoom.origin
                    translationX = offset.x
                    translationY = offset.y
                    transformOrigin = TransformOrigin(0f, 0f)
                    scaleX = zoom.scale
                    scaleY = zoom.scale
                }.clip(shape).border(.7.dp, text.copy(.28f), shape), Int.MAX_VALUE, preview = false, mark = false)
            }
        }
    }
}

@Stable
internal class TableZoom {
    var viewport by mutableStateOf(IntSize.Zero)
    var content by mutableStateOf(IntSize.Zero)
    private var requestedScale by mutableFloatStateOf(1f)
    private var fitting by mutableStateOf(false)
    val scale get() = if (fitting) minimum else max(minimum, requestedScale)
    private var offset by mutableStateOf(Offset.Zero)
    private var animation: Job? = null
    val center get() = Offset(viewport.width / 2f, viewport.height / 2f)
    val minimum get() = if (content.width > 0 && viewport.width > 0) min(1f, viewport.width.toFloat() / content.width) else 1f
    val origin: Offset get() {
        val dx = viewport.width - content.width * scale
        val dy = viewport.height - content.height * scale
        return Offset(if (dx >= 0f) dx / 2 else offset.x.coerceIn(dx, 0f), offset.y.coerceIn(min(dy, 0f), 0f))
    }

    private fun place(point: Offset, pan: Offset, requested: Float): Boolean {
        if (viewport == IntSize.Zero || content == IntSize.Zero) return false
        val old = origin
        val prior = scale
        val target = requested.coerceIn(minimum, 2f)
        offset = point + pan - (point - old) * (target / prior)
        requestedScale = target
        fitting = target == minimum && minimum < 1f
        offset = origin
        return old != origin || prior != target
    }

    fun transform(point: Offset, pan: Offset, factor: Float): Boolean {
        animation?.cancel()
        return factor.isFinite() && place(point, pan, scale * factor)
    }

    fun toggle(scope: CoroutineScope, motion: Boolean, point: Offset) =
        resize(scope, motion, point, if (scale > 1f) 1f else 2f)

    fun resize(scope: CoroutineScope, motion: Boolean, point: Offset, target: Float) {
        animation?.cancel()
        if (!motion) place(point, Offset.Zero, target)
        else animation = scope.launch {
            animate(scale, target, animationSpec = tween(200, easing = EaseOut)) { value, _ ->
                place(point, Offset.Zero, value)
            }
        }
    }
}
