// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */

package dev.ondori.digues.ui

import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Shader
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.view.animation.AccelerateDecelerateInterpolator
import android.view.animation.DecelerateInterpolator
import androidx.compose.animation.core.Easing
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.center
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.toSize
import dev.ondori.digues.core.MessageKey
import dev.ondori.digues.domain.Tile
import kotlin.math.*

internal const val ViewerDuration = 200
internal val ViewerEase = Easing(AccelerateDecelerateInterpolator()::getInterpolation)
internal val ZoomEase = Easing(DecelerateInterpolator(1.5f)::getInterpolation)

internal class MediaAnchors {
    val items = mutableMapOf<MessageKey, MediaAnchor>()
    var offset = Offset.Zero
}

internal val LocalMediaAnchors = staticCompositionLocalOf<MediaAnchors?> { null }

internal class MediaAnchor(val corners: Int) {
    var coordinates: LayoutCoordinates? = null
}

internal fun Tile.cornerMask(width: Float, height: Float): Int {
    val l = x < .5f
    val t = y < .5f
    val r = right > width - .5f
    val b = bottom > height - .5f
    return (if (t && l) 1 else 0) or (if (t && r) 2 else 0) or
        (if (b && r) 4 else 0) or (if (b && l) 8 else 0)
}

@Composable
internal fun Modifier.mediaAnchor(key: MessageKey, corners: Int = 0): Modifier {
    val registry = LocalMediaAnchors.current ?: return this
    val anchor = remember(registry, key, corners) { MediaAnchor(corners) }
    DisposableEffect(registry, key, anchor) {
        registry.items[key] = anchor
        onDispose {
            registry.items.remove(key, anchor)
            anchor.coordinates = null
        }
    }
    return onGloballyPositioned { anchor.coordinates = it }
}

internal class ViewerMotion(
    tile: Rect, visible: Rect, page: Size, ratio: Float, private val corners: Int, private val radius: Float
) {
    private val width = max(tile.width, tile.height * ratio)
    private val height = max(tile.height, tile.width / ratio)
    private val startX = tile.center.x - width / 2
    private val startY = tile.center.y - height / 2
    private val endScale = min(page.width / width, page.height / height)
    private val endX = (page.width - width * endScale) / 2f
    private val endY = (page.height - height * endScale) / 2f
    private val edgeX = ((width - tile.width) / 2).toInt().toFloat()
    private val edgeY = ((height - tile.height) / 2).toInt().toFloat()
    private val top = max(edgeY, (visible.top - startY).toInt().toFloat())
    private val bottom = max(edgeY, (startY + height - visible.bottom).toInt().toFloat())

    private val edge = Path()
    private val brush = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val plain = Paint(Paint.FILTER_BITMAP_FLAG)
    private val matrix = Matrix()
    private val source = RectF()
    private val target = RectF(0f, 0f, width, height)
    private val localClip = RectF()
    private val rounded = RectF()
    private val cornersPx = FloatArray(8)
    private var bitmap: Bitmap? = null
    private var originX = 0f
    private var originY = 0f

    val clip = RectF()
    val radii = FloatArray(8)
    var scale = 1f
        private set

    fun draw(canvas: Canvas, image: Bitmap) {
        if (image !== bitmap) {
            bitmap = image
            source.set(0f, 0f, image.width.toFloat(), image.height.toFloat())
            brush.shader = BitmapShader(image, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
        }
        val save = canvas.save()
        canvas.translate(originX, originY)
        canvas.scale(scale, scale)
        canvas.clipRect(localClip)
        if (cornersPx.any { it != 0f }) {
            // Rounding is part of the filtered bitmap draw. A separate path clip leaves jagged corners.
            val factor = max(rounded.width() / source.width(), rounded.height() / source.height())
            matrix.setScale(factor, factor)
            brush.shader.setLocalMatrix(matrix)
            edge.rewind()
            edge.addRoundRect(rounded, cornersPx, Path.Direction.CW)
            edge.close()
            canvas.drawPath(edge, brush)
        } else {
            matrix.setRectToRect(source, target, Matrix.ScaleToFit.FILL)
            canvas.drawBitmap(image, matrix, plain)
        }
        canvas.restoreToCount(save)
    }

    fun update(progress: Float, drag: Float, closing: Boolean) {
        // Interpolate from the same endpoint as the native view to preserve subpixel sampling on return.
        fun between(tile: Float, full: Float) = if (closing) full + (tile - full) * progress
            else tile + (full - tile) * progress
        fun inset(value: Float) = between(value, 0f).toInt().toFloat()
        scale = between(1f, endScale)
        originX = between(startX, endX)
        originY = between(startY, endY + drag)
        val horizontal = inset(edgeX)
        val vertical = inset(edgeY)
        val upper = inset(top)
        val lower = inset(bottom)
        clip.set(originX + horizontal, originY + upper,
            originX + width * scale - horizontal, originY + height * scale - lower)
        localClip.set(horizontal / scale, upper / scale, width - horizontal / scale, height - lower / scale)
        rounded.set(horizontal / scale, vertical / scale, width - horizontal / scale, height - vertical / scale)
        for (i in 0..3) {
            val r = if (corners and (1 shl i) != 0) inset(radius) else 0f
            cornersPx[2 * i] = r
            cornersPx[2 * i + 1] = r
            radii[2 * i] = r * scale
            radii[2 * i + 1] = r * scale
        }
    }
}

@Composable
internal fun ViewerFlight(
    anchors: MediaAnchors, anchor: MediaAnchor, image: Bitmap, ratio: Float, modifier: Modifier,
    closing: Boolean, progress: () -> Float, offset: () -> Float
) {
    Box(modifier.onGloballyPositioned { anchors.offset = it.positionInRoot() }.drawWithCache {
        var motion: ViewerMotion? = null
        onDrawBehind {
            val step = motion ?: run {
                val coords = anchor.coordinates?.takeIf { it.isAttached } ?: return@onDrawBehind
                val full = Rect(coords.positionInRoot() - anchors.offset, coords.size.toSize())
                val visible = coords.boundsInRoot().translate(-anchors.offset)
                if (full.isEmpty || visible.isEmpty) return@onDrawBehind
                ViewerMotion(full, visible, size, ratio, anchor.corners, 13.dp.toPx()).also { motion = it }
            }
            step.update(progress(), offset(), closing)
            drawIntoCanvas { step.draw(it.nativeCanvas, image) }
        }
    })
}

internal fun viewerDragOpacity(width: Float, dy: Float): Float =
    max(127 / 255f, 1f - abs(dy) / max(1f, width / 4f))

internal fun boundedZoom(offset: Offset, viewport: Size, ratio: Float, scale: Float): Offset {
    val w = max(0f, (min(viewport.width, viewport.height * ratio) * scale - viewport.width) / 2f)
    val h = max(0f, (min(viewport.height, viewport.width / ratio) * scale - viewport.height) / 2f)
    return Offset(offset.x.coerceIn(-w, w), offset.y.coerceIn(-h, h))
}
