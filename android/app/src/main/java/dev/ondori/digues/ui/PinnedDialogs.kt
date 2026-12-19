// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*
import androidx.compose.ui.zIndex
import dev.ondori.digues.R
import dev.ondori.digues.domain.*
import kotlin.math.*
import kotlinx.coroutines.flow.first

internal data class MovingRow<T : Any>(val account: Long, val id: T)

@Stable
internal class RowOrder<T : Any>(
    private val account: Long, private val list: LazyListState, val initial: List<T>, private val firstSlot: Int,
    private val feedback: () -> Unit, private val commit: (List<T>) -> Boolean
) {
    var moving by mutableStateOf<MovingRow<T>?>(null)
        private set
    var preview by mutableStateOf<List<T>?>(null)
        private set
    private var top by mutableFloatStateOf(0f)
    private var height = 0

    fun start(id: T) {
        val row = list.layoutInfo.visibleItemsInfo.firstOrNull { it.key == id } ?: return
        if (moving != null || id !in initial) return
        top = row.offset.toFloat()
        height = row.size
        moving = MovingRow(account, id)
        feedback()
    }

    private fun moved(order: List<T>, from: Int, to: Int): List<T> = order.toMutableList().apply {
        add(to, removeAt(from))
    }

    fun step(from: Int, delta: Int): Boolean {
        if (moving != null || from !in initial.indices || from + delta !in initial.indices) return false
        if (min(from, from + delta) + firstSlot == list.firstVisibleItemIndex)
            list.requestScrollToItem(list.firstVisibleItemIndex, list.firstVisibleItemScrollOffset)
        return commit(moved(initial, from, from + delta))
    }

    fun drag(dy: Float) {
        val id = moving?.id ?: return
        val layout = list.layoutInfo
        top = (top + dy).coerceIn(layout.viewportStartOffset.toFloat(), max(0, layout.viewportEndOffset - height).toFloat())
        val center = top + height / 2f
        val order = preview ?: initial
        val source = order.indexOf(id)
        // A fast swipe can cross several slots before the previous move has been laid out.
        var target = source
        var distance = Float.MAX_VALUE
        for (item in layout.visibleItemsInfo) {
            val slot = item.index - firstSlot
            if (slot !in order.indices || item.key !in order) continue
            val gap = max(item.offset - center, center - item.offset - item.size)
            if (gap < distance) {
                target = slot
                distance = gap
            }
        }
        if (target == source) return
        if (min(target, source) + firstSlot == list.firstVisibleItemIndex) {
            // Preserve the viewport position, even when the previous first key moves down.
            list.requestScrollToItem(list.firstVisibleItemIndex, list.firstVisibleItemScrollOffset)
        }
        preview = moved(order, source, target)
        feedback()
    }

    private fun edgeSpeed(): Float {
        val id = moving?.id ?: return 0f
        val order = preview ?: initial
        val layout = list.layoutInfo
        val end = layout.viewportEndOffset - min(layout.afterContentPadding / 2f, height * .66f)
        val start = height * .35f
        val bottom = max(start, end - height * 1.35f)
        return when {
            top < start && id != order.first() && list.canScrollBackward -> top - start
            top > bottom && id != order.last() && list.canScrollForward -> top - bottom
            else -> 0f
        }
    }

    suspend fun autoScroll() {
        while (moving != null) {
            snapshotFlow { edgeSpeed() != 0f }.first { it }
            var time = withFrameNanos { it }
            while (edgeSpeed() != 0f) {
                val now = withFrameNanos { it }
                val elapsedMs = min(32f, (now - time) / 1_000_000f)
                time = now
                if (list.scrollBy(edgeSpeed() * elapsedMs / 90f) != 0f) drag(0f)
            }
        }
    }

    fun finish(save: Boolean) {
        val changed = preview
        moving = null
        preview = null
        if (changed != null && changed != initial && (!save || !commit(changed))) {
            // The held row may be the first visible key and about to return several screens away.
            list.requestScrollToItem(list.firstVisibleItemIndex, list.firstVisibleItemScrollOffset)
        }
    }

    fun translate(id: T): Float {
        val row = list.layoutInfo.visibleItemsInfo.firstOrNull { it.key == id } ?: return 0f
        return top - row.offset
    }
}

@Composable
internal fun rememberPinnedDrag(
    account: Long, list: LazyListState, pages: List<FolderPage>, page: FolderPage, header: Boolean, enabled: Boolean
): RowOrder<Long>? {
    if (!enabled) return null
    val pins = remember(page) { page.rows.pinIds() }
    if (pins.size < 2) return null
    val all = remember(pages) { pages.first { it.folder == null }.rows.pinIds() }
    val store = LocalStore.current
    val haptic = LocalHapticFeedback.current
    val drag = remember(account, list, all, pins, haptic, header) {
        RowOrder(account, list, pins, if (header) 1 else 0, { haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove) }) { after ->
            val rows = store.dialogs?.takeIf { it.accountId == account }?.main
            val original = store.options.profile(account).pinnedOrder
            val changed = all.changeVisiblePins(pins, after)
            if (store.accountId != account || changed == null || rows?.orderedPins(original)?.pinIds() != all) false
            else {
                store.updateProfile(account) { it.copy(pinnedOrder = changed) }
                true
            }
        }
    }
    LaunchedEffect(drag, drag.moving) { if (drag.moving != null) drag.autoScroll() }
    return drag
}

internal fun <T : Any> Modifier.draggedRow(drag: RowOrder<T>, id: T): Modifier =
    zIndex(1f).graphicsLayer {
        translationY = drag.translate(id)
        shadowElevation = 4.dp.toPx()
    }

@Composable
internal fun <T : Any> Modifier.moveRow(drag: RowOrder<T>?, id: T, leading: Boolean = false): Modifier {
    if (drag == null) return this
    val index = drag.initial.indexOf(id)
    if (index < 0) return this
    val actions = buildList {
        if (index > 0) add(CustomAccessibilityAction(s(R.string.d_move_up)) { drag.step(index, -1) })
        if (index < drag.initial.lastIndex) add(CustomAccessibilityAction(s(R.string.d_move_down)) { drag.step(index, 1) })
    }
    val direction = LocalLayoutDirection.current
    return semantics { customActions = actions }.pointerInput(drag, id, direction, leading) {
        try {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false)
                val edge = if ((direction == LayoutDirection.Rtl) != leading) down.position.x else size.width - down.position.x
                if (edge > 56.dp.toPx()) return@awaitEachGesture
                val start = awaitVerticalTouchSlopOrCancellation(down.id) { change, over ->
                    drag.start(id)
                    drag.drag(over)
                    change.consume()
                } ?: return@awaitEachGesture
                val complete = verticalDrag(start.id) {
                    drag.drag(it.position.y - it.previousPosition.y)
                    it.consume()
                }
                drag.finish(complete)
            }
        } finally {
            if (drag.moving?.id == id) drag.finish(false)
        }
    }
}
