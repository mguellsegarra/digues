package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import dev.ondori.digues.optional

internal class MessageReactors private constructor(
    private val byMessage: Map<MessageKey, Map<String, List<ContactInfo>>>
) {
    fun people(key: MessageKey, emoji: String): List<ContactInfo>? = byMessage[key]?.get(emoji)

    companion object {
        val Empty = MessageReactors(emptyMap())

        fun ids(reactions: MessageReactions, channel: Boolean): Map<String, List<Long>> {
            val result = mutableMapOf<String, MutableList<Long>>()
            val eligible = reactions.reactions.filter { it.count in 1..3 }.associateBy(Reaction::emoji)
            if (eligible.isEmpty()) return emptyMap()
            for ((id, choices) in reactions.reactionsByContact.toSortedMap()) {
                if (id != 1L && (channel || id <= 9)) continue
                for (choice in choices.distinct()) {
                    if (choice in eligible) result.getOrPut(choice) { mutableListOf() }.add(id)
                }
            }
            return result.filter { (emoji, ids) ->
                val expected = eligible.getValue(emoji)
                ids.size == expected.count && (1L in ids) == expected.isFromSelf
            }
        }

        suspend fun load(
            key: ChatKey, messages: List<ChatMessage>, channel: Boolean,
            known: List<ContactInfo>?, previous: MessageReactors,
            query: suspend (List<Long>) -> Map<Long, ContactInfo>
        ): MessageReactors {
            val requests = buildMap {
                for (message in messages) {
                    if (message.chatId != key.chatId) continue
                    val names = ids(message.reactions ?: continue, channel)
                    if (names.isNotEmpty()) put(MessageKey(key.accountId, message.id), names)
                }
            }
            if (requests.isEmpty()) return Empty
            val contacts = known.orEmpty().associateBy { it.id }.toMutableMap()
            val pending = requests.values.flatMap { it.values.flatten() }.distinct().filterNot(contacts::containsKey).sorted()
            for (batch in pending.chunked(100)) {
                val people = optional { query(batch) } ?: continue
                for (id in batch) people[id]?.takeIf { it.id == id }?.let { contacts[id] = it }
            }
            return MessageReactors(requests.mapValues { (message, groups) ->
                buildMap {
                    for ((emoji, ids) in groups) {
                        val warm = previous.people(message, emoji)?.takeIf { it.map(ContactInfo::id) == ids }
                        val list = ids.mapIndexedNotNull { i, id -> contacts[id] ?: warm?.get(i) }
                        if (list.size == ids.size && list.none(ContactInfo::isBlocked)) put(emoji, list)
                    }
                }
            })
        }
    }
}
