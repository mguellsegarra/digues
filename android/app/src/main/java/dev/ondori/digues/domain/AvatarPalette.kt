package dev.ondori.digues.domain

import kotlin.math.abs
import kotlin.math.min

internal data class AvatarGradient(val top: Int, val bottom: Int) {
    companion object {
        private fun pair(top: Int, bottom: Int) = AvatarGradient(top or -0x1000000, bottom or -0x1000000)
        private val day = listOf(
            pair(0xff845e, 0xd45246), pair(0xfebb5b, 0xf68136), pair(0xb694f9, 0x6c61df),
            pair(0x9ad164, 0x46ba43), pair(0x5bcbe3, 0x359ad4), pair(0x50a5e6, 0x408acf), pair(0xff8aac, 0xd95574)
        )
        private val night = day.toMutableList().apply {
            this[0] = pair(0xdc805b, 0xd9614f)
            this[1] = pair(0xf2bc64, 0xe58943)
            this[5] = pair(0x5caffa, 0x408acf)
        }

        // Match the hue boundaries of the shared palette so the same key keeps its colour across clients.
        private val hues = intArrayOf(0xff516a, 0xffa85c, 0x665fff, 0x54cb68, 0x4acccd, 0x2a9ef1, 0xd669ed).map(::hue)
        private fun hue(rgb: Int): Float {
            val r = rgb shr 16 and 255
            val g = rgb shr 8 and 255
            val b = rgb and 255
            val high = maxOf(r, g, b)
            val delta = (high - minOf(r, g, b)).toFloat()
            if (delta == 0f) return 0f
            val h = when (high) {
                r -> (g - b) / delta
                g -> 2f + (b - r) / delta
                else -> 4f + (r - g) / delta
            }
            return if (h < 0f) h + 6f else h
        }

        fun peer(color: String?, fallback: Int, dark: Boolean): AvatarGradient {
            val rgb = color?.removePrefix("#")?.takeIf { it.length == 6 }?.toIntOrNull(16)
            val index = if (rgb == null) Math.floorMod(fallback, hues.size) else {
                val target = hue(rgb)
                hues.indices.minBy { val d = abs(target - hues[it]); min(d, 6f - d) }
            }
            return (if (dark) night else day)[index]
        }
    }
}
