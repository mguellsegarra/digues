// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.domain

import kotlin.math.ceil
import kotlin.math.roundToInt

internal data class MainTabSizes(val textSize: Int, val widths: List<Int>) {
    companion object {
        private val passes = listOf(12 to 16, 12 to 8, 10 to 4)

        fun measure(available: Int, density: Float, labelWidths: (Int) -> List<Float>): MainTabSizes {
            fun dp(value: Int) = ceil(value * density).toInt()
            val space = available.coerceIn(0, dp(320))
            var font = 0
            var widths = emptyList<Float>()
            var values = emptyList<Float>()
            for ((size, padding) in passes) {
                if (font != size) {
                    font = size
                    widths = labelWidths(size)
                }
                values = widths.map { it + dp(padding) * 2 }
                if (values.sum() <= space) break
            }
            if (values.isEmpty()) return MainTabSizes(font, emptyList())
            val sum = values.sum()
            val average = space / values.size
            val small = values.count { it <= average }
            val extra = (space - sum).coerceAtLeast(0f) / (if (small == 0) values.size else small)
            val scaled = values.map { width ->
                when {
                    sum > space -> width * space / sum
                    small == 0 || width <= average -> width + extra
                    else -> width
                }.roundToInt()
            }.toMutableList()
            // Rounding three separate widths can otherwise leave a hairline gap at the trailing edge.
            val recipients = scaled.indices.filter { small == 0 || values[it] <= average }
            val i = recipients.maxBy { scaled[it] }
            scaled[i] += space - scaled.sum()
            return MainTabSizes(font, scaled)
        }
    }
}
