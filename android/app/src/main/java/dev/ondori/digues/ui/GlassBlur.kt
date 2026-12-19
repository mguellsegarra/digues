// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.os.Build
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.CacheDrawScope
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlurEffect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TileMode
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import kotlin.math.roundToInt

private const val glassScale = 4f
private const val sigmaScale = .57735f

internal fun scaledBlurRadius(radius: Float, scale: Float): Float =
    maxOf(1f, ((sigmaScale * radius + .5f) / scale - .5f) / sigmaScale)

private fun CacheDrawScope.prepare(layer: GraphicsLayer, radius: Dp): IntSize {
    val bounds = IntSize(maxOf(1, (size.width / glassScale).roundToInt()), maxOf(1, (size.height / glassScale).roundToInt()))
    val restoreX = size.width / bounds.width
    val restoreY = size.height / bounds.height
    layer.apply {
        pivotOffset = Offset.Zero
        scaleX = restoreX
        scaleY = restoreY
        clip = true
        renderEffect = BlurEffect(
            scaledBlurRadius(radius.toPx(), restoreX),
            scaledBlurRadius(radius.toPx(), restoreY),
            TileMode.Clamp
        )
    }
    return bounds
}

internal fun Modifier.menuBlur(radius: Dp): Modifier {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return this
    return drawWithCache {
        if (size.isEmpty()) return@drawWithCache onDrawWithContent { drawContent() }
        val layer = obtainGraphicsLayer()
        val bounds = prepare(layer, radius)
        onDrawWithContent {
            layer.record(size = bounds) {
                scale(1f / layer.scaleX, 1f / layer.scaleY, Offset.Zero) { this@onDrawWithContent.drawContent() }
            }
            drawLayer(layer)
        }
    }
}

internal fun Modifier.glassBlur(
    source: GraphicsLayer, base: Color, radius: Dp, band: GraphicsLayer? = null, origin: () -> Offset
): Modifier = drawWithCache {
    if (size.isEmpty()) return@drawWithCache onDrawBehind { }
    val glass = band ?: obtainGraphicsLayer()
    val bounds = prepare(glass, radius)
    onDrawBehind {
        val offset = origin()
        glass.record(size = bounds) {
            drawRect(base)
            scale(1f / glass.scaleX, 1f / glass.scaleY, Offset.Zero) {
                translate(offset.x, offset.y) { drawLayer(source) }
            }
        }
        if (band == null) drawLayer(glass)
    }
}
