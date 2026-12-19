package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import java.io.IOException
import kotlinx.coroutines.*
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.*

class ConversationAccessTest {
    private val key = ChatKey(4L, 10L)
    private val chat = ChatInfo(10L, "Ada", "Single", "#ff00ff", canSend = true)

    @Test fun anEditorNeedsBothAnExplicitPermissionAndACompletedRead() {
        for (read in DraftRead.entries) {
            assertEquals(ChatBar.None, (null as ChatInfo?).bar(read))
            assertEquals(ChatBar.None, chat.copy(canSend = null).bar(read))
            assertEquals(ChatBar.None, chat.copy(canSend = false).bar(read))
            assertEquals(ChatBar.None, chat.copy(chatType = "InBroadcast").bar(read))
            assertEquals(ChatBar.Request, chat.copy(isContactRequest = true).bar(read))
            assertEquals(ChatBar.Device, chat.copy(isDeviceChat = true).bar(read))
        }
        assertEquals(ChatBar.None, chat.bar(DraftRead.Unread))
        assertEquals(ChatBar.None, chat.bar(DraftRead.Loading))
        assertEquals(ChatBar.Retry, chat.bar(DraftRead.Failed))
        assertEquals(ChatBar.Composer, chat.bar(DraftRead.Ready))
        assertFalse(chat.copy(canSend = null).allowsReply)
        assertFalse(chat.copy(isContactRequest = true).allowsReply)
        assertTrue(chat.copy(isSelfTalk = true).allowsReply)
    }

    @Test fun everyDecisionUsesTheExactOriginalAccountAndChat() = runTest {
        val calls = mutableListOf<String>()
        val client = FakeCoreClient { name, args ->
            assertEquals("[4,10]", args.toString())
            calls += name
            if (name == "get_full_chat_by_id") wire.encodeToJsonElement(ChatInfo.serializer(),
                chat.copy(isContactRequest = true, canSend = false)) else JsonNull
        }
        for (decision in RequestDecision.entries) assertTrue(client.resolveRequest(key, decision) { true })
        assertEquals(listOf("get_full_chat_by_id", "accept_chat", "get_full_chat_by_id", "block_chat",
            "get_full_chat_by_id", "delete_chat"), calls)
    }

    @Test fun resolvedReplacedAndInaccessibleChatsAreNeverRemoved() = runTest {
        val request = chat.copy(isContactRequest = true)
        for (stale in listOf(chat, request.copy(id = 12L), request.copy(isSelfTalk = true), request.copy(isDeviceChat = true))) {
            val client = FakeCoreClient { method, _ ->
                assertEquals("get_full_chat_by_id", method)
                wire.encodeToJsonElement(ChatInfo.serializer(), stale)
            }
            assertFalse(client.resolveRequest(key, RequestDecision.Delete) { true })
        }
        val missing = FakeCoreClient { method, _ ->
            assertEquals("get_full_chat_by_id", method)
            throw IOException("offline")
        }
        assertTrue(runCatching { missing.resolveRequest(key, RequestDecision.Block) { true } }.exceptionOrNull() is IOException)
    }

    @Test fun aNavigationOrAccountChangeDuringValidationCancelsTheDecision() = runTest {
        val pending = CompletableDeferred<JsonElement>()
        var visible = true
        var reads = 0
        val client = FakeCoreClient { method, _ ->
            assertEquals("get_full_chat_by_id", method)
            reads++
            pending.await()
        }
        val result = async(start = CoroutineStart.UNDISPATCHED) {
            client.resolveRequest(key, RequestDecision.Delete) { visible }
        }
        visible = false
        pending.complete(wire.encodeToJsonElement(ChatInfo.serializer(), chat.copy(isContactRequest = true)))
        assertFalse(result.await())
        assertFalse(client.resolveRequest(key, RequestDecision.Accept) { visible })
        assertEquals(1, reads)
    }

    @Test fun blockingCanNeverTurnIntoDeletingAGroupOrAnUnknownChatType() = runTest {
        for (type in listOf("Single", "InBroadcast", "Mailinglist", "Group", "OutBroadcast", "Unknown")) {
            val request = chat.copy(chatType = type, isContactRequest = true)
            val sent = mutableListOf<String>()
            val client = FakeCoreClient { name, _ ->
                if (name == "get_full_chat_by_id") wire.encodeToJsonElement(ChatInfo.serializer(), request)
                else JsonNull.also { sent += name }
            }
            val supported = type in listOf("Single", "InBroadcast", "Mailinglist")
            assertEquals(type, supported, client.resolveRequest(key, RequestDecision.Block) { true })
            assertEquals(type, if (supported) listOf("block_chat") else emptyList(), sent)
            assertTrue(client.resolveRequest(key, RequestDecision.Delete) { true })
            assertEquals("delete_chat", sent.last())
        }
    }
}
