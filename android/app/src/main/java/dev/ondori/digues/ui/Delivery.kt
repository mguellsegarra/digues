// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


/*
 * This is the source code of Telegram for Android v. 1.3.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */

package dev.ondori.digues.ui

import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import dev.ondori.digues.R
import kotlin.math.ceil

internal data class CheckPositions(val single: Int, val double: Int, val shift: Int) {
    companion object {
        fun at(density: Float, bubble: Boolean, media: Boolean): CheckPositions {
            fun px(dp: Float) = ceil(dp * density).toInt()
            if (!bubble) return CheckPositions(0, px(5.5f), px(4f))
            if (media) return CheckPositions(0, px(28.3f) - px(23.5f), px(4.8f))
            return CheckPositions(px(18.5f) - px(18f), px(22.5f) - px(18f), px(4f))
        }
    }
}

internal fun deliveryDuration(bubble: Boolean, shift: Boolean) = if (bubble && !shift) 150 else 220

@Composable
internal fun Delivery(
    state: Int, color: Color, inBubble: Boolean = false, media: Boolean = false,
    animate: Boolean = !LocalStore.current.power.reduceMotion
) {
    val spoken = s(when (state) {
        20 -> R.string.d_sending
        24 -> R.string.d_not_sent_cd5f943d
        26 -> R.string.d_delivered
        28 -> R.string.d_delivery_read
        else -> return
    })
    var previous by remember(inBubble, media, animate) { mutableIntStateOf(state) }
    val start = previous
    val moving = start == 26 && state == 28
    val progress = if (animate && start != state) key(state, start) {
        val value = remember { Animatable(0f) }
        LaunchedEffect(value) {
            value.animateTo(1f, tween(deliveryDuration(inBubble, moving), easing = DefaultEase))
            previous = state
        }
        value
    } else null
    val elapsed = if (animate && (state == 20 || start == 20)) {
        rememberInfiniteTransition(label = "pending").animateFloat(0f, 4500f,
            infiniteRepeatable(tween(4500, easing = LinearEasing)), label = "clock")
    } else null
    val check = if (start >= 26 || state >= 26) rememberArtwork(
        if (inBubble) R.drawable.msg_check_s else R.drawable.list_check
    ) else null
    val half = if (start == 28 || state == 28) rememberArtwork(when {
        !inBubble -> R.drawable.list_halfcheck
        media -> R.drawable.msg_halfcheck_s
        else -> R.drawable.msg_halfcheck
    }) else null
    val failure = if (start == 24 || state == 24) rememberArtwork(R.drawable.msg_warning) else null
    val density = androidx.compose.ui.platform.LocalDensity.current.density
    val tint = remember(color, density) { DeliveryPaint(color) }
    val positions = remember(density, inBubble, media) { CheckPositions.at(density, inBubble, media) }
    val width = if (inBubble) 16.5.dp else 19.5.dp
    Canvas(Modifier.size(width, 14.dp).semantics { contentDescription = spoken }) {
        fun glyph(status: Int, fraction: Float, slide: Boolean) {
            if (fraction == 0f && !slide) return
            val scale = .5f + .5f * fraction
            val pivot = Offset(size.width - ceil(6f * this.density), center.y)
            when (status) {
                20 -> scale(scale, scale, pivot) {
                    pendingClock(pivot, elapsed?.value ?: 0f, color.copy(alpha = color.alpha * fraction))
                }
                24 -> scale(scale, scale, pivot) {
                    failureBadge(failure, fraction, true)
                }
                else -> {
                    drawChecks(check, half, positions, tint, status == 28, slide, fraction, inBubble)
                }
            }
        }
        val value = progress?.value ?: 1f
        if (!moving && value < 1f) glyph(start, 1f - value, false)
        glyph(state, value, moving)
    }
}

internal class DeliveryPaint(color: Color) {
    // The list scales its first tick around the last bounds of the half tick, local to this row.
    var partialCenterY = 0f
    private val bounds = android.graphics.Rect()
    private val brush = android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG or android.graphics.Paint.DITHER_FLAG)
        .apply { colorFilter = android.graphics.PorterDuffColorFilter(color.toArgb(), android.graphics.PorterDuff.Mode.SRC_IN) }

    fun draw(canvas: Canvas, image: ImageBitmap, origin: Offset, alpha: Int) {
        val x = origin.x.toInt()
        val y = origin.y.toInt()
        bounds.set(x, y, x + image.width, y + image.height)
        brush.alpha = alpha
        canvas.nativeCanvas.drawBitmap(image.asAndroidBitmap(), null, bounds, brush)
    }
}

internal fun DrawScope.drawChecks(
    check: ImageBitmap?, half: ImageBitmap?, positions: CheckPositions, tint: DeliveryPaint,
    read: Boolean, slide: Boolean, fraction: Float, bubble: Boolean
) {
    val scale = .5f + .5f * fraction
    val opacity = (fraction * 255f).toInt()
    fun origin(icon: ImageBitmap, gap: Int = 0) = Offset(size.width - icon.width - gap,
        ((size.height.toInt() - icon.height) shr 1).toFloat())
    fun centerOf(icon: ImageBitmap, origin: Offset) = origin + Offset((icon.width shr 1).toFloat(), (icon.height shr 1).toFloat())
    fun DrawScope.paint(image: ImageBitmap, origin: Offset, alpha: Int = 255) {
        tint.draw(drawContext.canvas, image, origin, alpha)
    }
    fun second() {
        if (read && half != null) {
            val at = origin(half)
            val center = centerOf(half, at)
            if (!bubble) tint.partialCenterY = center.y
            scale(scale, scale, center) {
                paint(half, at, if (slide && bubble) 255 else opacity)
            }
        }
    }
    if (!bubble) second()
    if (check != null) {
        val at = origin(check, if (read) positions.double else positions.single)
        if (slide) {
            translate(positions.shift * (1f - fraction), 0f) { paint(check, at) }
        } else if (fraction == 1f) paint(check, at)
        else {
            val pivot = when {
                bubble -> centerOf(check, at)
                read && half != null -> centerOf(half, origin(half))
                else -> centerOf(check, at).copy(y = tint.partialCenterY)
            }
            scale(scale, scale, pivot) { paint(check, at, opacity) }
        }
    }
    if (bubble) second()
}

internal fun DrawScope.pendingClock(at: Offset, elapsed: Float, color: Color) {
    val stroke = ceil(density)
    drawCircle(color, (ceil(12f * density).toInt() shr 1) - ceil(.5f * density), at, style = Stroke(stroke))
    rotate(360f * (elapsed % 1500f) / 1500f, at) {
        drawLine(color, at, at.copy(y = at.y - ceil(3f * density)), stroke, StrokeCap.Round)
    }
    rotate(360f * (elapsed % 4500f) / 4500f, at) {
        drawLine(color, at, at.copy(x = at.x + ceil(2.3f * density)), stroke, StrokeCap.Round)
    }
}

private fun DrawScope.failureBadge(mark: ImageBitmap?, opacity: Float, bubble: Boolean) {
    val fill = if (bubble) Color(0xFFDB3535) else Color(0xFFD55252)
    val radius = if (bubble) ceil(density) else 10.5f * density
    val point = Offset(size.width - size.height, 0f)
    drawRoundRect(fill, point, Size(size.height, size.height), CornerRadius(radius), alpha = opacity)
    if (mark != null) {
        val inset = if (bubble) Offset(ceil(6f * density), ceil(2f * density))
            else Offset(ceil(4.5f * density), ceil(5f * density))
        drawImage(mark, point + inset, alpha = opacity, colorFilter = ColorFilter.tint(Color.White))
    }
}

@Composable
internal fun DeliveryFailure() {
    val spoken = s(R.string.d_not_sent_cd5f943d)
    val sign = rememberArtwork(R.drawable.list_warning_sign)
    Canvas(Modifier.size(20.666.dp).semantics { contentDescription = spoken }) {
        failureBadge(sign, 1f, false)
    }
}
