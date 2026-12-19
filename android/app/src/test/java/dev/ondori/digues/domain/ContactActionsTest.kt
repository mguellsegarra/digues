package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import dev.ondori.digues.UserError
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

class ContactActionsTest {
    @Test fun noSpecialContactsOrMixedProfilesReachCore() {
        var calls = 0
        val client = FakeCoreClient { _, _ -> calls++; JsonNull }
        assertThrows(IllegalArgumentException::class.java) {
            runBlocking { client.deleteContacts(1, setOf(ContactKey(1, 21), ContactKey(2, 21))) }
        }
        assertThrows(UserError::class.java) { runBlocking { client.deleteContact(ContactKey(1, 9)) } }
        assertEquals(0, calls)
    }

    @Test fun nullAndTrueConfirmDeletionAndNegativeReplyKeepsOnlyRejectedContact() = runBlocking {
        val calls = mutableListOf<Long>()
        val client = FakeCoreClient { op, args ->
            assertEquals("delete_contact", op)
            assertEquals(8L, args[0].jsonPrimitive.long)
            calls += args[1].jsonPrimitive.long
            when (calls.size) {
                1 -> JsonNull
                2 -> JsonPrimitive(false)
                else -> JsonPrimitive(true)
            }
        }
        val result = requireNotNull(client.deleteContacts(8, (11L..13L).mapTo(linkedSetOf()) { ContactKey(8, it) }))
        assertEquals(setOf(ContactKey(8, 12)), result.remaining)
        assertNull(client.deleteContacts(8, result.remaining))
        assertEquals(listOf(11L, 12L, 13L, 12L), calls)
    }
}
