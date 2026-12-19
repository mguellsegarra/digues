package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.*
import java.io.IOException

class PeerDraftTest {
    private val key = ChatKey(7, 83)
    private val group = ChatInfo(83, "Olot", "Group", "#113355", "/old", isEncrypted = true, selfInGroup = true)
    private val start = PeerDraft.start(key, group, null, "Al pont")
    private val all = start.rename("  Itinerari  ").describe("Camí\n  vell\n").picture("/new")
    private val methods = listOf("set_chat_name", "set_chat_description", "set_chat_profile_image")

    private fun failAndRetry(index: Int) = runTest {
        val calls = mutableListOf<String>()
        val expected = listOf("Itinerari", "Camí\n  vell", "/new")
        var remaining = all
        val core = FakeCoreClient { name, args ->
            assertEquals(JsonArray(listOf(JsonPrimitive(7), JsonPrimitive(83),
                JsonPrimitive(expected[methods.indexOf(name)]))), args)
            calls += name
            if (calls.size == index + 1) throw IOException()
            JsonNull
        }
        val error = runCatching { remaining.save(core, { true }) { remaining = it } }.exceptionOrNull()
        assertTrue(error is IOException)
        assertTrue(remaining.canSave)
        remaining.save(core, { true }) { remaining = it }
        assertEquals(methods.take(index + 1) + methods.drop(index), calls)
        assertFalse(remaining.canSave)
    }

    @Test fun failedRenameLeavesAllFieldsPending() = failAndRetry(0)
    @Test fun retryDescriptionWithoutAnotherRename() = failAndRetry(1)
    @Test fun retryImageWithoutSendingEitherTextAgain() = failAndRetry(2)

    @Test fun missingDescriptionCannotBeClearedBeforeTheFirstSuccessfulRead() = runTest {
        val empty = PeerDraft.start(key, group, null, null)
        assertSame(empty, empty.describe(""))
        assertNull(empty.description)
        val loaded = empty.rename("Olot i Girona").seedDescription("Benvinguts")
        assertEquals("Olot i Girona", loaded.name)
        assertEquals("Benvinguts", loaded.description)
        val edited = loaded.describe("Una ruta")
        assertSame(edited, edited.seedDescription("Resposta antiga"))
        val calls = mutableListOf<String>()
        empty.rename("Tren").save(FakeCoreClient { name, _ -> calls += name; JsonNull }, { true }) {}
        assertEquals(listOf("set_chat_name"), calls)
    }

    @Test fun removingAPhotoIsExplicitAndClearingKnownTextSendsAnEmptyString() = runTest {
        val calls = mutableListOf<Pair<String, JsonElement>>()
        start.describe(" ").picture(null).save(FakeCoreClient { name, args ->
            calls += name to args.last()
            JsonNull
        }, { true }) {}
        assertEquals(listOf("set_chat_description" to JsonPrimitive(""), "set_chat_profile_image" to JsonNull), calls)
    }

    @Test fun unchangedWhitespaceOrEmptyNameCannotSubmit() {
        assertFalse(start.rename("  Olot ").describe(" Al pont\n").canSave)
        assertFalse(all.rename("\t ").canSave)
    }

    @Test fun differentProfileCannotContinueASaveAfterTheFirstWrite() = runTest {
        val calls = mutableListOf<String>()
        var remaining = all
        val result = runCatching {
            all.save(FakeCoreClient { method, _ -> calls += method; JsonNull }, { calls.isEmpty() }) { remaining = it }
        }
        assertTrue(result.exceptionOrNull() is CancellationException)
        assertEquals(listOf("set_chat_name"), calls)
        assertFalse(remaining.nameChanged)
        assertTrue(remaining.descriptionChanged && remaining.photoChanged)
    }

    @Test fun contactFallbackIsNotWrittenBackAndRenamingTargetsTheContact() = runTest {
        val person = ContactInfo(45, "Núria", "", "#ff00ff")
        val chat = group.copy(chatType = "Single", contactIds = listOf(45))
        val draft = PeerDraft.start(key, chat, person, "Invisible")
        assertFalse(draft.canSave)
        assertSame(draft, draft.picture("/new"))
        assertNull(draft.description)
        val calls = mutableListOf<String>()
        draft.rename(" Núria Verda ").save(FakeCoreClient { name, args ->
            calls += name
            assertEquals("[7,45,\"Núria Verda\"]", args.toString())
            JsonNull
        }, { true }) {}
        assertEquals(listOf("change_contact_name"), calls)
    }

    @Test fun ordinaryMailGroupsOnlySupportRenamingAndReadOnlyPeersCannotBeEdited() {
        val email = PeerDraft.start(key, group.copy(isEncrypted = false), null, "Hidden")
        assertNull(email.description)
        assertFalse(email.picture("/temp").canSave)
        assertTrue(email.rename("Camins").canSave)
        assertFalse(group.copy(canSend = false).canRename)
        assertFalse(group.copy(selfInGroup = false).canRename)
        assertFalse(group.copy(isContactRequest = true).canRename)
        assertFalse(group.copy(chatType = "InBroadcast").canRename)
        assertTrue(group.copy(chatType = "OutBroadcast", isEncrypted = false).editGroup)
        assertTrue(runCatching { PeerDraft.start(key.copy(chatId = 78), group, null, "") }.isFailure)
    }
}
