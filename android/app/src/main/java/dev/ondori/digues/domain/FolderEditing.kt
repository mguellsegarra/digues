package dev.ondori.digues.domain

import dev.ondori.digues.core.ChatListItem

internal enum class FolderPreset(val key: String, val include: Set<String>, val exclude: Set<String>) {
    Unread("unread", setOf("contacts", "nonContacts", "groups", "channels"), setOf("read", "archived")),
    Personal("personal", setOf("contacts", "nonContacts"), emptySet()),
    Active("unmuted", setOf("unmuted"), setOf("archived")),
    Muted("muted", setOf("muted"), setOf("archived"));

    fun addTo(options: ProfileOptions, title: String): ProfileOptions {
        if (options.folders.any { it.preset == key }) return options
        val folder = Folder(title, include = include, exclude = exclude, preset = key)
        return options.copy(folders = options.folders + folder)
    }
}

internal fun Folder.toggleType(type: String, positive: Boolean): Folder {
    val values = if (positive) include else exclude
    val changed = if (type in values) values - type else values + type
    return if (positive) copy(include = changed) else copy(exclude = changed)
}

internal fun Folder.toggleEntry(chat: Long, positive: Boolean) = when {
    positive && chat in included -> copy(included = included - chat)
    !positive && chat in excluded -> copy(excluded = excluded - chat)
    else -> containing(chat, positive)
}

internal fun Folder.forgetPending(key: String) =
    copy(pendingIncluded = pendingIncluded - key, pendingExcluded = pendingExcluded - key)

internal fun Folder.setMembership(chat: ChatListItem, include: Boolean): Folder {
    val current = forgetPending(chat.folderSyncKey)
    if (include) return current.containing(chat.id, true)
    val cleared = current.copy(included = current.included - chat.id)
    return if (chat.id in current.included && !cleared.matches(chat)) cleared else cleared.containing(chat.id, false)
}

internal fun List<ChatListItem>.forFolderPicker(query: String): List<ChatListItem> {
    val term = query.trim()
    return if (term.isEmpty()) this else filter { SearchText.contains(it.name, term) }
}

internal fun ProfileOptions.reorderFolders(before: List<String>, after: List<String>): ProfileOptions {
    if (before == after || before.size != after.size || before.toSet() != after.toSet()) return this
    val tabs = folderOrder.associateBy { it?.id ?: "main" }
    if (before != tabs.keys.toList()) return this
    return orderFolders(after.map { tabs.getValue(it) })
}
