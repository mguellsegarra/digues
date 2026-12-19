package dev.ondori.digues.domain

import dev.ondori.digues.core.ChatListItem
import java.util.UUID
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive

// Only a complete directory listing can report that a file is absent.
internal interface FolderDirectory {
    fun find(name: String): String?
    fun read(id: String): ByteArray
    fun create(name: String): String
    fun write(id: String, data: ByteArray)
    fun rename(id: String, name: String): String
    fun delete(id: String)
}

internal suspend fun FolderDirectory.reconcile(
    local: ProfileOptions, chats: List<ChatListItem>, now: Long, current: suspend () -> Boolean
): ProfileOptions? {
    val link = requireNotNull(local.folderSync)
    val name = link.file
    val previous = name.removeSuffix(".json") + ".previous.json"
    val original = find(name) ?: find(previous)?.let { backup ->
        FolderSnapshot.decode(read(backup))
        if (!current()) return null
        check(find(name) == null)
        rename(backup, name).also { check(find(name) == it) }
    }
    val observed = original?.let(::read)
    val remote = observed?.let(FolderSnapshot::decode)
    if (original != null && remote != null) {
        // A crash after promotion can leave both documents. Only retire a verified, older revision.
        find(previous)?.let { stale ->
            val old = read(stale)
            val snapshot = FolderSnapshot.decode(old)
            check(stale != original && snapshot.updatedAt < remote.updatedAt)
            if (!current()) return null
            check(read(original).contentEquals(observed) && read(stale).contentEquals(old))
            delete(stale)
        }
    }
    val result = when (remote?.merge(local) ?: FolderMerge.Push) {
        FolderMerge.Pull -> requireNotNull(remote).applyTo(local, chats)
        FolderMerge.Keep -> local.resolveFolders(chats)
        FolderMerge.Push -> {
            val outgoing = FolderSnapshot.from(local, chats, now)
            val bytes = outgoing.bytes()
            if (!current()) return null
            val pending = "digues-${UUID.randomUUID()}.json"
            var staged = create(pending)
            var backup: String? = null
            var promoted = false
            try {
                check(staged != original && find(pending) == staged)
                write(staged, bytes)
                check(read(staged).contentEquals(bytes))
                if (!current()) return null
                check(find(previous) == null && find(name) == original)
                if (original != null) {
                    check(read(original).contentEquals(observed))
                    backup = rename(original, previous)
                    check(read(backup).contentEquals(observed))
                }
                check(find(name) == null)
                currentCoroutineContext().ensureActive()
                staged = rename(staged, name)
                promoted = true
                check(find(name) == staged && read(staged).contentEquals(bytes))
                backup?.let(::delete)
            } finally {
                // A stopped provider can leave only the previous document. Recover it on the next read.
                if (!promoted) {
                    try {
                        if (staged != original && staged != backup && find(pending) == staged) delete(staged)
                    } finally {
                        if (backup != null && find(name) == null) rename(backup, name)
                    }
                }
            }
            local.copy(folderRevision = outgoing.updatedAt)
        }
    }
    if (!current()) return null
    return result.copy(folderSync = link.copy(lastRevision = result.folderRevision))
}
