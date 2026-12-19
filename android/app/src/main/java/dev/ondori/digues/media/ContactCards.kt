package dev.ondori.digues.media

import android.graphics.Bitmap
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*

internal data class ContactCard(
    val message: MessageKey, val file: MediaFile, val entries: List<VCard>, val photo: Bitmap?,
    val firstStatus: CardIdentity?, val revision: Long
) {
    val multiple get() = entries.size > 1

    suspend fun validate(c: ChatController) {
        check(message.accountId == c.account && file.account == c.account && c.store.accountId == c.account)
        val current = c.client.getMessage(message)
        check(current.id == message.messageId && current.chatId == c.chat && current.contactCard &&
            MediaCache.describe(c.account, current) == file)
        currentCoroutineContext().ensureActive()
        check(c.store.accountId == c.account)
    }

    suspend fun importAll(c: ChatController): List<CardIdentity?> {
        validate(c)
        val ids = c.client.importCard(c.account, c.ownMailbox(), file.path, entries)
        c.refreshCards()
        return ids
    }

    suspend fun resolve(c: ChatController): Long {
        val entry = entries.single()
        val status = when (val known = c.client.identifyCard(c.account, c.ownMailbox(), entry)) {
            CardIdentity.Unknown -> importAll(c).single()
            else -> known
        }
        return when (status) {
            is CardIdentity.Known -> status.id
            CardIdentity.Blocked -> throw UserError(R.string.d_blocked_contact)
            else -> throw UserError(R.string.d_no_valid_contacts_found_in_this_card)
        }
    }
}

internal fun ChatController.ownMailbox(): String =
    requireNotNull(store.profile?.takeIf { it.id == account }).address

internal suspend fun ChatController.readCards(
    messages: List<ChatMessage>, files: Map<Long, MediaFile>, revision: Long
): Map<Long, ContactCard> = buildMap {
    for (m in messages) {
        if (!m.contactCard || m.needsDownload) continue
        val file = files[m.id] ?: continue
        val old = cards[m.id]?.takeIf { it.file == file }
        if (old?.revision == revision && (old.multiple || old.firstStatus != null)) {
            put(m.id, old)
            continue
        }
        val entries = old?.entries ?: optional { client.rpc<List<VCard>>("parse_vcard", file.path) } ?: continue
        val first = entries.firstOrNull() ?: continue
        val status = if (entries.size > 1) null else optional { client.identifyCard(account, ownMailbox(), first) }
        val photo = old?.photo ?: MediaCache.cardImage(file, m.id, 0, first.profileImage)
        put(m.id, ContactCard(message(m.id), file, entries, photo, status, revision))
    }
}
