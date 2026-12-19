package dev.ondori.digues.domain

import dev.ondori.digues.core.ChatKey
import kotlinx.serialization.json.*

internal data class CatalogSource(val chat: ChatKey, val sender: Long)

internal data class CatalogResponse(
    val serial: Long, val queued: Set<String>, val later: Set<String>, val failed: Set<String>, val paused: Boolean
) {
    companion object {
        fun read(updates: JsonArray): List<CatalogResponse> = updates.mapNotNull { item ->
            val update = item as? JsonObject ?: return@mapNotNull null
            val serial = (update["serial"] as? JsonPrimitive)?.longOrNull?.takeIf { it > 0 } ?: return@mapNotNull null
            val data = update.field("payload")
            fun ids(field: String) = data?.array(field).orEmpty().mapNotNullTo(mutableSetOf()) {
                (it as? JsonPrimitive)?.takeIf(JsonPrimitive::isString)?.content
            }
            CatalogResponse(serial, ids("queued"), ids("later"), ids("failed"), data?.string("reason") == "paused")
        }.sortedBy { it.serial }
    }
}

internal data class PackRequest(
    val catalog: Long, val entry: CatalogEntry, val install: Boolean, val after: Long,
    val deadline: Long, val queued: Boolean = false, val installed: Set<String> = emptySet()
)

internal enum class CatalogNotice { Paused, Later, Failed, Timeout, Install }

// Every callback is applied sequentially within a single catalog sheet.
internal class CatalogRequests(val source: CatalogSource) {
    val waiting = mutableMapOf<String, PackRequest>()
    val cooldown = mutableMapOf<String, Long>()
    private val lastSerial = mutableMapOf<Long, Long>()
    fun serial(catalog: Long) = lastSerial[catalog] ?: 0L
    fun deadline() = listOfNotNull(waiting.values.minOfOrNull { it.deadline }, cooldown.values.minOrNull()).minOrNull()

    fun begin(catalog: Long, entry: CatalogEntry, install: Boolean, after: Long, now: Long): Boolean {
        if (entry.id in cooldown) return false
        val active = waiting[entry.id]
        if (active != null) {
            if (install && !active.install) waiting[entry.id] = active.copy(install = true)
            return false
        }
        waiting[entry.id] = PackRequest(catalog, entry, install, after, now + 60_000)
        return true
    }

    fun expire(now: Long): Boolean {
        cooldown.values.removeAll { it <= now }
        return waiting.values.removeAll { it.deadline <= now }
    }

    fun apply(catalog: Long, updates: List<CatalogResponse>, now: Long): CatalogNotice? {
        var notice: CatalogNotice? = null
        for (update in updates) {
            if (update.serial <= serial(catalog)) continue
            lastSerial[catalog] = update.serial
            for ((id, request) in waiting.toMap()) {
                if (request.catalog != catalog) continue
                when {
                    id in update.later -> {
                        waiting.remove(id)
                        cooldown[id] = now + 60_000
                        notice = if (update.paused) CatalogNotice.Paused else CatalogNotice.Later
                    }
                    id in update.failed -> {
                        waiting.remove(id)
                        notice = CatalogNotice.Failed
                    }
                    id in update.queued && !request.queued ->
                        waiting[id] = request.copy(deadline = now + 180_000, queued = true)
                }
            }
        }
        return notice
    }

    fun matched(from: CatalogSource, message: Long, pack: PackManifest, now: Long): PackRequest? {
        if (from != source) return null
        return waiting.values.firstOrNull {
            message > it.after && now < it.deadline && it.entry.current(pack) &&
                pack.entries.any { part -> part.name !in it.installed }
        }
    }

    fun received(request: PackRequest, names: Set<String>) {
        val id = request.entry.id
        val installed = request.installed + names
        if (!request.install || installed.size >= request.entry.count) waiting.remove(id)
        else waiting[id] = request.copy(installed = installed)
    }
}
