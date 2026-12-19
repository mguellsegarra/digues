// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import kotlin.math.ceil
import kotlin.math.min

/** The cell already reserves the outer shadow padding and the grouped cell's missing tail. */
internal data class BubbleShape(
    val right: Boolean, val above: Boolean, val below: Boolean, val radius: Float, val mediaOnly: Boolean = false
) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline =
        Outline.Generic(contour(size, density.density))

    fun contour(size: Size, density: Float): Path {
        fun dp(value: Float) = ceil(density * value)
        val padding = dp(2f)
        val small = dp(6f)
        val media = mediaOnly || below
        val w = size.width
        val h = size.height
        val edge = w + padding - if (media) padding + small else dp(8f)
        val far = minOf(dp(radius), ((h.toInt() + padding.toInt()) shr 1).toFloat(), edge * .5f).coerceAtLeast(0f)
        val near = min(far, dp(min(6f, radius)))
        val top = if (above) near else far
        val bottom = if (below) near else far
        val path = Path()
        fun x(at: Float) = if (right) at else w - at
        fun arc(left: Float, top: Float, end: Float, bottom: Float, start: Float, sweep: Float) {
            if (right) path.arcTo(Rect(left, top, end, bottom), start, sweep, false)
            else path.arcTo(Rect(w - end, top, w - left, bottom), (540f - start) % 360f, -sweep, false)
        }
        path.moveTo(x(if (media) edge + padding - dp(8f) - far else w + padding - dp(2.6f)), h)
        path.lineTo(x(far), h)
        arc(0f, h - far * 2, far * 2, h, 90f, 90f)
        path.lineTo(x(0f), far)
        arc(0f, 0f, far * 2, far * 2, 180f, 90f)
        path.lineTo(x(edge - top), 0f)
        arc(edge - top * 2, 0f, edge, top * 2, 270f, 90f)
        if (media) {
            path.lineTo(x(edge), h - bottom)
            arc(edge - bottom * 2, h - bottom * 2, edge, h, 0f, 90f)
        } else {
            path.lineTo(x(edge), h - small - dp(3f))
            arc(edge, h - small * 2 - dp(9f), w + padding - dp(7f) + small * 2, h - dp(1f), 180f, -83f)
        }
        path.close()
        return path
    }
}
