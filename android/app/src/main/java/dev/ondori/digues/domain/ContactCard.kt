package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.serialization.Serializable

@Serializable
internal class VCard(
    val addr: String, val displayName: String, val color: String = "", val profileImage: String? = null,
    val key: String? = null
) {
    val name get() = displayName.ifBlank { addr }
    val subtitle get() = addr.takeIf { it.isNotBlank() && it != name }
}

internal val ChatMessage.contactCard get() = viewType == "Vcard" ||
    viewType == "File" && (fileName?.endsWith(".vcf", true) == true || file?.endsWith(".vcf", true) == true)

internal sealed interface CardIdentity {
    data object Own : CardIdentity
    data object Blocked : CardIdentity
    data object Unknown : CardIdentity
    data class Known(val id: Long) : CardIdentity {
        init { require(id > 9) }
    }
}

internal suspend fun CoreClient.identifyCard(account: Long, own: String, entry: VCard): CardIdentity {
    if (own.isNotBlank() && own.equals(entry.addr, true)) return CardIdentity.Own
    return when (val match = resolveAddress(account, entry.addr)) {
        is AddressMatch.Known -> when {
            match.id <= 9 -> CardIdentity.Own
            entry.key != null -> CardIdentity.Unknown
            else -> CardIdentity.Known(match.id)
        }
        AddressMatch.Blocked -> CardIdentity.Blocked
        AddressMatch.Unknown -> CardIdentity.Unknown
    }
}

// Imports follow file order but can skip invalid rows. Never guess which same-address identity was skipped.
internal fun matchImports(entries: List<VCard>, own: String, imported: List<ContactInfo>): List<CardIdentity?> {
    val byAddress = imported.groupBy { it.address.lowercase() }
    val expected = entries.groupingBy { it.addr.lowercase() }.eachCount()
    val consumed = mutableMapOf<String, Int>()
    return entries.map { entry ->
        val address = entry.addr.lowercase()
        val matches = byAddress[address].orEmpty()
        if (own.isNotBlank() && own.equals(address, true)) return@map CardIdentity.Own
        if (matches.size != expected[address]) return@map null
        val index = consumed[address] ?: 0
        consumed[address] = index + 1
        val contact = matches[index]
        when {
            contact.id <= 9 -> null
            contact.isBlocked -> CardIdentity.Blocked
            entry.key != null && !contact.isKeyContact -> null
            else -> CardIdentity.Known(contact.id)
        }
    }
}

internal suspend fun CoreClient.importCard(account: Long, own: String, path: String, entries: List<VCard>): List<CardIdentity?> {
    currentCoroutineContext().ensureActive()
    val ids = rpc<List<Long>>("import_vcard", account, path).filter { it > 9 }
    val contacts = buildMap {
        for (batch in ids.distinct().chunked(80)) {
            putAll(rpc<Map<Long, ContactInfo>>("get_contacts_by_ids", account, batch))
        }
    }
    return matchImports(entries, own, ids.mapNotNull(contacts::get))
}
