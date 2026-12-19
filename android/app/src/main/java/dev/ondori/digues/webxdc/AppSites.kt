package dev.ondori.digues.webxdc

import dev.ondori.digues.core.*
import dev.ondori.digues.domain.AppOrigin
import java.io.File
import java.io.IOException
import java.nio.file.Files
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** One empty marker per opened document. WebStorage cannot enumerate all DOM storage sites. */
internal class AppSites(
    private val directory: () -> File,
    private val clear: suspend (AppOrigin) -> Unit
) {
    private val access = Mutex()

    suspend fun remember(key: MessageKey) = access.withLock {
        require(key.accountId in 1..4294967295L && key.messageId in 1..4294967295L)
        withContext(Dispatchers.IO) {
            val root = directory()
            if (!root.mkdirs() && !root.isDirectory) throw IOException("Cannot create the document directory")
            val file = File(root, AppOrigin(key).host)
            if (!file.createNewFile() && !file.isFile) throw IOException("Cannot track the document")
        }
    }

    private suspend fun tracked() = withContext(Dispatchers.IO) {
        val root = directory()
        if (!root.isDirectory) return@withContext emptyList()
        val files = root.list() ?: throw IOException("Cannot list the documents")
        files.mapNotNull { name ->
            val match = pattern.matchEntire(name) ?: return@mapNotNull null
            val key = MessageKey(match.groupValues[1].toLong(), match.groupValues[2].toLong())
            key.takeIf { it.accountId <= 4294967295L && it.messageId <= 4294967295L }
        }
    }

    // Only the ids in a successful snapshot may be considered missing. New markers are outside the snapshot.
    suspend fun sweep(client: CoreClient, inUse: (MessageKey) -> Boolean) {
        val snapshot = access.withLock { tracked() }
        if (snapshot.isEmpty()) return
        val accounts = client.getAllAccountIds().toSet()
        for ((account, documents) in snapshot.groupBy { it.accountId }) {
            for (batch in documents.chunked(256)) {
                val current = if (account in accounts) {
                    client.existingMessages(account, batch.map { it.messageId }).toSet()
                } else emptySet()
                for (key in batch) {
                    if (key.messageId in current) continue
                    access.withLock {
                        if (inUse(key)) return@withLock
                        val origin = AppOrigin(key)
                        clear(origin)
                        withContext(Dispatchers.IO) { Files.deleteIfExists(File(directory(), origin.host).toPath()) }
                    }
                }
            }
        }
    }

    private companion object {
        val pattern = Regex("""acc([1-9]\d{0,9})-msg([1-9]\d{0,9})\.localhost""")
    }
}
