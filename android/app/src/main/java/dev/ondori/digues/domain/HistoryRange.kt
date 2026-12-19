package dev.ondori.digues.domain

/** Keep the window anchored on a message id so new arrivals do not move a search result. */
internal data class HistoryRange(val focus: Long? = null, val older: Int = 0, val newer: Int = 0) {
    data class Slice(val ids: List<Long>, val hasEarlier: Boolean, val hasLater: Boolean)

    fun slice(ordered: List<Long>, selected: Set<Long> = emptySet()): Slice {
        val anchor = focus?.let(ordered::indexOf) ?: -1
        val count = ordered.size
        var end = if (anchor < 0) count else minOf(count, maxOf(PAGE, anchor + 1 + PAGE * 2 / 3) + newer)
        var start = (end - PAGE - older - if (anchor < 0) 0 else newer).coerceAtLeast(0)
        if (selected.isNotEmpty()) {
            val first = ordered.indexOfFirst { it in selected }
            val last = ordered.indexOfLast { it in selected }
            if (first >= 0) start = minOf(start, first)
            if (last >= 0) end = maxOf(end, last + 1)
        }
        return Slice(ordered.subList(start, end), start > 0, end < count)
    }

    fun earlier() = copy(older = older + PAGE)
    fun later() = copy(newer = newer + PAGE)
    companion object { const val PAGE = 80 }
}
