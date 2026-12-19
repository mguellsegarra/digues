// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.roundToInt

internal class ReactionLayout(private val density: Float) {
    private fun dp(value: Int) = ceil(value * density).toInt()
    val height = dp(26)
    private val gap = dp(4)
    val icon = dp(20)
    val iconStart = dp(8)
    val avatarStart = dp(10) + icon + dp(2)
    val counterStart = iconStart + icon + dp(2)
    val counterMin = dp(12)

    fun width(avatars: Int, counter: Int): Int {
        val base = iconStart + icon + gap
        return when {
            avatars > 0 -> (base + dp(2) + icon + (avatars - 1) * icon * .8f + dp(1)).toInt()
            counter > 0 -> base + counter + dp(8)
            else -> base - dp(1)
        }
    }

    fun arrange(limit: Int, widths: Map<String, Int>): ReactionFrame {
        if (widths.isEmpty()) return ReactionFrame.Empty
        var width = 0
        var x = 0
        var y = 0
        val positions = widths.mapValues { (_, desired) ->
            val w = desired.coerceIn(0, limit)
            if (x + w > limit) {
                x = 0
                y += height + gap
            }
            val slot = ReactionSlot(x.toFloat(), y.toFloat(), w)
            x += w + gap
            width = max(width, x - gap)
            slot
        }
        return ReactionFrame(width, y + height, positions)
    }
}

internal data class ReactionSlot(val x: Float, val y: Float, val width: Int, val alpha: Float = 1f) {
    val scale get() = .5f + .5f * alpha
}

internal class ReactionFrame(val width: Int, val height: Int, val positions: Map<String, ReactionSlot>) {
    fun towards(target: ReactionFrame, fraction: Float): ReactionFrame {
        if (fraction >= 1f) return target
        val t = fraction.coerceAtLeast(0f)
        fun blend(a: Float, b: Float) = b * t + a * (1f - t)
        val frame = buildMap {
            for ((emoji, end) in target.positions) {
                val start = positions[emoji]
                put(emoji, if (start == null) end.copy(alpha = t) else ReactionSlot(
                    blend(start.x, end.x), blend(start.y, end.y), blend(start.width.toFloat(), end.width.toFloat()).toInt(),
                    blend(start.alpha, 1f)
                ))
            }
            for ((emoji, start) in positions) {
                if (emoji !in target.positions) put(emoji, start.copy(alpha = start.alpha * (1f - t)))
            }
        }
        return ReactionFrame(blend(width.toFloat(), target.width.toFloat()).roundToInt(),
            blend(height.toFloat(), target.height.toFloat()).roundToInt(), frame)
    }

    companion object {
        val Empty = ReactionFrame(0, 0, emptyMap())
    }
}

internal data class ReactionFace(val x: Int, val scale: Float = 1f) {
    fun towards(destination: Int?, progress: Float) = if (destination == null) {
        copy(scale = scale * (1f - progress))
    } else {
        ReactionFace((destination * progress + x * (1f - progress)).toInt(), progress + scale * (1f - progress))
    }
}

