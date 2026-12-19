package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import kotlinx.coroutines.*

internal sealed interface AddressMatch {
    data object Blocked : AddressMatch
    data object Unknown : AddressMatch
    data class Known(val id: Long) : AddressMatch
}

internal suspend fun CoreClient.resolveAddress(account: Long, address: String): AddressMatch {
    val existing = rpc<Long?>("lookup_contact_id_by_addr", account, address)
    if (existing != null) return AddressMatch.Known(existing)
    // The address lookup omits blocked people. Creating a contact would unblock them.
    val mailbox = address.lowercase().removePrefix("mailto:")
    val blocked = rpc<List<ContactInfo>>("get_blocked_contacts", account)
    return if (blocked.any { it.address.equals(mailbox, true) }) AddressMatch.Blocked else AddressMatch.Unknown
}

internal suspend fun CoreClient.chatByAddress(account: Long, address: String, name: String? = null): Long? {
    val mailbox = address.trim()
    val contact = when (val match = resolveAddress(account, mailbox)) {
        AddressMatch.Blocked -> return null
        AddressMatch.Unknown -> {
            currentCoroutineContext().ensureActive()
            rpc<Long>("create_contact", account, mailbox, name?.trim()?.takeIf(String::isNotEmpty))
        }
        is AddressMatch.Known -> match.id
    }
    return chatByPerson(account, contact)
}

internal suspend fun CoreClient.chatByPerson(account: Long, contact: Long): Long? {
    if (getContact(account, contact).isBlocked) return null
    currentCoroutineContext().ensureActive()
    return rpc<Long>("create_chat_by_contact_id", account, contact)
}

internal data class SearchPeople(
    val chats: List<ChatListItem>, val contacts: List<ContactInfo>, val address: String?
)

internal data class SearchHit(val chat: ChatListItem, val message: ChatMessage, val snippet: String) {
    fun asDialog(preview: String = snippet) = chat.copy(
        lastUpdated = message.sortTimestamp * 1_000L, isPinned = false, isMuted = false, freshMessageCounter = 0,
        lastMessageId = message.id, lastMessageType = message.viewType, lastPlace = message.hasLocation,
        lastPoll = false, summaryStatus = if (message.isOutgoing) message.state else 0,
        summaryText1 = "", summaryText2 = preview
    )
}
internal data class SearchPage(val hits: List<SearchHit>, val ids: List<Long>, val cursor: Int = 0) {
    val more get() = cursor < ids.size
}

internal data class RecentSearch(val chat: ChatListItem, val peer: ContactInfo?, val count: Int?)

internal fun ProfileOptions.rememberSearch(chat: Long) =
    copy(recentSearches = (listOf(chat) + recentSearches.filterNot { it == chat }).take(16))

internal fun Dialogs.suggestions(): List<ChatListItem> {
    val chats = main.filterNot { it.isContactRequest }
    return chats.filter { it.chatType == "Single" && !it.isSelfTalk && !it.isDeviceTalk && it.lastUpdated != null }
        .ifEmpty { chats }.sortedByDescending { it.lastUpdated ?: 0L }.take(20)
}

internal class GlobalSearchEngine(
    private val client: CoreClient, private val account: Long,
    private val clean: Boolean, private val filters: List<TrackingFilter>
) {
    private val engine = MessageSearch(client, account)

    private suspend fun chats(ids: List<Long>): List<ChatListItem> = ids.chunked(100).flatMap { batch ->
        val data = client.getChatlistItemsByEntries(account, batch)
        batch.mapNotNull { (data[it] as? ChatListEntry.Chat)?.item }
    }

    suspend fun recent(ids: List<Long>): List<RecentSearch> = withContext(Dispatchers.Default) {
        val records = chats(ids)
        val people = records.mapNotNull { it.dmChatContact }.distinct()
        val users = if (people.isEmpty()) emptyMap() else
            client.rpc<Map<Long, ContactInfo>>("get_contacts_by_ids", account, people)
        records.map { item ->
            val count = if (item.isGroup) client.rpc<List<Long>>("get_chat_contacts", account, item.id).size else null
            RecentSearch(item, users[item.dmChatContact], count)
        }
    }

    suspend fun people(term: String): SearchPeople = withContext(Dispatchers.Default) {
        val lookup = async { client.rpc<List<ContactInfo>>("get_contacts", account, 0, term) }
        val validity = async { '@' in term && client.rpc<Boolean>("check_email_validity", term) }
        val records = chats(client.getChatlistEntries(account, query = term))
            .filter { !term.hasSqlWildcard || SearchText.contains(it.name, term) }
        val visible = records.mapNotNullTo(mutableSetOf()) { it.dmChatContact }
        val known = lookup.await().toMutableList()
        var newAddress: String? = null
        if (validity.await() && known.none { it.address.equals(term, true) }) {
            when (val match = client.resolveAddress(account, term)) {
                AddressMatch.Blocked -> Unit
                AddressMatch.Unknown -> if (client.getConfig(account, "force_encryption") == "0") newAddress = term
                is AddressMatch.Known -> if (match.id !in visible && known.none { it.id == match.id })
                    known += client.getContact(account, match.id)
            }
        }
        ensureActive()
        val contacts = known.filter { !it.isBlocked && it.id !in visible && (!term.hasSqlWildcard ||
            SearchText.contains(it.displayName, term) || SearchText.contains(it.address, term)) }
        SearchPeople(records, contacts, newAddress)
    }

    suspend fun first(term: String, pane: PeerPane?, previous: SearchPage? = null): SearchPage {
        val ids = if (pane == null) engine.ids(term) else {
            val types = pane.types
            client.rpc<List<Long>>("get_chat_media", account, null, types.first(),
                types.getOrNull(1), types.getOrNull(2)).asReversed()
        }
        var page = load(SearchPage(emptyList(), ids), term, pane)
        if (previous != null) {
            val loaded = previous.ids.take(previous.cursor).toHashSet()
            while (page.more && page.ids[page.cursor] in loaded) page = load(page, term, pane)
        }
        return page
    }

    suspend fun load(page: SearchPage, term: String, pane: PeerPane?): SearchPage = withContext(Dispatchers.Default) {
        val hits = mutableListOf<SearchHit>()
        var cursor = page.cursor
        val batchSize = 32
        val maxBatches = if (pane == null) 1 else 4
        for (batch in 0 until maxBatches) {
            ensureActive()
            if (cursor >= page.ids.size || hits.size >= batchSize) break
            val end = minOf(cursor + batchSize, page.ids.size)
            val messages = engine.messages(page.ids.subList(cursor, end))
            val items = chats(messages.map { it.chatId }.distinct()).associateBy { it.id }
            for (message in messages) {
                val chat = items[message.chatId] ?: continue
                if (pane == PeerPane.Links && MessageMarkup.webLinks(message.text).isEmpty()) continue
                if (pane != null && term.isNotEmpty() && !SearchText.contains(message.text, term) &&
                    !SearchText.contains(message.fileName.orEmpty(), term)) continue
                val snippet = message.searchSnippet(term, clean, filters, linkFirst = pane == PeerPane.Links)
                hits += SearchHit(chat, message, snippet)
            }
            cursor = end
        }
        ensureActive()
        SearchPage(page.hits + hits, page.ids, cursor)
    }
}

internal fun ChatMessage.searchSnippet(
    term: String, clean: Boolean, filters: List<TrackingFilter>, linkFirst: Boolean = false
): String {
    val value = if (clean && !isOutgoing && !isInfo) PastedLinkCleaner.clean(text, filters) else text
    if (linkFirst && term.isBlank()) {
        val link = MessageMarkup.webLinks(value).firstOrNull()
        if (link != null) {
            val plain = MessageMarkup.preview(value)
            val visible = MessageLinks.web(plain).firstOrNull { it.href == link }
            val label = SearchText.plainSnippet(if (visible == null) plain else plain.removeRange(visible.start, visible.end), "")
            return if (label.isBlank()) link else link + "\n" + label
        }
    }
    val kindOnly = viewType in listOf("Voice", "Image", "Gif", "Video", "Sticker") && term.isBlank()
    return SearchText.snippet(value.ifBlank { if (kindOnly) "" else fileName.orEmpty() }, term)
}
