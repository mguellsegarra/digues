package dev.ondori.digues

import dev.ondori.digues.core.*
import dev.ondori.digues.domain.PollState
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

internal data class WebxdcContent(
    val key: MessageKey, val info: WebxdcInfo, val poll: PollState?, val serial: Long, val voter: String, val icon: ByteArray?
)

// Owned by the main thread. The store serializes reads and writes for each instance.
internal class WebxdcCache(private val voter: (MessageKey, WebxdcInfo, PollState?) -> String) {
    private class Entry {
        var content: WebxdcContent? = null
        var reading = false
        var dirty = true
    }

    private val entries = LinkedHashMap<MessageKey, Entry>(96, .75f, true)

    fun invalidate(event: CoreEvent) {
        if (event.kind !in changes) return
        val id = event.msgId
        if (id == null || id == 0L || event.overflow) {
            for ((key, entry) in entries) {
                if (event.overflow || key.accountId == event.contextId) entry.dirty = true
            }
        } else {
            val key = MessageKey(event.contextId, id)
            if (event.kind == "MsgDeleted" || event.kind == "WebxdcInstanceDeleted") entries.remove(key)
            else entries[key]?.dirty = true
        }
    }

    fun forget(account: Long) {
        entries.keys.removeAll { it.accountId == account }
    }

    suspend fun load(client: CoreClient, key: MessageKey, refresh: Boolean): WebxdcContent {
        val entry = entries.getOrPut(key) { Entry() }
        val prior = entry.content
        if (!refresh && prior != null && !entry.dirty) return prior
        entry.reading = true
        try {
            // Track the entry before suspending so that the first load also sees a concurrent vote.
            val result = fetch(client, key, entry, prior)
            entry.content = result
            if (entry.dirty) entry.content = fetch(client, key, entry, result)
            return requireNotNull(entry.content)
        } catch (e: CancellationException) {
            entry.dirty = true
            throw e
        } catch (e: Exception) {
            entry.dirty = true
            if (refresh || entry !== entries[key]) throw e
            return entry.content ?: throw e
        } finally {
            entry.reading = false
            if (entry.content == null && entries[key] === entry) entries.remove(key)
            trim()
        }
    }

    private suspend fun fetch(client: CoreClient, key: MessageKey, entry: Entry, prior: WebxdcContent?): WebxdcContent {
        entry.dirty = false
        val info = client.webxdcInfo(key)
        val icon = if (prior != null && prior.info.icon == info.icon && prior.icon != null) prior.icon else
            info.icon.takeIf(String::isNotBlank)?.let { path -> optional { client.webxdcBlob(key, path, 512 * 1024) } }
        var state = prior?.poll
        var serial = prior?.serial ?: 0L
        if (info.isPoll) {
            val updates = client.webxdcUpdates(key, serial)
            val (next, cursor) = withContext(Dispatchers.Default) {
                val last = updates.maxOfOrNull { ((it as? JsonObject)?.get("serial") as? JsonPrimitive)?.longOrNull ?: 0 } ?: 0
                PollState.reduce(updates, state) to maxOf(last, serial)
            }
            state = next
            serial = cursor
        }
        currentCoroutineContext().ensureActive()
        check(entries[key] === entry)
        return WebxdcContent(key, info, state, serial, voter(key, info, state), icon)
    }

    private fun trim() {
        var bytes = entries.values.sumOf { it.content?.icon?.size ?: 0 }
        val iterator = entries.values.iterator()
        while ((entries.size > 96 || bytes > 8 shl 20) && iterator.hasNext()) {
            val old = iterator.next()
            if (old.reading) continue
            bytes -= old.content?.icon?.size ?: 0
            iterator.remove()
        }
    }

    private companion object {
        val changes = setOf("WebxdcStatusUpdate", "MsgsChanged", "MsgDeleted", "WebxdcInstanceDeleted", "EventChannelOverflow")
    }
}
