// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import androidx.compose.animation.core.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*
import androidx.compose.ui.viewinterop.AndroidView
import dev.ondori.digues.R
import dev.ondori.digues.calls.*
import kotlinx.coroutines.*
import org.webrtc.EglBase
import org.webrtc.RendererCommon
import org.webrtc.SurfaceViewRenderer
import kotlin.math.*

internal data class PreviewBounds(val min: Offset, val max: Offset) {
    fun at(relative: Offset) = Offset(min.x + (max.x - min.x) * relative.x, min.y + (max.y - min.y) * relative.y)

    fun relative(point: Offset, previous: Offset) = Offset(
        if (min.x == max.x) previous.x else ((point.x - min.x) / (max.x - min.x)).coerceIn(0f, 1f),
        if (min.y == max.y) previous.y else ((point.y - min.y) / (max.y - min.y)).coerceIn(0f, 1f)
    )

    companion object {
        const val scale = .23f

        fun measure(width: Int, height: Int, camera: IntSize, header: Int, controls: Int, density: Float, progress: Float): PreviewBounds {
            fun dp(v: Int) = ceil(v * density)
            val pad = dp(16)
            val x = max(0, width - camera.width).toFloat()
            val y = max(0, height - camera.height).toFloat()
            val left = min(pad, x * .5f)
            val edge = min(pad, y * .5f)
            val bottom = y - min(y - edge, max(dp(100), controls + pad))
            val top = min(max(dp(60), header + dp(8)), bottom)
            return PreviewBounds(Offset(left, edge + (top - edge) * progress),
                Offset(x - left, (y - edge) + (bottom - y + edge) * progress))
        }
    }
}

@Stable
internal class PreviewPosition {
    private var relative by mutableStateOf(Offset(1f, 1f))
    private var drag by mutableStateOf<Offset?>(null)
    private var restore: Job? = null
    private var current = PreviewBounds(Offset.Zero, Offset.Zero)
    var pressed by mutableStateOf(false)
        private set

    fun place(bounds: PreviewBounds): Offset {
        current = bounds
        return drag ?: bounds.at(relative)
    }

    fun begin() {
        restore?.cancel()
        pressed = true
    }

    fun move(delta: Offset) {
        drag = (drag ?: current.at(relative)) + delta
    }

    fun finish(scope: CoroutineScope, animate: Boolean) {
        pressed = false
        val from = drag ?: return
        relative = current.relative(from, relative)
        val to = current.at(relative)
        if (!animate || from == to) {
            drag = null
            return
        }
        restore = scope.launch {
            animate(0f, 1f, animationSpec = tween(150, easing = DefaultEase)) { t, _ ->
                drag = from + (to - from) * t
            }
            drag = null
        }
    }

    fun resetGesture() {
        restore?.cancel()
        drag = null
        pressed = false
    }
}

@Composable
internal fun CallPanels(
    position: PreviewPosition, progress: State<Float>, call: ActiveCall,
    fullscreenCamera: Boolean, swap: (() -> Unit)?, heading: @Composable () -> Unit, controls: @Composable () -> Unit
) {
    val animate = !LocalStore.current.power.reduceMotion
    val scale = animateFloatAsState(if (position.pressed) 1.05f else 1f,
        if (animate) tween(150, easing = DefaultEase) else snap(), label = "camera")
    val scope = rememberCoroutineScope()
    val onTap by rememberUpdatedState(swap)
    val swapLabel = s(R.string.android_swap_videos)
    val egl = call.egl
    val rtc = call.rtc
    Layout(modifier = Modifier.fillMaxSize(), content = {
        Box(Modifier.fillMaxWidth()) { heading() }
        Box(Modifier.fillMaxWidth()) { controls() }
        if (call.camera && egl != null && rtc != null) {
            DisposableEffect(position) { onDispose { position.resetGesture() } }
            val semantics = if (swap == null) Modifier else Modifier.semantics {
                role = Role.Button
                contentDescription = swapLabel
                onClick { swap(); true }
            }
            val drag = Modifier.then(semantics).pointerInput(position, animate) {
                awaitEachGesture {
                    val down = awaitFirstDown()
                    down.consume()
                    position.begin()
                    val time = down.uptimeMillis
                    var origin = down.position
                    var moving = false
                    var pointer = down.id
                    while (true) {
                        val event = awaitPointerEvent()
                        val change = event.changes.firstOrNull { it.id == pointer } ?: break
                        if (!change.pressed) {
                            val other = event.changes.firstOrNull { it.pressed }
                            if (other != null) {
                                moving = true
                                pointer = other.id
                                origin = other.position
                                continue
                            }
                            if (!moving && !change.isConsumed && change.uptimeMillis - time < 200) onTap?.invoke()
                            change.consume()
                            break
                        }
                        if (!moving && (change.position - origin).getDistance() > viewConfiguration.touchSlop) {
                            moving = true
                        } else if (moving) {
                            position.move(change.position - change.previousPosition)
                        }
                        change.consume()
                    }
                    position.finish(scope, animate)
                }
            }
            Box {
                VideoSurface(egl, if (fullscreenCamera) rtc.remote else rtc.local, true,
                    !fullscreenCamera && call.front, Modifier.fillMaxSize())
                Box(Modifier.matchParentSize().then(drag))
            }
        }
    }) { parts, constraints ->
        val width = constraints.maxWidth
        val height = constraints.maxHeight
        val loose = constraints.copy(minHeight = 0)
        val header = parts[0].measure(loose)
        val buttons = parts[1].measure(loose)
        val camera = parts.getOrNull(2)?.let { item ->
            val w = max(1, (width * PreviewBounds.scale).toInt())
            val h = max(1, (height * PreviewBounds.scale).toInt())
            val room = (height - buttons.height - header.height - 24.dp.roundToPx()).coerceAtLeast(1)
            val fit = (room.toFloat() / h).coerceIn(.45f, 1f)
            item.measure(Constraints.fixed(max(1, (w * fit).roundToInt()), max(1, (h * fit).roundToInt())))
        }
        val pad = 10.dp.roundToPx()
        val cameraSize = camera?.let { IntSize(it.width, it.height) }
        layout(width, height) {
            val t = progress.value
            if (t > 0) {
                header.placeWithLayer(0, 0) { alpha = t; translationY = -pad * (1f - t) }
                buttons.placeWithLayer(0, height - buttons.height) { alpha = t; translationY = pad * (1f - t) }
            }
            if (camera != null && cameraSize != null) {
                val point = position.place(PreviewBounds.measure(width, height, cameraSize, header.height, buttons.height, density, t))
                camera.placeWithLayer(0, 0) {
                    translationX = point.x
                    translationY = point.y
                    scaleX = scale.value
                    scaleY = scale.value
                }
            }
        }
    }
}

@Composable
internal fun VideoSurface(egl: EglBase.Context, sink: FrameSink, floating: Boolean, mirror: Boolean, modifier: Modifier) {
    AndroidView(factory = { context ->
        CallRenderer(context).apply {
            importantForAccessibility = android.view.View.IMPORTANT_FOR_ACCESSIBILITY_NO
            setZOrderMediaOverlay(floating)
            if (floating) {
                val corner = 4f * resources.displayMetrics.density
                outlineProvider = object : android.view.ViewOutlineProvider() {
                    override fun getOutline(view: android.view.View, outline: android.graphics.Outline) {
                        outline.setRoundRect(0, 0, view.width, view.height, corner)
                    }
                }
                clipToOutline = true
            }
            init(egl, null)
            setScalingType(RendererCommon.ScalingType.SCALE_ASPECT_FILL)
            // Keep the EGL buffer the size of its view when camera and remote aspect ratios swap.
            setEnableHardwareScaler(false)
        }
    }, modifier = modifier, update = { it.connect(sink, mirror) }, onRelease = { it.disconnect() })
}

private class CallRenderer(context: android.content.Context) : SurfaceViewRenderer(context) {
    private var source: FrameSink? = null

    fun connect(sink: FrameSink, mirror: Boolean) {
        setMirror(mirror)
        if (source !== sink) {
            source?.detach(this)
            source = sink
            sink.attach(this)
        }
    }

    fun disconnect() {
        source?.detach(this)
        source = null
        release()
    }
}
