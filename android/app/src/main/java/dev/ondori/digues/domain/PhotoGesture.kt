// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.domain

import kotlin.math.*

internal enum class PhotoHandle { Left, Right, Body }

internal data class MarkBounds(
    val x: Float, val y: Float, val halfWidth: Float, val halfHeight: Float, val angle: Float,
    val sticker: Boolean
) {
    fun handle(px: Float, py: Float, density: Float, selected: Boolean): PhotoHandle? {
        val a = angle * (PI.toFloat() / 180f)
        val dx = (px - x) * cos(a) + (py - y) * sin(a)
        val dy = (py - y) * cos(a) - (px - x) * sin(a)
        val reach = 19.5f * density
        if (selected && abs(dy) < reach && abs(abs(dx) - halfWidth) < reach) {
            return if (dx < 0f) PhotoHandle.Left else PhotoHandle.Right
        }
        val minimum = 22f * density
        val inside = if (sticker) hypot(dx, dy) <= max(minimum, halfWidth)
            else abs(dx) <= max(minimum, halfWidth) && abs(dy) <= max(minimum, halfHeight)
        return PhotoHandle.Body.takeIf { inside }
    }
}

internal class PhotoGesture(
    private val initial: PhotoMark, private val width: Float, private val height: Float
) {
    private var point = initial.points.first()
    private var scale = 1f
    private var dx = 0f
    private var dy = 0f
    private var moved = false
    var angle = initial.rotation
        private set
    var snapped: Float? = null
        private set
    val nearAngle: Float? get() {
        val target = (angle / 90f).roundToInt() * 90f
        return target.takeIf { abs(it - angle) < 4f && snapped == null }
    }

    val mark get() = initial.positioned(point, scale, snapped ?: angle)

    fun snap(target: Float): Boolean {
        if (nearAngle != target) return false
        snapped = target
        return true
    }

    fun move(x: Float, y: Float, multitouch: Boolean) {
        if (!x.isFinite() || !y.isFinite()) return
        dx += x
        dy += y
        if (multitouch || hypot(dx, dy) > (if (moved) 6f else 16f)) {
            point = ImagePoint(point.x + dx / width, point.y + dy / height).clamped()
            dx = 0f
            dy = 0f
            moved = true
        }
    }

    fun transform(zoom: Float, degrees: Float, multitouch: Boolean) {
        if (zoom > 0f && zoom.isFinite()) {
            scale = (scale * zoom).coerceIn(.025f / initial.scale, 1.5f / initial.scale)
        }
        if (degrees.isFinite()) angle += degrees
        if (multitouch || snapped?.let { abs(angle - it) >= 12f } == true) snapped = null
    }

    fun dragHandle(oldX: Float, oldY: Float, x: Float, y: Float) {
        val cx = point.x * width
        val cy = point.y * height
        val d = hypot(x - cx, y - cy)
        val previous = hypot(oldX - cx, oldY - cy)
        if (d < 1f || previous < 1f) return
        val difference = atan2(y - cy, x - cx) - atan2(oldY - cy, oldX - cx)
        val delta = atan2(sin(difference), cos(difference)) * (180f / PI.toFloat())
        transform(d / previous, delta, false)
    }
}
