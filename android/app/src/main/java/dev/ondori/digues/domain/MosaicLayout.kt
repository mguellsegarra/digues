package dev.ondori.digues.domain

import kotlin.math.*

internal data class MediaSize(val width: Int, val height: Int) {
    val ratio get() = if (width > 0 && height > 0) (width.toFloat() / height).coerceIn(.18f, 6f) else 1f
}

internal data class Tile(val x: Float, val y: Float, val width: Float, val height: Float) {
    val right get() = x + width
    val bottom get() = y + height
}

internal object MosaicLayout {
    fun tiles(sizes: List<MediaSize>, width: Float, height: Float, gap: Float = 2f, minWidth: Float = 68f): List<Tile> {
        require(sizes.size <= 10 && width > gap * 4 && height > gap * 4 && gap >= 0)
        if (sizes.isEmpty()) return emptyList()
        if (sizes.size == 1) return listOf(Tile(0f, 0f, width, height))
        val r = sizes.map { it.ratio }
        val avg = r.average().toFloat()
        val shapes = r.map { if (it > 1.2f) 'w' else if (it < .8f) 'n' else 'q' }.joinToString("")
        val min = minOf(minWidth, (width - 2 * gap) / 3)
        if (r.size <= 4 && r.all { it <= 2f }) {
            val small = compact(r, shapes, avg, width, height, gap, min)
            if (small.all { it.width >= 1 && it.height >= 1 && it.right <= width + .5f && it.bottom <= height + .5f }) return small
        }
        return rows(r, avg, width, gap, min)
    }

    private fun compact(r: List<Float>, shapes: String, avg: Float, w: Float, h: Float, gap: Float, min: Float): List<Tile> {
        val usable = w - gap
        if (r.size == 2) {
            if (shapes == "ww" && avg > 1.4f * w / h && r[1] - r[0] < .2f) {
                val row = floor(minOf(w / r[0], w / r[1], (h - gap) / 2))
                return listOf(Tile(0f, 0f, w, row), Tile(0f, row + gap, w, row))
            }
            val equal = shapes in setOf("ww", "qq")
            val right = if (equal) usable / 2 else floor(minOf(usable / 2, round(usable * r[1] / (r[0] + r[1]))))
            val left = usable - right
            val row = minOf(left / r[0], right / r[1])
            val height = floor(minOf(if (equal) row else round(row), h))
            return listOf(Tile(0f, 0f, left, height), Tile(left + gap, 0f, right, height))
        }
        if (r.size == 3 && shapes.startsWith('n')) {
            val lower = minOf((h - gap) / 2, round(r[1] * usable / (r[1] + r[2])))
            val upper = h - lower - gap
            val right = maxOf(min, minOf(usable / 2, round(minOf(lower * r[2], upper * r[1]))))
            val left = round(minOf(h * r[0], usable - right))
            return listOf(Tile(0f, 0f, left, h), Tile(left + gap, 0f, right, upper),
                Tile(left + gap, upper + gap, right, lower))
        }
        if (r.size == 3) {
            val top = floor(minOf(w / r[0], (h - gap) * .66f))
            val half = usable / 2
            val lower = minOf(h - top - gap, round(minOf(half / r[1], half / r[2])))
            return listOf(Tile(0f, 0f, w, top), Tile(0f, top + gap, half, lower), Tile(half + gap, top + gap, half, lower))
        }
        if (shapes.startsWith('w')) {
            val top = round(minOf(w / r[0], (h - gap) * .66f))
            val natural = round((w - 2 * gap) / (r[1] + r[2] + r[3]))
            val left = maxOf(min, minOf((w - 2 * gap) * .4f, natural * r[1]))
            val right = maxOf(min, (w - 2 * gap) * .33f, natural * r[3])
            val lower = minOf(h - top - gap, natural)
            return listOf(Tile(0f, 0f, w, top), Tile(0f, top + gap, left, lower),
                Tile(left + gap, top + gap, w - left - right - 2 * gap, lower), Tile(w - right, top + gap, right, lower))
        }
        val left = round(minOf(h * r[0], usable * .6f))
        val natural = round((h - 2 * gap) / (1 / r[1] + 1 / r[2] + 1 / r[3]))
        val upper = floor(natural / r[1])
        val middle = floor(natural / r[2])
        val right = maxOf(min, minOf(usable - left, natural))
        val y = upper + middle + 2 * gap
        return listOf(Tile(0f, 0f, left, h), Tile(left + gap, 0f, right, upper),
            Tile(left + gap, upper + gap, right, middle), Tile(left + gap, y, right, h - y))
    }

    private fun rows(ratios: List<Float>, avg: Float, width: Float, gap: Float, min: Float): List<Tile> {
        val ratios = ratios.map { (if (avg > 1.1f) maxOf(1f, it) else minOf(1f, it)).coerceIn(.66667f, 1.7f) }
        fun heights(grouping: List<Int>): List<Float> {
            var index = 0
            return grouping.map { count ->
                val row = ratios.subList(index, index + count)
                index += count
                (width - (count - 1) * gap) / row.sum()
            }
        }
        var best = listOf(ratios.size)
        var score = Float.MAX_VALUE
        fun split(remaining: Int, rows: Int, path: List<Int>) {
            if (remaining == 0) {
                if (rows != path.size) return
                val heights = heights(path)
                var error = abs(heights.sum() + gap * (rows - 1) - width * 4 / 3)
                if (path.zipWithNext().any { it.first > it.second }) error *= 1.5f
                if (heights.min() < min) error *= 1.5f
                if (error < score) { best = path; score = error }
                return
            }
            if (path.size >= rows) return
            val maxCells = if (rows == 3 && path.size == 1 && avg < .85f) 4 else 3
            for (count in 1..minOf(remaining, maxCells)) split(remaining - count, rows, path + count)
        }
        for (rowCount in 2..4) split(ratios.size, rowCount, emptyList())
        val result = mutableListOf<Tile>()
        var y = 0f
        var index = 0
        heights(best).forEachIndexed { row, value ->
            val h = ceil(value)
            val columns = best[row]
            var x = 0f
            repeat(columns) { col ->
                val w = if (col == columns - 1) width - x else round(ratios[index] * value)
                result.add(Tile(x, y, w, h))
                index++
                x += w + gap
            }
            y += h + gap
        }
        return result
    }
}
