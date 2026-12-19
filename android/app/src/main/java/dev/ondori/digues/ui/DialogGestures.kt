// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.Icon
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import dev.ondori.digues.R
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.nestedscroll.*
import androidx.compose.ui.input.pointer.*
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.unit.*
import dev.ondori.digues.domain.FolderMotion
import kotlin.math.*

internal class ArchivePull(
    private val feedback: () -> Unit, private val motion: Boolean
) : NestedScrollConnection {
    var enabled = false
    var list: LazyListState? = null
    var revealed by mutableStateOf(false)
        private set
    var height = 0f
    private var pulled by mutableFloatStateOf(0f)
    val ratio get() = if (height <= 0f) 0f else (pulled / height).coerceIn(0f, 1f)
    private var ready = false
    private var started: Long? = null
    private var eventTime = 0L

    fun trackTime(): Modifier = Modifier.pointerInput(this) {
        awaitPointerEventScope {
            while (true) {
                val event = awaitPointerEvent(PointerEventPass.Initial)
                event.changes.firstOrNull()?.let { eventTime = it.uptimeMillis }
            }
        }
    }
    private var sequence = 0

    fun reset() {
        sequence++
        pulled = 0f
        started = null
        ready = false
        revealed = false
    }

    private fun update(value: Float) {
        pulled = value.coerceIn(0f, height)
        val since = started ?: eventTime.also { started = it }
        val show = FolderMotion.canReveal(pulled, height, eventTime - since)
        if (show != ready) feedback()
        ready = show
    }

    override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
        if (!enabled || revealed || source != NestedScrollSource.UserInput) return Offset.Zero
        if (available.y > 0f && list?.canScrollBackward == false) return onPostScroll(Offset.Zero, available, source)
        if (available.y >= 0f || pulled <= 0f) return Offset.Zero
        val delta = max(-pulled, available.y)
        sequence++
        update(pulled + delta)
        return Offset(0f, delta)
    }

    override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
        if (!enabled || revealed || source != NestedScrollSource.UserInput || available.y <= 0f || height <= 0f) return Offset.Zero
        sequence++
        update(pulled + available.y)
        return Offset(0f, available.y)
    }

    override suspend fun onPreFling(available: Velocity): Velocity {
        if (!enabled || revealed || started == null) return Velocity.Zero
        val token = ++sequence
        update(pulled)
        val show = ready
        val stop = if (show) height else 0f
        started = null
        if (motion && stop != pulled) animate(pulled, stop, animationSpec = tween(200, easing = EaseOut)) { value, _ ->
            if (sequence == token) pulled = value
        }
        if (token == sequence) {
            pulled = stop
            revealed = show
        }
        return Velocity(0f, available.y)
    }
}

internal fun Modifier.archiveHeight(pull: ArchivePull, hidden: Boolean, visible: State<Float>): Modifier {
    return clipToBounds().layout { measurable, constraints ->
        val item = measurable.measure(constraints)
        val ratio = if (hidden) max(visible.value, pull.ratio) else 1f
        // A zero-height first item makes the list alternate between indices 0 and 1 on every pull.
        val height = (item.height * ratio).roundToInt().coerceAtLeast(1)
        layout(item.width, height) { item.placeRelative(0, height - item.height) }
    }.onSizeChanged { pull.height = it.height.toFloat() }
}

@Composable
private fun Modifier.dialogSwipe(
    hasFolders: Boolean, expanded: Boolean, actionWidth: Float, count: Int, canSwipeRight: Boolean,
    update: (Float?) -> Unit, reveal: (Boolean) -> Unit, mark: () -> Unit, archive: () -> Unit
): Modifier {
    val haptics = LocalHapticFeedback.current
    val insets = WindowInsets.systemGestures
    val direction = LocalLayoutDirection.current
    val isOpen by rememberUpdatedState(expanded)
    val onUpdate by rememberUpdatedState(update)
    val onReveal by rememberUpdatedState(reveal)
    val onMark by rememberUpdatedState(mark)
    val onArchive by rememberUpdatedState(archive)
    return pointerInput(hasFolders, actionWidth, count, canSwipeRight, insets, direction) {
        try {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false)
                val width = size.width.toFloat()
                val open = isOpen
                if (!FolderMotion.rowGesture(down.position.x, width, density, hasFolders, open,
                        insets.getLeft(this, direction), insets.getRight(this, direction))) return@awaitEachGesture
                var distance = if (open) -count * actionWidth else 0f
                val threshold = width * .45f
                val velocity = VelocityTracker()
                velocity.addPosition(down.uptimeMillis, down.position)
                var armed = false
                fun move(change: PointerInputChange, dx: Float) {
                    velocity.addPosition(change.uptimeMillis, change.position)
                    distance = (distance + dx).coerceIn(-max(count * actionWidth, threshold), if (open || !canSwipeRight) 0f else 2f * actionWidth)
                    val active = !open && (distance >= actionWidth || -distance >= threshold)
                    if (armed != active) haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    armed = active
                    onUpdate(distance)
                    change.consume()
                }
                val start = awaitHorizontalTouchSlopOrCancellation(down.id) { change, over ->
                    move(change, over)
                } ?: return@awaitEachGesture
                onReveal(false)
                val complete = horizontalDrag(start.id) { move(it, it.positionChange().x) }
                onUpdate(null)
                if (complete) {
                    val speed = velocity.calculateVelocity().x
                    when {
                        open -> onReveal(distance < -.5f * count * actionWidth && speed < 3500f)
                        canSwipeRight && distance > 0 && (distance >= actionWidth || speed >= 3500f) -> onMark()
                        distance < 0 && (-distance >= threshold || speed <= -3500f) -> onArchive()
                        distance < -actionWidth * .6f -> onReveal(true)
                    }
                }
            }
        } finally {
            onUpdate(null)
        }
    }
}

internal data class SwipeAction(val text: Int, val icon: ImageVector, val fill: Color)

@Composable
internal fun SwipeRow(
    leading: SwipeAction?, trailing: List<SwipeAction>, folders: Boolean, expanded: Boolean, reveal: (Boolean) -> Unit,
    act: (Int) -> Unit, enabled: Boolean = true, content: @Composable () -> Unit
) {
    val motion = !LocalStore.current.power.reduceMotion
    var drag by remember { mutableStateOf<Float?>(null) }
    val buttonWidth = 64.dp
    val width = with(LocalDensity.current) { buttonWidth.toPx() }
    val x by animateFloatAsState(drag ?: if (expanded) -trailing.size * width else 0f,
        if (drag != null || !motion) snap() else tween(200, easing = EaseOut), label = "row")
    if (!enabled && drag != null) SideEffect { drag = null }
    val actions = listOfNotNull(leading) + trailing
    val labels = actions.map { item -> CustomAccessibilityAction(s(item.text)) { reveal(false); act(item.text); true } }
    val swipe = if (!enabled) Modifier else Modifier.semantics { customActions = labels }
        .dialogSwipe(folders, expanded, width, trailing.size, leading != null, { drag = it }, reveal,
            mark = { leading?.let { act(it.text) } }, archive = { act(trailing.first().text) })
    Box(Modifier.fillMaxWidth().clipToBounds().then(swipe)) {
        if (enabled && x != 0f) {
            val buttons = if (x > 0f && leading != null) listOf(leading) else trailing
            Row(Modifier.matchParentSize().background(buttons.first().fill),
                horizontalArrangement = if (x > 0) Arrangement.Start else Arrangement.End) {
                for (action in buttons) Box(
                    Modifier.fillMaxHeight().width(buttonWidth).background(action.fill).clickable { reveal(false); act(action.text) },
                    contentAlignment = Alignment.Center
                ) { Icon(action.icon, s(action.text), tint = Color.White) }
            }
        }
        Box(Modifier.offset { IntOffset(if (enabled) x.roundToInt() else 0, 0) }) { content() }
    }
}

@Composable
internal fun RemovableSetting(
    enabled: Boolean, expanded: Boolean, reveal: (Boolean) -> Unit, label: Int, remove: () -> Unit,
    share: (() -> Unit)? = null, content: @Composable () -> Unit
) {
    if (!enabled) {
        content()
        return
    }
    val start = if (share != null) SwipeAction(R.string.d_share, Icons.Outlined.Share, Color(0xFF319C70)) else null
    val end = SwipeAction(label, Icons.Outlined.DeleteOutline, colors.error)
    SwipeRow(start, listOf(end), false, expanded, reveal,
        act = { if (it == label) remove() else share?.invoke() }) {
        Box(Modifier.fillMaxWidth().background(colors.surface)) { content() }
    }
}
