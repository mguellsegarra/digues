package dev.ondori.digues.domain

import kotlin.math.*

internal data class ImagePoint(val x: Float, val y: Float) {
    fun rotated() = ImagePoint(1f - y, x)
    fun flipped() = ImagePoint(1f - x, y)
    fun clamped() = ImagePoint(x.coerceIn(0f, 1f), y.coerceIn(0f, 1f))
}

internal data class Crop(val left: Float = 0f, val top: Float = 0f, val right: Float = 1f, val bottom: Float = 1f) {
    init { require(left >= 0f && top >= 0f && right <= 1f && bottom <= 1f && right > left && bottom > top) }
    val width get() = right - left
    val height get() = bottom - top
    fun rotated() = Crop(1f - bottom, left, 1f - top, right)
    fun flipped() = Crop(1f - right, top, 1f - left, bottom)

    fun move(dx: Float, dy: Float, edgeX: Int, edgeY: Int, minimumWidth: Float = .08f, minimumHeight: Float = .08f): Crop {
        if (edgeX == 0 && edgeY == 0) {
            val x = dx.coerceIn(-left, 1f - right)
            val y = dy.coerceIn(-top, 1f - bottom)
            return Crop(left + x, top + y, right + x, bottom + y)
        }
        val minX = minOf(minimumWidth, width)
        val minY = minOf(minimumHeight, height)
        return Crop(
            if (edgeX < 0) (left + dx).coerceIn(0f, (right - minX).coerceAtLeast(0f)) else left,
            if (edgeY < 0) (top + dy).coerceIn(0f, (bottom - minY).coerceAtLeast(0f)) else top,
            if (edgeX > 0) (right + dx).coerceIn((left + minX).coerceAtMost(1f), 1f) else right,
            if (edgeY > 0) (bottom + dy).coerceIn((top + minY).coerceAtMost(1f), 1f) else bottom
        )
    }

    companion object {
        fun centered(target: Float, image: Float): Crop {
            require(target > 0f && image > 0f)
            val w = min(1f, target / image)
            val h = min(1f, image / target)
            return Crop((1 - w) / 2, (1 - h) / 2, (1 + w) / 2, (1 + h) / 2)
        }
    }
}

internal enum class PaintTool(val thickness: Float) {
    Pen(.012f), Arrow(.012f), Marker(.045f), Neon(.021f), Blur(.08f), Eraser(.08f), Text(.09f), Sticker(.25f)
}

internal enum class MarkFont { Sans, Serif, Monospace }

internal data class PhotoMark(
    val tool: PaintTool, val color: Int, val points: List<ImagePoint>, val label: String = "",
    val sticker: String? = null, val weight: Float = 1f,
    val rotation: Float = 0f, val mirror: Boolean = false, val font: MarkFont = MarkFont.Sans, val framed: Boolean = false,
    val lineWidth: Int = 65536
) {
    val movable get() = tool == PaintTool.Text || tool == PaintTool.Sticker
    val scale get() = tool.thickness * weight
    val minimumScale get() = if (tool == PaintTool.Text) min(.025f, scale) else .025f
    fun positioned(center: ImagePoint, factor: Float, degrees: Float): PhotoMark {
        if (!movable || !factor.isFinite() || factor <= 0f || !degrees.isFinite() ||
            !center.x.isFinite() || !center.y.isFinite()) return this
        return copy(points = listOf(center.clamped()), weight = (scale * factor).coerceIn(minimumScale, 1.5f) / tool.thickness,
            rotation = degrees % 360f)
    }
    fun rotated() = copy(points = points.map(ImagePoint::rotated),
        rotation = if (movable) (rotation + 90f) % 360f else rotation)
    fun flipped() = copy(points = points.map(ImagePoint::flipped),
        rotation = if (movable && rotation != 0f) -rotation else rotation, mirror = if (movable) !mirror else mirror)
}

internal data class PhotoEdit(
    val turns: Int = 0, val flip: Boolean = false, val crop: Crop = Crop(),
    val brightness: Float = 0f, val contrast: Float = 1f, val saturation: Float = 1f,
    val marks: List<PhotoMark> = emptyList(), val lockedRatio: CropRatio? = null
) {
    val changed: Boolean get() = turns != 0 || flip || crop != Crop() || brightness != 0f ||
        contrast != 1f || saturation != 1f || marks.isNotEmpty()

    fun rotate() = copy(turns = (turns + 1) % 4, crop = crop.rotated(),
        marks = marks.map(PhotoMark::rotated), lockedRatio = lockedRatio?.rotated())
    fun mirror() = copy(turns = (4 - turns) % 4, flip = !flip, crop = crop.flipped(),
        marks = marks.map(PhotoMark::flipped))
    fun replacing(index: Int, mark: PhotoMark) = copy(marks = marks.toMutableList().apply { set(index, mark) })
    fun without(index: Int) = copy(marks = marks.toMutableList().apply { removeAt(index) })
    fun aspect(width: Int, height: Int): Float =
        if (turns % 2 == 0) width.toFloat() / height else height.toFloat() / width
}
