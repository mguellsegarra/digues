// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.domain

import kotlin.math.*

internal data class FolderSlot(
    val left: Int, val width: Int, val title: Int, val counter: Int, val padding: Int
) {
    val right get() = left + width
    val labelStart get() = left + (width - title - padding) * .5f
}

internal data class FolderStrip(val slots: List<FolderSlot>, val compact: Boolean, val edge: Int) {
    companion object {
        fun measure(width: Int, density: Float, titles: List<Int>, shortTitle: Int, counters: List<Int>, all: Int = 0): FolderStrip {
            require(all in titles.indices && titles.size == counters.size)
            fun dp(value: Float) = ceil(value * density).toInt()
            val edge = dp(11.5f)
            val available = width - 2 * edge
            val fixed = dp(24f)
            val measures = titles.mapIndexed { index, title ->
                val counter = if (counters[index] == 0) 0 else max(dp(7.333f), counters[index]) + dp(10f)
                val padding = if (counter > 0) counter + dp(-2f) else 0
                FolderSlot(0, max(dp(16f), title + padding) + fixed, title, counter, padding)
            }.toMutableList()
            var total = measures.sumOf { it.width }
            val compact = total > available
            if (compact) {
                val first = measures[all]
                val smaller = max(dp(16f), shortTitle + first.padding) + fixed
                total += smaller - first.width
                measures[all] = first.copy(width = smaller, title = shortTitle)
            }
            val extra = max(0, (available - total) / titles.size)
            var cursor = edge
            val slots = measures.map { item ->
                item.copy(left = cursor, width = item.width + extra).also { cursor += it.width }
            }
            return FolderStrip(slots, compact, edge)
        }
    }
}

internal object FolderMotion {
    fun rowGesture(
        x: Float, width: Float, density: Float, folders: Boolean, open: Boolean,
        leftInset: Int = 0, rightInset: Int = 0
    ): Boolean {
        if (!folders || open) return true
        val edge = (width / 10f).coerceIn(24f * density, 44f * density)
        // Keep the grab area inside Android's Back gesture, leaving the middle for paging.
        return x < min(width * .28f, edge + leftInset) || x > width - min(width * .28f, edge + rightInset)
    }

    fun target(start: Int, page: Float, velocity: Float, count: Int): Int {
        val delta = page - start
        return when {
            abs(delta) >= 1f -> page.roundToInt()
            abs(delta) >= 1f / 3 -> start + delta.sign.toInt()
            abs(velocity) >= 3500 -> start + velocity.sign.toInt()
            else -> start
        }.coerceIn(0, max(0, count - 1))
    }

    fun snapDuration(pageWidth: Int, remaining: Float, velocity: Float): Int {
        if (pageWidth <= 0) return 0
        val halfWidth = pageWidth / 2
        val delta = abs(remaining) / pageWidth
        val ratio = min(1f, delta)
        val influence = sin((ratio - .5f) * .47123894f)
        val distance = halfWidth + halfWidth * influence
        val duration = if (abs(velocity) > 0f) 4 * (1000f * abs(distance / velocity)).roundToInt()
            else ((delta + 1f) * 100f).toInt()
        return duration.coerceIn(150, 600)
    }

    fun ease(progress: Float): Float {
        val t = progress - 1f
        return t * t * t * t * t + 1f
    }

    fun canReveal(pulled: Float, height: Float, elapsedMillis: Long) =
        height > 0f && pulled >= height * .85f && elapsedMillis >= 200L
}
