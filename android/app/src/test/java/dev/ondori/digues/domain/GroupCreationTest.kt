package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import java.io.IOException
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.*

class GroupCreationTest {
    @Test fun retryKeepsTheGroupAndEverySuccessfulAddition() = runTest {
        val added = mutableListOf<Long>()
        val calls = mutableListOf<String>()
        val core = FakeCoreClient { name, args ->
            assertEquals(7, args.first().jsonPrimitive.int)
            calls += name
            when (name) {
                "create_group_chat" -> {
                    assertEquals("[7,\"Girona\",true]", args.toString())
                    JsonPrimitive(88)
                }
                "set_chat_profile_image" -> JsonNull
                "add_contact_to_chat" -> {
                    assertEquals(88, args[1].jsonPrimitive.int)
                    added += args.last().jsonPrimitive.long
                    if (added.size == 2) throw IOException("offline")
                    JsonNull
                }
                else -> error(name)
            }
        }
        val state = GroupCreation(7, false)
        val people = setOf(1L, 24L, 76L, 81L)
        assertTrue(runCatching { state.submit(core, " Girona ", "/photo", people) }.isFailure)
        assertTrue(state.alreadyAdded(24))
        assertFalse(state.alreadyAdded(76))
        assertEquals(ChatKey(7, 88), state.submit(core, "Girona", "/photo", people))
        assertEquals(listOf(24L, 76L, 76L, 81L), added)
        assertEquals(1, calls.count { it == "create_group_chat" })
        assertEquals(1, calls.count { it == "set_chat_profile_image" })
    }

    @Test fun failedAvatarDoesNotCreateAnotherBroadcast() = runTest {
        var created = 0
        var attempted = 0
        val core = FakeCoreClient { name, _ ->
            when (name) {
                "create_broadcast" -> JsonPrimitive(++created + 10)
                "set_chat_profile_image" -> {
                    if (++attempted == 1) throw IOException("failed")
                    JsonNull
                }
                else -> error(name)
            }
        }
        val state = GroupCreation(3, true)
        assertTrue(runCatching { state.submit(core, "Weekend", "/image", emptySet()) }.isFailure)
        assertEquals(ChatKey(3, 11), state.submit(core, "Weekend", "/image", emptySet()))
        assertEquals(1, created)
        assertEquals(2, attempted)
    }
}
