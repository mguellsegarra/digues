// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.domain

import kotlin.math.*

// Each Markdown cell covers one column and cannot contain a hard paragraph break.
internal data class CellWidth(val column: Int, val padding: Int, val minimum: Int, val natural: Int, val desired: Float) {
    fun widthFor(lines: Int): Int {
        if (lines <= 1 || minimum >= natural || lineCount(natural) > lines) return padding + natural
        var low = minimum
        var high = natural
        while (low < high) {
            val width = (low + high) ushr 1
            if (lineCount(width) <= lines) high = width else low = width + 1
        }
        return padding + low
    }

    private fun lineCount(width: Int): Int = when {
        width <= 0 -> Int.MAX_VALUE
        desired <= width -> 1
        else -> ceil(desired * 1.12f / width).toInt()
    }
}

internal fun tableWidths(cells: List<CellWidth>, columns: Int, available: Int, minimum: Int): IntArray {
    fun widths(lines: Int): IntArray {
        val result = IntArray(columns) { minimum }
        for (cell in cells) result[cell.column] = max(result[cell.column], cell.widthFor(lines))
        return result
    }

    val natural = widths(1)
    if (natural.sum() <= available) return natural
    var result = natural
    for (lines in 2..4) {
        result = widths(lines)
        if (result.sum() <= available) break
    }
    val extra = available - result.sum()
    if (extra > 0) {
        val room = natural.sum() - result.sum()
        if (room > 0) {
            val proportion = min(1f, extra.toFloat() / room)
            for (i in result.indices) result[i] += floor((natural[i] - result[i]) * proportion).toInt()
        }
    }
    return result
}
