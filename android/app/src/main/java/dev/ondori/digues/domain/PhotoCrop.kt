// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.domain

import kotlin.math.*

internal data class CropRatio(val x: Int, val y: Int) {
    val label: String get() = "$x:$y"
    fun value(aspect: Float) = if (this == Original) aspect else x.toFloat() / y
    fun rotated() = if (x != y) CropRatio(y, x) else this

    companion object {
        val Original = CropRatio(0, 0)
        val Square = CropRatio(1, 1)
        private val wide = listOf(Original, Square, CropRatio(3, 2), CropRatio(5, 3), CropRatio(4, 3),
            CropRatio(5, 4), CropRatio(7, 5), CropRatio(16, 9))
        private val tall = wide.map(CropRatio::rotated)
        fun choices(landscape: Boolean) = if (landscape) wide else tall
    }
}

internal fun PhotoEdit.lockCrop(ratio: CropRatio, aspect: Float): PhotoEdit =
    if (lockedRatio == ratio) copy(lockedRatio = null)
    else copy(crop = Crop.centered(ratio.value(aspect), aspect), lockedRatio = ratio)

internal fun Crop.grip(x: Float, y: Float, w: Float, h: Float, reach: Float): Pair<Int, Int>? {
    if (x !in left * w - reach..right * w + reach || y !in top * h - reach..bottom * h + reach) return null
    fun edge(position: Float, low: Float, high: Float): Int {
        val a = abs(position - low)
        val b = abs(position - high)
        return when {
            a <= reach && a <= b -> -1
            b <= reach -> 1
            else -> 0
        }
    }
    return edge(x, left * w, right * w) to edge(y, top * h, bottom * h)
}

internal fun PhotoEdit.dragCrop(
    dx: Float, dy: Float, edgeX: Int, edgeY: Int, w: Float, h: Float, minimum: Float
): Crop = with(crop) {
    if (!dx.isFinite() || !dy.isFinite() || w <= 0f || h <= 0f) return crop
    if (lockedRatio == null || edgeX == 0 && edgeY == 0)
        return move(dx / w, dy / h, edgeX, edgeY, minimum / w, minimum / h)

    // The dominant pixel movement drives a corner. The opposite edge stays anchored.
    val byWidth = edgeY == 0 || edgeX != 0 && abs(dx) > abs(dy)
    val ratio = if (byWidth) 1f + edgeX * dx / (width * w) else 1f + edgeY * dy / (height * h)
    val floor = min(1f, max(minimum / (width * w), minimum / (height * h)))
    val limit = min((if (edgeX < 0) right else 1f - left) / width, (if (edgeY < 0) bottom else 1f - top) / height)
    val scale = ratio.coerceIn(floor, max(1f, limit))
    if (scale == 1f) return crop
    return Crop(
        if (edgeX < 0) max(0f, right - width * scale) else left,
        if (edgeY < 0) max(0f, bottom - height * scale) else top,
        if (edgeX >= 0) min(1f, left + width * scale) else right,
        if (edgeY >= 0) min(1f, top + height * scale) else bottom
    )
}

internal fun Crop.pinch(
    zoom: Float, focus: ImagePoint, pan: ImagePoint, w: Float, h: Float, minimum: Float
): Crop {
    if (!zoom.isFinite() || zoom <= 0f || !focus.x.isFinite() || !focus.y.isFinite() ||
        !pan.x.isFinite() || !pan.y.isFinite() || w <= 0f || h <= 0f) return this
    val scale = (1f / zoom).coerceIn(min(1f, max(minimum / (width * w), minimum / (height * h))), 1f / max(width, height))
    val dw = min(1f, width * scale)
    val dh = min(1f, height * scale)
    val x = (focus.x + (left - focus.x) * scale - pan.x).coerceIn(0f, 1f - dw)
    val y = (focus.y + (top - focus.y) * scale - pan.y).coerceIn(0f, 1f - dh)
    return Crop(x, y, min(1f, x + dw), min(1f, y + dh))
}
