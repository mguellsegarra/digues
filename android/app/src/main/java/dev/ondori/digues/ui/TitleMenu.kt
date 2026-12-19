// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.window.PopupProperties
import kotlin.math.*

internal data class TitleMenuFrame(val width: Float, val height: Float, val alpha: Float) {
    val progress get() = max(width, height)
}

internal object TitleMenuMotion {
    private fun spring(t: Double, z: Double, period: Double): Float {
        if (t <= 0) return 0f
        val speed = 2 * PI / period
        val damping = sqrt(1 - z * z)
        val angle = speed * damping * t
        return (1 - exp(-z * speed * t) * (cos(angle) + z / damping * sin(angle))).toFloat()
    }

    private fun smooth(from: Float, to: Float, value: Float): Float {
        val x = ((value - from) / (to - from)).coerceIn(0f, 1f)
        return x * x * (3 - 2 * x)
    }

    fun frame(millis: Float, opening: Boolean, start: Float): TitleMenuFrame {
        val t = millis / 1000f
        val width: Float
        val height: Float
        if (opening) {
            width = if (t > .7f) 1f else start + (1f - start) * spring(t.toDouble(), .78, .30)
            height = if (t > .7f) 1f else start + (1f - start) * spring(t - .02, .80, .34)
        } else {
            width = start * (1f - smooth(0f, .17f, t))
            height = start * (1f - smooth(0f, .2f, t))
        }
        val progress = max(width, height)
        val alpha = if (opening) smooth(.25f, .75f, progress) else smooth(.5f, .95f, progress)
        return TitleMenuFrame(width, height, alpha)
    }
}

internal class TitleMenuPosition(private val margin: Int, private val side: Int, private val bottom: Int) : PopupPositionProvider {
    override fun calculatePosition(
        anchorBounds: IntRect, windowSize: IntSize, layoutDirection: LayoutDirection, popupContentSize: IntSize
    ): IntOffset {
        val x = (anchorBounds.center.x - popupContentSize.width / 2f).toInt()
        val left = side - margin
        val right = windowSize.width - popupContentSize.width - left
        val top = min(anchorBounds.top - margin, windowSize.height - bottom - popupContentSize.height + margin)
        return IntOffset(x.coerceIn(left, max(left, right)), top.coerceAtLeast(-margin))
    }
}

private class TitleShape(private val anchor: IntSize, private val frame: TitleMenuFrame) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val w = anchor.width + (size.width - anchor.width) * frame.width
        val h = anchor.height + (size.height - anchor.height) * frame.height
        val radius = anchor.height / 2f
        val r = min(min(w, h) / 2f, radius + (ceil(22 * density.density) - radius) * frame.height.coerceIn(0f, 1f))
        val bounds = Rect((size.width - w) / 2, 0f, (size.width + w) / 2, h)
        return Outline.Rounded(RoundRect(bounds, CornerRadius(r)))
    }
}

@Composable
internal fun TitleMenu(anchor: IntSize, dismiss: () -> Unit, content: @Composable (close: () -> Unit) -> Unit) {
    val density = LocalDensity.current
    val reduced = LocalStore.current.power.reduceMotion
    val rim = glassRim()
    val position = with(density) {
        val bottom = WindowInsets.navigationBars.getBottom(this) + 16.dp.roundToPx()
        remember(density, bottom) { TitleMenuPosition(12.dp.roundToPx(), 8.dp.roundToPx(), bottom) }
    }
    var closing by remember { mutableStateOf(false) }
    var frame by remember { mutableStateOf(TitleMenuMotion.frame(if (reduced) 701f else 0f, true, 0f)) }
    val finish by rememberUpdatedState(dismiss)
    LaunchedEffect(closing, reduced) {
        val from = frame.progress
        val duration = if (closing) 200 else 701
        if (!reduced) animate(0f, duration.toFloat(), animationSpec = tween(duration, easing = LinearEasing)) { ms, _ ->
            frame = TitleMenuMotion.frame(ms, !closing, from)
        }
        if (closing) finish() else frame = TitleMenuFrame(1f, 1f, 1f)
    }
    val close = remember { { closing = true } }
    Popup(position, onDismissRequest = close, properties = PopupProperties(focusable = true, clippingEnabled = false)) {
        Box(Modifier.padding(12.dp)) {
            Box(Modifier.graphicsLayer {
                shape = TitleShape(anchor, frame)
                shadowElevation = 9.dp.toPx()
                clip = true
                alpha = (frame.progress * 2f).coerceIn(0f, 1f)
            }.background(glassTint(colors.surface)).drawWithContent {
                drawContent()
                val outline = TitleShape(anchor, frame).createOutline(size, layoutDirection, this)
                drawOutline(outline, rim, style = Stroke(1.2.dp.toPx()))
            }) {
                Box(Modifier.graphicsLayer {
                    val start = anchor.width / size.width.coerceAtLeast(1f)
                    val scale = max(.3f, start + (1 - start) * frame.width)
                    scaleX = scale
                    scaleY = scale
                    transformOrigin = TransformOrigin(.5f, 0f)
                    alpha = frame.alpha
                }) {
                    content(close)
                }
            }
        }
    }
}
