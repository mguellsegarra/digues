package dev.ondori.digues.domain

import dev.ondori.digues.R
import dev.ondori.digues.core.ChatListItem
import java.security.MessageDigest
import java.util.Locale
import java.util.UUID
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

internal enum class FolderTint(val day: Long, val night: Long, val title: Int) {
    Blue(0xFF007AFF, 0xFF3D9AF5, R.string.d_blue),
    Green(0xFF34C759, 0xFF46D160, R.string.d_green),
    Orange(0xFFFF9500, 0xFFFF9F0A, R.string.d_orange),
    Red(0xFFFF3B30, 0xFFFF5147, R.string.d_red),
    Purple(0xFFAF52DE, 0xFFBF66EE, R.string.d_purple),
    Cyan(0xFF30B0C7, 0xFF40C4DC, R.string.d_cyan),
    Pink(0xFFE6397A, 0xFFFF4D80, R.string.d_pink)
}

@Serializable
internal data class FolderLink(val tree: String, val file: String, val lastRevision: Double? = null)

internal const val folderFileLimit = 2 * 1024 * 1024

internal fun folderFileName(address: String): String {
    val normalized = address.trim().lowercase(Locale.ROOT)
    require(normalized.isNotEmpty())
    val digest = MessageDigest.getInstance("SHA-256").digest(normalized.encodeToByteArray())
    return "profile-" + digest.take(16).joinToString("") { "%02x".format(Locale.ROOT, it) } + ".json"
}

internal fun ProfileOptions.sameFolders(other: ProfileOptions) =
    folders == other.folders && allChatsPosition == other.allChatsPosition && showTags == other.showTags

// JSONEncoder writes Date as fractional seconds from the start of 2001 UTC.
internal fun ProfileOptions.recordFolderEdit(next: ProfileOptions, now: Long): ProfileOptions {
    if (sameFolders(next)) return next
    val date = (now - 978307200000L) / 1000.0
    return next.copy(folderRevision = maxOf(date, Math.nextUp(folderRevision ?: Double.NEGATIVE_INFINITY)))
}

internal val ChatListItem.folderSyncKey get() = when {
    isSelfTalk -> "self"
    isDeviceTalk -> "device"
    else -> chatType.lowercase(Locale.ROOT) + ":" + name.trim().lowercase(Locale.ROOT)
}

internal class FolderPeers(chats: List<ChatListItem>) {
    private val byId = chats.associateBy { it.id }
    private val unique = chats.groupBy { it.folderSyncKey }.mapValues { it.value.singleOrNull()?.id }

    fun keys(ids: Set<Long>, pending: Set<String>): List<String> = buildSet {
        addAll(pending)
        for (id in ids) {
            val key = requireNotNull(byId[id]).folderSyncKey
            require(unique[key] == id)
            add(key)
        }
    }.sorted()

    fun resolve(folder: Folder): Folder {
        fun ids(keys: Set<String>) = keys.mapNotNullTo(mutableSetOf()) { unique[it] }
        fun remaining(keys: Set<String>) = keys.filterTo(mutableSetOf()) { unique[it] == null }
        val include = ids(folder.pendingIncluded)
        val exclude = ids(folder.pendingExcluded)
        return folder.copy(
            included = (folder.included + include) - folder.excluded,
            excluded = (folder.excluded + exclude) - folder.included,
            pendingIncluded = remaining(folder.pendingIncluded),
            pendingExcluded = remaining(folder.pendingExcluded)
        )
    }
}

internal fun ProfileOptions.resolveFolders(chats: List<ChatListItem>): ProfileOptions {
    if (folders.none { it.pendingIncluded.isNotEmpty() || it.pendingExcluded.isNotEmpty() }) return this
    val peers = FolderPeers(chats)
    return copy(folders = folders.map(peers::resolve))
}

private fun localId(id: String): String = UUID.fromString(id).toString().also { require(it.equals(id, true)) }

@Serializable
private data class SnapshotFolder(
    val id: String,
    val title: String,
    val color: String? = null,
    val includeCategories: Set<String>,
    val excludeCategories: Set<String>,
    val includedChatIds: List<Long>,
    val excludedChatIds: List<Long>,
    val includedChatKeys: List<String>,
    val excludedChatKeys: List<String>,
    val presetKey: String? = null
) {
    // IDs in a document from another installation cannot identify a chat on this device.
    fun folder(): Folder {
        require(includeCategories.all { it in setOf("contacts", "nonContacts", "groups", "channels", "muted", "unmuted") })
        require(excludeCategories.all { it in setOf("muted", "read", "archived") })
        require(includedChatIds.size <= includedChatKeys.size)
        require(excludedChatIds.size <= excludedChatKeys.size)
        val included = includedChatKeys.toSet()
        val excluded = excludedChatKeys.toSet()
        require(included.intersect(excluded).isEmpty())
        require((included + excluded).all { it == "self" || it == "device" || it.indexOf(':') > 0 })
        val tint = color?.let { token ->
            requireNotNull(FolderTint.entries.singleOrNull { it.name.lowercase(Locale.ROOT) == token }).day.toInt()
        }
        return Folder(title, localId(id), includeCategories, excludeCategories, color = tint,
            preset = presetKey, pendingIncluded = included, pendingExcluded = excluded).also { require(it.title.isNotBlank()) }
    }
}

@Serializable
private data class FolderId(val _0: String)

@Serializable
private data class SnapshotTab(val allChats: Map<String, String>? = null, val folder: FolderId? = null) {
    fun id(): String? {
        require((allChats == null) != (folder == null))
        return folder?.let { localId(it._0) }
    }
}

@Serializable
internal class FolderSnapshot private constructor(
    private val version: Int,
    val updatedAt: Double,
    private val folders: List<SnapshotFolder>,
    private val tabOrder: List<SnapshotTab>,
    private val showFolderTags: Boolean
) {
    private fun order(): List<Folder?> {
        require(version == 1 && updatedAt.isFinite() && updatedAt in -63114076800.0..252423993600.0)
        val byId = folders.map { it.folder() }.associateBy { it.id }
        require(byId.size == folders.size)
        val ids = tabOrder.map { it.id() }.filter { it == null || it in byId }.toMutableSet()
        return buildList {
            if (null !in ids) add(null)
            ids.addAll(byId.keys)
            ids.forEach { add(byId[it]) }
        }
    }

    fun applyTo(local: ProfileOptions, chats: List<ChatListItem>) =
        local.orderFolders(order()).copy(showTags = showFolderTags, folderRevision = updatedAt).resolveFolders(chats)

    fun merge(local: ProfileOptions): FolderMerge {
        val revision = local.folderRevision
        return when {
            revision == null && (folders.isNotEmpty() || local.folders.isEmpty()) -> FolderMerge.Pull
            revision == null -> FolderMerge.Push
            updatedAt > revision -> FolderMerge.Pull
            updatedAt == revision -> FolderMerge.Keep
            local.folders.isEmpty() && folders.isNotEmpty() && local.folderSync?.lastRevision == null -> FolderMerge.Pull
            else -> FolderMerge.Push
        }
    }

    fun bytes(): ByteArray {
        order()
        return Json.encodeToString(this).encodeToByteArray().also { require(it.size <= folderFileLimit) }
    }

    companion object {
        fun decode(bytes: ByteArray): FolderSnapshot {
            require(bytes.size in 1..folderFileLimit)
            return Json.decodeFromString<FolderSnapshot>(bytes.decodeToString(throwOnInvalidSequence = true)).also { it.order() }
        }

        fun from(local: ProfileOptions, chats: List<ChatListItem>, now: Long): FolderSnapshot {
            val peers = FolderPeers(chats)
            val folders = local.folders.map { folder ->
                val color = folder.color?.let { rgb ->
                    requireNotNull(FolderTint.entries.singleOrNull { it.day.toInt() == rgb }).name.lowercase(Locale.ROOT)
                }
                SnapshotFolder(localId(folder.id).uppercase(Locale.ROOT), folder.title, color, folder.include,
                    folder.exclude, emptyList(), emptyList(), peers.keys(folder.included, folder.pendingIncluded),
                    peers.keys(folder.excluded, folder.pendingExcluded), folder.preset)
            }
            val tabs = local.folderOrder.map { f ->
                if (f == null) SnapshotTab(allChats = emptyMap())
                else SnapshotTab(folder = FolderId(f.id.uppercase(Locale.ROOT)))
            }
            val time = local.folderRevision ?: if (folders.isEmpty() && !local.showTags) -63114076800.0
                else (now - 978307200000L) / 1000.0
            return FolderSnapshot(1, time, folders, tabs, local.showTags)
        }
    }
}

internal enum class FolderMerge { Pull, Keep, Push }
