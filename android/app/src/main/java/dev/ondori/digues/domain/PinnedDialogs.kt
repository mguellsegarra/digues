package dev.ondori.digues.domain

import dev.ondori.digues.core.ChatListItem

internal fun List<ChatListItem>.pinIds(): List<Long> = mapNotNull { if (it.isPinned) it.id else null }

internal fun List<ChatListItem>.orderedPins(order: List<Long>): List<ChatListItem> {
    if (order.isEmpty()) return this
    val rank = order.distinct().withIndex().associate { it.value to it.index }
    // A pin from another device stays above the local order, in the order supplied by core.
    val pins = filter(ChatListItem::isPinned).sortedBy { rank[it.id] ?: -1 }.iterator()
    return map { if (it.isPinned) pins.next() else it }
}

// A folder may only move the pins it displays. Keep the others in the same slots.
internal fun List<Long>.changeVisiblePins(before: List<Long>, after: List<Long>): List<Long>? {
    if (before == after || before.size != after.size) return null
    val visible = before.toSet()
    if (visible.size != before.size || visible != after.toSet() || filter { it in visible } != before) return null
    val moved = after.iterator()
    return map { if (it in visible) moved.next() else it }
}

internal fun ProfileOptions.afterPinAction(operation: DialogOperation, successful: List<Long>): ProfileOptions {
    if (pinnedOrder.isEmpty() || successful.isEmpty()) return this
    val remaining = pinnedOrder - successful.toSet()
    return when (operation) {
        DialogOperation.Pin -> copy(pinnedOrder = successful.distinct() + remaining)
        DialogOperation.Unpin, DialogOperation.Delete -> copy(pinnedOrder = remaining)
        else -> this
    }
}
