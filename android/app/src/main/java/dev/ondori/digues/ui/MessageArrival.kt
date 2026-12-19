// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import androidx.compose.animation.core.*
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.layout.*
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import dev.ondori.digues.ChatController
import dev.ondori.digues.core.MessageKey
import dev.ondori.digues.domain.MessageGroup

private val horizontalEase = MotionCurve(0f, 0f, .58f, 1f)
internal const val MessageDuration = 250

internal class ArrivalFrame(val time: Float) {
    val y = MessageEase.transform(time)
    val x = horizontalEase.transform(EaseOut.transform(time))
    val alpha = (time / .4f).coerceIn(0f, 1f)

    fun textScale(sourceScale: Float) = x + sourceScale * (1f - x)
    fun shift(height: Float) = height * (1f - y)
}

internal class MessageArrival(private val chat: ChatController, private val state: LazyListState) {
    private var editor = Rect.Zero
    var layout: TextLayoutResult? = null
    var current by mutableStateOf<Insertion?>(null)
        private set

    fun field(coordinates: LayoutCoordinates) {
        editor = Rect(coordinates.positionInRoot(), coordinates.size.let { Size(it.width.toFloat(), it.height.toFloat()) })
    }

    fun receive(sent: Boolean, rows: List<MessageGroup>) {
        val pinned = state.firstVisibleItemIndex == 0 && state.firstVisibleItemScrollOffset == 0 && !state.isScrollInProgress
        if (!pinned && !sent) return
        state.requestScrollToItem(0)
        if (!pinned || !chat.showing || chat.store.power.reduceMotion || rows.isEmpty()) return
        val old = chat.rows.firstOrNull()?.first?.id
        val count = if (old == null) rows.size else rows.indexOfFirst { it.first.id == old }
        if (count <= 0) return
        val first = rows.first().last
        val field = layout
        val source = if (sent && chat.lastSent == first.id && first.viewType == "Text" && first.quote == null &&
            !editor.isEmpty && field != null && field.lineCount in 1..10 && field.layoutInput.text.text == first.text &&
            chat.bodies[first.id]?.formatted?.plain() == first.text) {
            val input = field.layoutInput
            val start = with(input.density) { input.style.fontSize.toPx() }
            val end = input.density.messagePixels(chat.store.options.messageSize)
            TextSource(chat.message(first.id), editor, start / end)
        } else null
        val keys = rows.take(count).mapTo(mutableSetOf()) { it.first.id }
        current = Insertion(state, keys, current?.shift() ?: 0f, source)
    }

    suspend fun run(batch: Insertion) {
        animate(0f, 1f, animationSpec = tween(MessageDuration, easing = LinearEasing)) { value, _ ->
            batch.frame = ArrivalFrame(value)
        }
        if (current === batch) current = null
    }
}

internal data class TextSource(val key: MessageKey, val editor: Rect, val scale: Float)

internal class Insertion(
    private val state: LazyListState, private val keys: Set<Long>, private val previous: Float, val source: TextSource?
) {
    var frame by mutableStateOf(ArrivalFrame(0f))
    private val travel by derivedStateOf {
        val info = state.layoutInfo
        var distance = 0
        for (row in info.visibleItemsInfo) if (row.key in keys) distance += row.size
        (previous + distance).coerceAtMost(info.viewportSize.height.toFloat())
    }

    fun shift() = frame.shift(travel)
}

internal val LocalArrival = staticCompositionLocalOf<MessageArrival?> { null }

@Composable
internal fun Modifier.enterText(
    source: TextSource, motion: Insertion, shape: BubbleShape, tint: Color, fill: Brush?
): Modifier {
    val surface = colors.surface
    var origin by remember(source) { mutableStateOf<Offset?>(null) }
    return onGloballyPositioned { origin = it.positionInRoot() }.drawWithCache {
        val start = source.editor
        val padding = Offset(11.dp.roundToPx().toFloat(), 8.dp.roundToPx().toFloat())
        val initialSize = size
        val drop = .8.dp.toPx()
        onDrawWithContent {
            val position = origin ?: return@onDrawWithContent
            val frame = motion.frame
            val delta = start.topLeft - position - padding
            val dx = delta.x * (1f - frame.x)
            val dy = delta.y * (1f - frame.y)
            val left = dx
            val top = (start.top - position.y - 6.dp.toPx()) * (1f - frame.y)
            val right = initialSize.width + 4.dp.toPx() * (1f - frame.x)
            val bottom = initialSize.height + (start.bottom - position.y + 10.dp.toPx() - initialSize.height) * (1f - frame.y)
            if (right <= left || bottom <= top) return@onDrawWithContent
            inset(left, top, initialSize.width - right, initialSize.height - bottom) {
                val path = shape.contour(size, density)
                translate(0f, drop) { drawPath(path, Color.Black.copy(.12f * frame.x)) }
                if (frame.alpha < 1f) drawPath(path, surface)
                if (fill == null) drawPath(path, tint, alpha = frame.alpha) else drawPath(path, fill, alpha = frame.alpha)
            }
            clipRect(left + 4.dp.toPx(), top + 4.dp.toPx(), right - 10.dp.toPx(), bottom - 4.dp.toPx()) {
                translate(dx, dy) {
                    scale(frame.textScale(source.scale), padding) { this@onDrawWithContent.drawContent() }
                }
            }
        }
    }
}
