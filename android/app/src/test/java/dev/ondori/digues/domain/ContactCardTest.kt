package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

class ContactCardTest {
    private val address = "same@example.org"
    private val person = ContactInfo(19, "Colin", address, "#886655")
    private val entry = VCard(address, "Colin")
    private val other = VCard(address, "Jules", key = "test")
    private val withKey = person.copy(id = 40, displayName = "Jules", isKeyContact = true)

    @Test fun ownBlockedAndKeyedIdentitiesDoNotFallBackToAnAddress() = runBlocking {
        val client = FakeCoreClient { name, args ->
            assertEquals(2L, args.first().jsonPrimitive.long)
            when (name) {
                "lookup_contact_id_by_addr" -> JsonPrimitive(19)
                else -> error(name)
            }
        }
        assertEquals(CardIdentity.Own, client.identifyCard(2, address.uppercase(), other))
        assertEquals(CardIdentity.Known(19), client.identifyCard(2, "", entry))
        assertEquals(CardIdentity.Unknown, client.identifyCard(2, "", other))
        val blocked = FakeCoreClient { name, _ ->
            when (name) {
                "lookup_contact_id_by_addr" -> JsonNull
                "get_blocked_contacts" -> wire.encodeToJsonElement(listOf(person.copy(isBlocked = true)))
                else -> error(name)
            }
        }
        assertEquals(CardIdentity.Blocked, blocked.identifyCard(2, "", other))
    }

    @Test fun importKeepsFileOrderAcrossTheUnorderedBatchLookup() = runBlocking {
        val client = FakeCoreClient { name, args ->
            assertEquals(513L, args.first().jsonPrimitive.long)
            when (name) {
                "import_vcard" -> arg(listOf(19, 40))
                "get_contacts_by_ids" -> wire.encodeToJsonElement(mapOf(40L to withKey, 19L to person))
                else -> error(name)
            }
        }
        assertEquals(listOf(CardIdentity.Known(19), CardIdentity.Known(40)),
            client.importCard(513L, "", "both.vcf", listOf(entry, other)))
    }

    @Test fun incompleteOrInvalidKeyedImportsNeverPointToTheOtherPerson() {
        assertEquals(listOf(null, null), matchImports(listOf(entry, other), "", listOf(person)))
        assertNull(matchImports(listOf(other), "", listOf(person)).single())
        assertNull(matchImports(listOf(entry), "", listOf(person.copy(address = "x@example.org"))).single())
        assertEquals(CardIdentity.Blocked, matchImports(listOf(entry), "", listOf(person.copy(isBlocked = true))).single())
        assertEquals(CardIdentity.Own, matchImports(listOf(other), address, emptyList()).single())
    }

    @Test fun lookupFailureIsDistinctFromAnUnknownPerson() = runBlocking {
        val client = FakeCoreClient { name, _ ->
            if (name == "lookup_contact_id_by_addr") JsonNull else throw java.io.IOException()
        }
        assertTrue(runCatching { client.identifyCard(1, "", entry) }.exceptionOrNull() is java.io.IOException)
    }
}
