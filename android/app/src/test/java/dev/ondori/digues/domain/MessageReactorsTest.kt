package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import kotlinx.coroutines.*
import java.io.IOException

class MessageReactorsTest {
    private val chat = ChatKey(7, 42)
    private val key = MessageKey(chat.accountId, 17)
    private val self = ContactInfo(1, "Jo", "", "#ffffff")
    private val peer = ContactInfo(12, "Alba", "", "#888888")
    private val reaction = Reaction("⭐", 2, true)
    private val reactions = MessageReactions(listOf(reaction), mapOf(12L to listOf("⭐"), 1L to listOf("⭐")))
    private val row = ChatMessage(17, 42, 12, "Bon dia", 16, 5, 5, 5, peer, "Text", reactions = reactions)

    @Test fun smallCompleteSetsAreStableEmptyAndPartialSetsFallBackToCounts() {
        assertEquals(listOf(1L, 12L), MessageReactors.ids(reactions, false)["⭐"])
        assertTrue(MessageReactors.ids(reactions, true).isEmpty())
        assertTrue(MessageReactors.ids(reactions.copy(reactionsByContact = mapOf(1L to listOf("⭐", "⭐"))), false).isEmpty())
        assertTrue(MessageReactors.ids(reactions.copy(reactions = listOf(reaction.copy(isFromSelf = false))), false).isEmpty())
        val four = MessageReactions(listOf(reaction.copy(count = 4)), listOf(1L, 12L, 13L, 14L).associateWith { listOf("⭐") })
        assertTrue(MessageReactors.ids(four, false).isEmpty())
        val private = MessageReactions(listOf(reaction.copy(count = 1)), mapOf(1L to listOf("⭐")))
        assertEquals(listOf(1L), MessageReactors.ids(private, true)["⭐"])
    }

    @Test fun knownMembersAreReusedAndOnlyMissingNamesAreFetchedOncePerWindow() = runBlocking {
        var requests = 0
        val names = MessageReactors.load(chat, listOf(row, row.copy(id = 18), row.copy(chatId = 72, id = 19)),
            false, listOf(self), MessageReactors.Empty) { ids ->
            requests++
            assertEquals(listOf(peer.id), ids)
            mapOf(peer.id to peer)
        }
        assertEquals(1, requests)
        assertEquals(listOf(self, peer), names.people(key, "⭐"))
        assertEquals(listOf(self, peer), names.people(key.copy(messageId = 18), "⭐"))
        assertNull(names.people(key.copy(messageId = 19), "⭐"))
        assertNull(names.people(key.copy(accountId = 8), "⭐"))
    }

    @Test fun failedReadsKeepOnlyCompleteIdenticalSetsAndNeverLeakNamesAcrossAccounts() = runBlocking {
        val known = MessageReactors.load(chat, listOf(row), false, listOf(self, peer), MessageReactors.Empty) { error("all known") }
        val retry = MessageReactors.load(chat, listOf(row), false, null, known) { throw IOException() }
        assertEquals(listOf(self, peer), retry.people(key, "⭐"))
        val changed = reactions.copy(reactionsByContact = mapOf(1L to listOf("⭐"), 14L to listOf("⭐")))
        val other = MessageReactors.load(chat, listOf(row.copy(reactions = changed)), false, listOf(self), known) { emptyMap() }
        assertNull(other.people(key, "⭐"))
        val profile = MessageReactors.load(chat.copy(accountId = 8), listOf(row), false, listOf(self), known) { emptyMap() }
        assertNull(profile.people(key.copy(accountId = 8), "⭐"))
        val blocked = MessageReactors.load(chat, listOf(row), false, listOf(self, peer.copy(isBlocked = true)), known) { emptyMap() }
        assertNull(blocked.people(key, "⭐"))
    }

    @Test fun anInterruptedContactRequestIsNotAnEmptyDirectory() {
        assertThrows(CancellationException::class.java) {
            runBlocking { MessageReactors.load(chat, listOf(row), false, null, MessageReactors.Empty) { throw CancellationException() } }
        }
    }
}
