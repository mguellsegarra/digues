package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.channels.Channel
import kotlinx.serialization.json.*

class RemoteStickerPackTest {
    private val ref = StickerRef("minai", "minai-2-3", "2", BotInvite("code", "a".repeat(40), "bot@example.org"))
    private val late = CompletableDeferred<Unit>()
    private val download = RemoteStickerPack(17, ref, "Minai") { late.await() }
    private val arrivals = Channel<Int>(Channel.UNLIMITED)
    private val progress = Channel<PackProgress>(Channel.UNLIMITED)
    private val events = MutableSharedFlow<CoreEvent>()
    private val states = mutableListOf<PackProgress>()
    private var contact = ContactInfo(20, "Minai", "bot@example.org", "#ef1234", isKeyContact = true, e2eeAvail = true)
    private var chat = ChatInfo(54, "Minai", "Single", "#ef1234", contactIds = listOf(20), isEncrypted = true, canSend = true)
    private val message = ChatMessage(91, 54, 20, "", 26, 0, 0, 0, contact, "Webxdc",
        file = "pack.xdc", fileName = "minai.stickers.xdc")
    private var sent = message.copy(id = 85, fromId = 1, text = ref.command, viewType = "Text", file = null, fileName = null)
    private var incoming = emptyList<ChatMessage>()
    private var requested = 0
    private var deleted = 0
    private var reads = 0
    private var active = true
    private var beforeSend = {}
    private val client = FakeCoreClient { name, args ->
        assertEquals(17, args[0].jsonPrimitive.int)
        when (name) {
            "check_qr" -> wire.encodeToJsonElement(QRResult("askVerifyContact", contactId = 20))
            "get_contact" -> wire.encodeToJsonElement(contact)
            "get_chat_id_by_contact_id" -> JsonPrimitive(54)
            "get_full_chat_by_id" -> wire.encodeToJsonElement(chat).also { beforeSend() }
            "send_msg" -> {
                requested++
                assertEquals(54, args[1].jsonPrimitive.int)
                assertEquals("/pack minai 2", args[2].jsonObject["text"]?.jsonPrimitive?.content)
                JsonPrimitive(85)
            }
            "get_chat_media" -> {
                arrivals.trySend(++reads)
                assertEquals(54, args[1].jsonPrimitive.int)
                JsonArray(incoming.map { JsonPrimitive(it.id) })
            }
            "get_messages" -> buildJsonObject {
                for (id in args[1].jsonArray.map { it.jsonPrimitive.long }) {
                    val m = incoming.single { it.id == id }
                    put(id.toString(), JsonObject(wire.encodeToJsonElement(m).jsonObject + ("kind" to JsonPrimitive("message"))))
                }
            }
            "get_message" -> wire.encodeToJsonElement(sent)
            "delete_messages_for_all" -> {
                assertEquals(listOf(JsonPrimitive(85)), args[1].jsonArray.toList())
                deleted++
                JsonNull
            }
            else -> throw AssertionError(name)
        }
    }

    private suspend fun signal(account: Long, chat: Long) {
        events.emit(requireNotNull(CoreEvent.parse(buildJsonObject {
            put("contextId", account)
            putJsonObject("event") { put("kind", "IncomingMsg"); put("chatId", chat); put("msgId", 91) }
        })))
    }

    private suspend fun fetch() {
        download.receive(client, events, { active }, { m ->
            PackManifest("Minai", listOf(PackEntry("image", "2.png", "")), 1, if (m.id == 91L) ref.part else "other")
        }) { states.add(it); progress.trySend(it) }
    }

    @Test fun anInviteNeverWritesCredentialsInTheDescription() {
        assertFalse(ref.toString().contains("code"))
        assertFalse(ref.toString().contains("bot@example.org"))
    }

    @Test fun matchingRepliesUseOnlyTheRequestedIdChatSenderAndAccount() = runBlocking {
        incoming = listOf(message.copy(id = 81), message, message.copy(id = 93, fromId = 25),
            message.copy(id = 94, chatId = 55), message.copy(id = 95), message.copy(id = 96, downloadState = "Available"))
        withTimeout(5_000) { fetch() }
        assertEquals(message.id, (states.last() as PackProgress.Ready).message.id)
        assertEquals(1, requested)
        assertEquals(1, deleted)
    }

    @Test fun anEditedCommandIsNeverDeleted() = runBlocking {
        incoming = listOf(message)
        sent = sent.copy(text = "Manual")
        withTimeout(5_000) { fetch() }
        assertTrue(states.last() is PackProgress.Ready)
        assertEquals(0, deleted)
    }

    @Test fun afterTimeoutTheBotChatIsAvailableAndDismissalKeepsTheQueuedRequest() = runBlocking {
        withTimeout(5_000) {
            val wait = launch { fetch() }
            assertEquals(PackProgress.Connecting, progress.receive())
            val waiting = progress.receive() as PackProgress.Waiting
            assertEquals(ChatKey(17, 54), waiting.key)
            assertFalse(waiting.late)
            assertEquals(1, arrivals.receive())
            signal(18, 54)
            signal(17, 55)
            signal(17, 54)
            assertEquals(2, arrivals.receive())
            late.complete(Unit)
            assertTrue((progress.receive() as PackProgress.Waiting).late)
            wait.cancelAndJoin()
            assertEquals(2, reads)
        }
        assertEquals(0, deleted)
        assertEquals(1, requested)
        assertEquals(0, events.subscriptionCount.value)
    }

    @Test fun blockedAndMismatchedContactsAreRejectedBeforeAnyMessage() = runBlocking {
        contact = contact.copy(isBlocked = true)
        fetch()
        assertTrue(states.last() is PackProgress.Failed)
        contact = contact.copy(isBlocked = false, address = "another@example.org")
        fetch()
        assertTrue(states.last() is PackProgress.Failed)
        contact = contact.copy(address = "bot@example.org")
        chat = chat.copy(contactIds = listOf(21))
        fetch()
        assertTrue(states.last() is PackProgress.Failed)
        assertEquals(0, requested)
    }

    @Test fun aProfileChangeDuringSetupStopsTheSend() = runBlocking {
        beforeSend = { active = false }
        assertTrue(runCatching { fetch() }.exceptionOrNull() is CancellationException)
        assertEquals(0, requested)
        assertEquals(0, events.subscriptionCount.value)
    }

    @Test fun noCommandIsSentBeforeTheEncryptedChatIsReady() = runBlocking {
        chat = chat.copy(isEncrypted = false)
        val inspected = CompletableDeferred<Unit>()
        beforeSend = { inspected.complete(Unit) }
        withTimeout(5_000) {
            val wait = launch { fetch() }
            inspected.await()
            assertEquals(0, requested)
            assertEquals(PackProgress.Connecting, progress.receive())
            chat = chat.copy(isEncrypted = true)
            signal(17, 54)
            assertTrue(progress.receive() is PackProgress.Waiting)
            wait.cancelAndJoin()
            assertEquals(1, requested)
        }
    }
}
