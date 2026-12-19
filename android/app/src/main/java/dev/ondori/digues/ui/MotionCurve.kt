// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import androidx.compose.animation.core.Easing
import kotlin.math.abs

/** The same Newton solver is shared by draw-time and Compose transitions. */
internal class MotionCurve(x1: Float, y1: Float, x2: Float, y2: Float) : Easing {
    init { require(x1 in 0f..1f && x2 in 0f..1f) }

    private val cx = 3f * x1
    private val bx = 3f * (x2 - x1) - cx
    private val ax = 1f - cx - bx
    private val cy = 3f * y1
    private val by = 3f * (y2 - y1) - cy
    private val ay = 1f - cy - by

    override fun transform(fraction: Float): Float {
        var t = fraction
        for (i in 1 until 14) {
            val error = t * (cx + t * (bx + t * ax)) - fraction
            if (abs(error) < 1e-3f) break
            t -= error / (cx + t * (2f * bx + 3f * ax * t))
        }
        return t * (cy + t * (by + t * ay))
    }
}

internal val tickEasing = MotionCurve(0f, 0f, .58f, 1f)
internal val DefaultEase = MotionCurve(.25f, .1f, .25f, 1f)
internal val EaseOut = MotionCurve(.23f, 1f, .32f, 1f)
internal val EaseBoth = MotionCurve(.42f, 0f, .58f, 1f)
internal val EaseBack = MotionCurve(.34f, 1.56f, .64f, 1f)
internal val MessageEase = MotionCurve(.19919473f, .01064453f, .27920937f, .9102539f)
internal val WallpaperEase = MotionCurve(.33f, 0f, 0f, 1f)
