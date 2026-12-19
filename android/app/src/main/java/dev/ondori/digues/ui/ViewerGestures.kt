// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.center
import androidx.compose.ui.input.pointer.*
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.toSize
import dev.ondori.digues.R
import kotlinx.coroutines.*
import kotlin.math.*

internal fun mediaEdge(x: Float, width: Float) = when {
    x < width / 5f -> -1
    x > width * 4f / 5f -> 1
    else -> 0
}

internal fun videoSkip(x: Float, width: Int, position: Long, duration: Long): Long? {
    if (duration <= 15_000 || position !in 0..duration || width < 3) return null
    return when {
        x < width / 3 -> if (position < 1_000) position else max(0, position - 10_000)
        x >= width / 3 * 2 && duration - position > 10_000 -> position + 10_000
        else -> null
    }
}

internal fun fillZoom(viewport: Size, ratio: Float): Float {
    if (viewport.isEmpty()) return 3f
    val scaled = viewport.height * ratio
    return max(3f, max(viewport.width, scaled) / min(viewport.width, scaled))
}

internal fun pinchOffset(
    center: Offset, viewport: Size, start: Offset, factor: Float
): Offset {
    val anchor = center - Offset((viewport.width.toInt() / 2).toFloat(), (viewport.height.toInt() / 2).toFloat())
    return anchor - (anchor - start) * factor
}

internal class ViewerZoom(private val ratio: Float) {
    var scale by mutableFloatStateOf(1f)
        private set
    var translation by mutableStateOf(Offset.Zero)
        private set
    var viewport by mutableStateOf(Size.Zero)
        private set
    val maximum get() = fillZoom(viewport, ratio)
    val zoomed get() = scale > 1.01f
    private var animation: Job? = null

    fun resize(size: Size) {
        viewport = size
        scale = scale.coerceIn(1f, maximum)
        translation = boundedZoom(translation, viewport, ratio, scale)
    }

    fun stop() { animation?.cancel() }

    fun pan(delta: Offset) {
        stop()
        translation = boundedZoom(translation + delta, viewport, ratio, scale)
    }

    fun pinch(initialScale: Float, start: Offset, center: Offset, factor: Float) {
        stop()
        if (!factor.isFinite() || factor <= 0f) return
        scale = (initialScale * factor).coerceIn(.5f, maximum * 1.75f)
        translation = pinchOffset(center, viewport, start, scale / initialScale)
    }

    fun move(
        scope: CoroutineScope, to: Float, target: Offset, reduce: Boolean, changed: (Boolean) -> Unit
    ) {
        stop()
        val end = boundedZoom(target, viewport, ratio, to)
        if (reduce || (to == scale && end == translation)) {
            scale = to
            translation = end
            changed(zoomed)
            return
        }
        val from = scale
        val origin = translation
        changed(true)
        animation = scope.launch {
            animate(0f, 1f, animationSpec = tween(250, easing = ZoomEase)) { t, _ ->
                scale = from + (to - from) * t
                translation = origin + (end - origin) * t
            }
            scale = to
            translation = end
            changed(zoomed)
        }
    }
}

@Composable
internal fun Modifier.viewerGestures(
    zoom: ViewerZoom, browse: Boolean, reduce: Boolean, onZoom: (Boolean) -> Unit, step: (Int) -> Unit,
    longVideo: Boolean, skip: (Float, Int) -> Boolean
): Modifier {
    val scope = rememberCoroutineScope()
    val current by rememberUpdatedState(onZoom)
    val navigate by rememberUpdatedState(step)
    val reduced by rememberUpdatedState(reduce)
    val jump by rememberUpdatedState(skip)
    val label = s(R.string.d_zoom)
    DisposableEffect(zoom) { onDispose { zoom.stop() } }
    fun settle(scale: Float, point: Offset) {
        val target = pinchOffset(point, zoom.viewport, zoom.translation, scale / zoom.scale)
        zoom.move(scope, scale, target, reduced, current)
    }
    return onSizeChanged { zoom.resize(it.toSize()) }.semantics {
        contentDescription = label
        progressBarRangeInfo = ProgressBarRangeInfo(zoom.scale.coerceIn(1f, zoom.maximum), 1f..zoom.maximum)
        setProgress { value ->
            if (value.isFinite()) settle(value.coerceIn(1f, zoom.maximum), zoom.viewport.center)
            value.isFinite()
        }
    }.pointerInput(zoom, browse, longVideo) {
        detectTapGestures(onDoubleTap = { point ->
            if (!longVideo || zoom.zoomed || !jump(point.x, size.width))
                settle(if (zoom.zoomed) 1f else zoom.maximum, point)
        }, onTap = { point ->
            navigate(if (longVideo && browse && !zoom.zoomed) mediaEdge(point.x, size.width.toFloat()) else 0)
        })
    }.pointerInput(zoom, browse, longVideo) {
        // A paging tap must win before the double-tap recognizer starts its timeout.
        if (browse && !longVideo) awaitEachGesture {
            val down = awaitFirstDown()
            val direction = mediaEdge(down.position.x, size.width.toFloat())
            if (zoom.zoomed || direction == 0) return@awaitEachGesture
            down.consume()
            val up = waitForUpOrCancellation() ?: return@awaitEachGesture
            up.consume()
            navigate(direction)
        }
    }.pointerInput(zoom) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false)
            var initialScale = zoom.scale
            var origin = zoom.translation
            var distance = 0f
            var anchor = down.position
            var moving = false
            var pinching = false
            while (true) {
                val event = awaitPointerEvent()
                val fingers = event.changes.filter { it.pressed }
                if (fingers.isEmpty()) {
                    if (pinching || moving) event.changes.forEach { it.consume() }
                    break
                }
                if (fingers.size >= 2) {
                    val span = (fingers[1].position - fingers[0].position).getDistance()
                    if (!pinching) {
                        pinching = true
                        initialScale = zoom.scale
                        origin = zoom.translation
                        anchor = (fingers[0].position + fingers[1].position) * .5f
                        distance = max(1f, span)
                        current(true)
                    }
                    zoom.pinch(initialScale, origin, anchor, span / distance)
                } else if (!pinching) {
                    val one = fingers.first()
                    if (one.isConsumed || !zoom.zoomed) {
                        if (one.isConsumed) break
                        continue
                    }
                    if (!moving && (one.position - down.position).getDistance() <= viewConfiguration.touchSlop) continue
                    moving = true
                    zoom.pan(one.position - one.previousPosition)
                }
                event.changes.forEach { it.consume() }
            }
            if (pinching || moving) {
                val to = if (zoom.zoomed) min(zoom.scale, zoom.maximum) else 1f
                val end = if (pinching) pinchOffset(anchor, zoom.viewport, origin, to / initialScale) else zoom.translation
                zoom.move(scope, to, end, reduced, current)
            }
        }
    }
}

@Composable
internal fun Modifier.viewerDismiss(
    enabled: Boolean, move: (Float) -> Unit, release: (Boolean) -> Unit
): Modifier {
    val distance by rememberUpdatedState(move)
    val finish by rememberUpdatedState(release)
    return pointerInput(enabled) {
        if (enabled) awaitEachGesture {
            val start = awaitFirstDown(requireUnconsumed = false)
            var origin = 0f
            var dragging = false
            var completed = false
            try {
                while (true) {
                    val event = awaitPointerEvent()
                    val point = event.changes.singleOrNull { it.id == start.id } ?: break
                    if (event.changes.size > 1 || point.isConsumed) break
                    if (!point.pressed) {
                        if (dragging) {
                            completed = true
                            point.consume()
                            finish(abs(point.position.y - origin) > size.height / 6f)
                        }
                        break
                    }
                    val dx = abs(point.position.x - start.position.x)
                    val dy = abs(point.position.y - start.position.y)
                    if (!dragging && dy >= 30.dp.toPx() && dy / 2f > dx) {
                        origin = point.position.y
                        dragging = true
                    }
                    if (dragging) {
                        point.consume()
                        distance(point.position.y - origin)
                    }
                }
            } finally {
                if (dragging && !completed) finish(false)
            }
        }
    }
}
