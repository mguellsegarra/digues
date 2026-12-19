package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

internal class GlobalSearchTest {
    private val person = ContactInfo(20, "Ada", "ada@example.net", "#ff0000")
    private val ada = ChatListItem(32, "Ada", "#000000", "Single", dmChatContact = 20)
    private fun entry(item: ChatListItem) = JsonObject(wire.encodeToJsonElement(item).jsonObject + ("kind" to JsonPrimitive("ChatListItem")))
    private fun message(id: Long, text: String): JsonObject {
        val message = ChatMessage(id, 32, 20, text, 10, id, id, id, person, "Text")
        return JsonObject(wire.encodeToJsonElement(message).jsonObject + ("kind" to JsonPrimitive("message")))
    }

    @Test fun addressingABlockedPersonNeverCallsCreate() = runBlocking {
        val client = FakeCoreClient { name, args ->
            assertEquals(2L, args[0].jsonPrimitive.long)
            when (name) {
                "lookup_contact_id_by_addr" -> JsonNull
                "get_blocked_contacts" -> JsonArray(listOf(wire.encodeToJsonElement(person)))
                "get_contact" -> wire.encodeToJsonElement(person.copy(isBlocked = true))
                else -> error(name)
            }
        }
        assertNull(client.chatByAddress(2, "ADA@example.NET"))
        assertNull(client.chatByAddress(2, "MAILTO:ada@example.net"))
        assertNull(client.chatByPerson(2, 20))
    }

    @Test fun incompleteBlockListDoesNotPermitAWrite() = runBlocking {
        val client = FakeCoreClient { name, _ ->
            when (name) {
                "lookup_contact_id_by_addr" -> JsonNull
                "get_blocked_contacts" -> throw java.io.IOException()
                else -> error(name)
            }
        }
        val error = runCatching { client.chatByAddress(2, "ada@example.net") }.exceptionOrNull()
        assertTrue(error is java.io.IOException)
    }

    @Test fun contactInAnExistingChatAppearsOnceAndWildcardsDoNotMatchEveryName() = runBlocking {
        val client = FakeCoreClient { name, _ ->
            when (name) {
                "get_contacts" -> wire.encodeToJsonElement(listOf(person, person.copy(id = 21, displayName = "Ada_2")))
                "get_chatlist_entries" -> arg(listOf(32))
                "get_chatlist_items_by_entries" -> JsonObject(mapOf("32" to entry(ada)))
                else -> error(name)
            }
        }
        val search = GlobalSearchEngine(client, 1, false, emptyList())
        val result = search.people("Ada")
        assertEquals(listOf(ada), result.chats)
        assertEquals(listOf(21L), result.contacts.map { it.id })
        val wildcard = search.people("_")
        assertTrue(wildcard.chats.isEmpty())
        assertEquals(listOf(21L), wildcard.contacts.map { it.id })
    }

    @Test fun unknownMailboxesAreOfferedOnlyWithExplicitPermissionForUnencryptedMail() = runBlocking {
        for (state in listOf("0", "1", null)) {
            val client = FakeCoreClient { name, _ ->
                when (name) {
                    "get_contacts", "get_blocked_contacts", "get_chatlist_entries" -> JsonArray(emptyList())
                    "lookup_contact_id_by_addr" -> JsonNull
                    "check_email_validity" -> JsonPrimitive(true)
                    "get_config" -> arg(state)
                    else -> error(name)
                }
            }
            assertEquals(if (state == "0") person.address else null,
                GlobalSearchEngine(client, 7, false, emptyList()).people(person.address).address)
        }
    }

    @Test fun sparseLinkPaginationStopsAtFourBatchesAndRefreshesEditedRows() = runBlocking {
        var changed = false
        val client = FakeCoreClient { name, args ->
            assertEquals(141L, args[0].jsonPrimitive.long)
            when (name) {
                "get_chat_media" -> {
                    assertEquals(arg(listOf(141, null, "Text", null, null)), args)
                    arg((1..170).toList())
                }
                "get_messages" -> buildJsonObject {
                    for (element in args[1].jsonArray) {
                        val id = element.jsonPrimitive.long
                        val text = if (id == 5L || id == 100L) "https://example.net/$id/" + if (changed) "new" else "old"
                            else if (id == 133L) "||see https://example.net/private here||" else "other"
                        put(id.toString(), message(id, text))
                    }
                }
                "get_chatlist_items_by_entries" -> JsonObject(mapOf("32" to entry(ada)))
                else -> error(name)
            }
        }
        val search = GlobalSearchEngine(client, 141, false, emptyList())
        val first = search.first("", PeerPane.Links)
        assertEquals(128, first.cursor)
        assertEquals(100L, first.hits.single().message.id)
        assertEquals(100_000L, first.hits.single().asDialog().lastUpdated)
        assertTrue(first.more)
        val all = search.load(first, "", PeerPane.Links)
        assertFalse(all.more)
        assertEquals(listOf(100L, 5L), all.hits.map { it.message.id })
        changed = true
        val updated = search.first("", PeerPane.Links, all)
        assertFalse(updated.more)
        assertTrue(updated.hits.all { it.snippet.endsWith("/new") })
    }

    @Test fun recentsArePerAccountDeduplicatedAndBoundedAndSuggestionsExcludeContactRequests() {
        var opts = ProfileOptions()
        for (id in 1L..20) opts = opts.rememberSearch(id)
        val first = opts.rememberSearch(16)
        val user = UserOptions(profiles = mapOf(1L to first))
        assertEquals(16, user.profile(1).recentSearches.size)
        assertEquals(16L, first.recentSearches.first())
        assertEquals(16, first.recentSearches.distinct().size)
        assertTrue(user.profile(2).recentSearches.isEmpty())
        val suggestions = Dialogs(1, listOf(ada.copy(id = 40, isDeviceTalk = true),
            ada.copy(id = 42, isContactRequest = true, lastUpdated = 3), ada.copy(lastUpdated = 2)), emptyList(), 0)
        assertEquals(listOf(32L), suggestions.suggestions().map { it.id })
    }
}
