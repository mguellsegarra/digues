package dev.ondori.digues.core

import java.io.IOException
import java.util.concurrent.LinkedBlockingQueue
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.flow.take
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

internal class FakeCoreClient(val respond: suspend (String, JsonArray) -> JsonElement) : CoreClient {
    override suspend fun request(method: String, params: JsonArray) = respond(method, params)
}

private class TestTransport : RpcTransport {
    val outgoing = Channel<JsonObject>(Channel.UNLIMITED)
    val responses = LinkedBlockingQueue<String>()
    override fun request(data: ByteArray) =
        outgoing.trySend(wire.parseToJsonElement(data.decodeToString()).jsonObject).isSuccess
    override fun nextResponse() = responses.take().takeIf(String::isNotEmpty)?.encodeToByteArray()
    override fun close() { responses.offer("") }
}

class RPCClientTest {
    @Test(timeout = 5000) fun routesOutOfOrderAndCancelledCalls() = runBlocking {
        val transport = TestTransport()
        RPCClient(transport).use { client ->
            val cancelled = async { client.getAllAccountIds() }
            val first = transport.outgoing.receive()
            assertEquals("2.0", first.getValue("jsonrpc").jsonPrimitive.content)
            assertEquals(JsonArray(emptyList()), first["params"])
            cancelled.cancelAndJoin()
            assertEquals(0, client.pendingCount)
            val a = async { client.getSelectedAccountId() }
            val second = transport.outgoing.receive().getValue("id")
            val b = async { client.getChatlistEntries(42, query = "雪🌦️") }
            val third = transport.outgoing.receive()
            assertEquals(arg(listOf(42, null, "雪🌦️", null)), third["params"])
            transport.responses.put("""{"id":${first["id"]},"result":[77]}""")
            transport.responses.put("""{"id":${third["id"]},"result":[99,10]}""")
            transport.responses.put("""{"id":$second,"result":null}""")
            assertEquals(listOf(99L, 10L), b.await())
            assertNull(a.await())
            assertEquals(0, client.pendingCount)
        }
    }

    @Test(timeout = 5000) fun rpcFailureAffectsOnlyItsCaller() = runBlocking {
        val transport = TestTransport()
        RPCClient(transport).use { client ->
            val a = async { runCatching { client.addAccount() }.exceptionOrNull() }
            val id = transport.outgoing.receive()["id"]
            transport.responses.put("""{"id":$id,"error":{"code":-42,"message":"rpc"}}""")
            assertEquals(-42, (a.await() as CoreError).code)
            val b = async { client.addAccount() }
            transport.responses.put("""{"id":${transport.outgoing.receive()["id"]},"result":34}""")
            assertEquals(34L, b.await())
        }
    }

    @Test(timeout = 5000) fun channelCloseFailsPendingAndFutureRequests() = runBlocking {
        val transport = TestTransport()
        RPCClient(transport).use { client ->
            val a = async { runCatching { client.addAccount() }.exceptionOrNull() }
            transport.outgoing.receive()
            transport.close()
            assertTrue(a.await() is IOException)
            assertTrue(runCatching { client.getAllAccountIds() }.exceptionOrNull() is IOException)
            assertEquals(0, client.pendingCount)
        }
    }

    @Test(timeout = 5000) fun eventsSkipMalformedEntriesAndRetainUnknownKinds() = runBlocking {
        var index = 0
        val fake = FakeCoreClient { method, _ ->
            assertEquals("get_next_event_batch", method)
            if (index++ == 0) wire.parseToJsonElement("""[
                {"contextId":7,"event":{"kind":"IncomingMsg","msgId":11,"chatId":14}},
                {"contextId":7,"event":{"kind":"IncomingMsg"}},
                {"contextId":2,"event":{"kind":"IncomingCall","msg_id":11,"chat_id":14,"place_call_info":"sdp","has_video":true}},
                {"contextId":7,"event":{"kind":"FutureEvent"}},
                {"contextId":0,"event":{"kind":"EventChannelOverflow","n":10}}
            ]""") else JsonArray(emptyList())
        }
        val dispatcher = EventDispatcher(fake)
        val items = async(start = CoroutineStart.UNDISPATCHED) { dispatcher.events.take(4).toList() }
        val reader = dispatcher.start(this)
        assertSame(reader, dispatcher.start(this))
        reader.join()
        assertNull(dispatcher.failure.value)
        val batch = items.await()
        assertTrue(batch[0].affects(ChatKey(7, 14)))
        assertFalse(batch[1].affects(ChatKey(7, 14)))
        assertEquals(11L, batch[1].msgId)
        assertEquals("sdp", batch[1].callInfo)
        assertEquals(true, batch[1].hasVideo)
        assertEquals("FutureEvent", batch[2].kind)
        assertTrue(batch[3].affects(ChatKey(99, 14)))
        assertEquals(10uL, batch[3].skipped)
    }

    @Test fun nullArgumentsAndDraftOrder() = runBlocking {
        val fake = FakeCoreClient { method, params ->
            assertEquals("misc_set_draft", method)
            assertEquals(arg(listOf(3, 10, "draft", null, null, 55, null)), params)
            JsonNull
        }
        fake.setDraft(ChatKey(3, 10), "draft", 55)
    }

    @Test(timeout = 5000) fun malformedResultIsLocalToItsRequestAndCancelledResultsAreIgnored() = runBlocking {
        val transport = TestTransport()
        RPCClient(transport).use { client ->
            val cancelled = async { client.addAccount() }
            val stale = transport.outgoing.receive()["id"]
            cancelled.cancelAndJoin()
            val intact = async { client.getAllAccountIds() }
            val id = transport.outgoing.receive()["id"]
            transport.responses.put("""{"id":$stale,"error":false}""")
            for (fragment in listOf("", ""","error":false""", ""","error":{"code":3,"message":[]}""")) {
                val bad = async { runCatching { client.addAccount() }.exceptionOrNull() }
                val other = transport.outgoing.receive()["id"]
                transport.responses.put("""{"id":$other$fragment}""")
                assertTrue(bad.await() is SerializationException)
                assertEquals(1, client.pendingCount)
            }
            transport.responses.put("""{"id":$id,"error":null,"result":[3,4]}""")
            assertEquals(listOf(3L, 4L), intact.await())
            assertEquals(0, client.pendingCount)
        }
    }

    @Test(timeout = 5000) fun unrouteableResponsesFailTheChannel() = runBlocking {
        val transport = TestTransport()
        RPCClient(transport).use { client ->
            val waiting = async { runCatching { client.getAllAccountIds() }.exceptionOrNull() }
            val id = transport.outgoing.receive()["id"]
            transport.responses.put("""{"id":"$id","result":[3,4]}""")
            val error = waiting.await()
            assertTrue(error is SerializationException)
            val next = runCatching { client.getSelectedAccountId() }.exceptionOrNull()
            assertTrue(next is SerializationException)
            assertEquals(error?.message, next?.message)
            assertTrue(transport.outgoing.tryReceive().isFailure)
            assertEquals(0, client.pendingCount)
        }
    }

    @Test(timeout = 5000) fun invalidEventsDoNotEndTheStreamOrReachConsumers() = runBlocking {
        val invalid = listOf(
            """{"kind":"ChatDeleted","chat_id":-1}""",
            """{"kind":"MsgsNoticed","chatId":4294967296}""",
            """{"kind":"ChatModified","chatId":"1"}""",
            """{"kind":"ChatlistItemChanged","chatId":{}}""",
            """{"kind":"MsgDeleted","chatId":2}""",
            """{"kind":"IncomingCall","msg_id":4,"chat_id":2,"place_call_info":"sdp","has_video":"false"}""",
            """{"kind":"IncomingCallAccepted","msg_id":4,"chat_id":2,"from_this_device":[]}""",
            """{"kind":"IncomingWebxdcNotify","chatId":4,"msgId":7,"text":{},"contactId":3}""",
            """{"kind":"WebxdcRealtimeData","msgId":7,"data":[256]}""",
            """{"kind":"WebxdcRealtimeData","msgId":7,"data":[1,"0"]}""",
            """{"kind":"WebxdcRealtimeData","msgId":7,"data":[[]]}""",
            """{"kind":"ImexProgress","progress":65536}""",
            """{"kind":"Info","msg":false}""",
            """{"kind":"EventChannelOverflow","n":-1}""",
            """{"kind":14}"""
        )
        var calls = 0
        val fake = FakeCoreClient { _, _ ->
            when (calls++) {
                0 -> JsonArray(invalid.map { wire.parseToJsonElement("""{"contextId":1,"event":$it}""") })
                1 -> wire.parseToJsonElement("""[
                    {"contextId":4294967295,"event":{"kind":"ChatDeleted","chat_id":3}},
                    {"contextId":1,"event":{"kind":"ChatlistItemChanged","chatId":null}},
                    {"contextId":1,"event":{"kind":"WebxdcRealtimeData","msgId":7,"data":[0,128,255]}},
                    {"contextId":1,"event":{"kind":"IncomingWebxdcNotify","msgId":7,"chatId":12,
                        "text":"Test","contactId":42,"href":null}},
                    {"contextId":0,"event":{"kind":"EventChannelOverflow","n":18446744073709551615}}
                ]""")
                else -> JsonArray(emptyList())
            }
        }
        val events = EventDispatcher(fake)
        val valid = async(start = CoroutineStart.UNDISPATCHED) { events.events.take(5).toList() }
        events.start(this).join()
        assertNull(events.failure.value)
        assertEquals(3, calls)
        val batch = valid.await()
        assertEquals(4294967295L, batch.first().contextId)
        assertEquals(3L, batch.first().chatId)
        assertTrue(batch[1].affects(ChatKey(1, 3)))
        assertArrayEquals(byteArrayOf(0, -128, -1), batch[2].realtimeData)
        assertEquals(42L, batch[3].contactId)
        assertEquals("Test", batch[3].text)
        assertNull(batch[3].href)
        assertEquals(ULong.MAX_VALUE, batch.last().skipped)
    }

    @Test fun loginUsesTheCoreTransportSchemaAndKeepsCredentialsOutOfDescriptions() = runBlocking {
        val login = TransportLogin("ada@example.org", "local-test", imapSecurity = TransportLogin.SocketSecurity.Ssl,
            imapPort = 993, smtpSecurity = TransportLogin.SocketSecurity.StartTls, smtpPort = 587,
            certificateChecks = TransportLogin.CertificateChecks.Strict)
        assertFalse(login.toString().contains(login.password))
        val expected = wire.parseToJsonElement("""[3,{"addr":"ada@example.org","password":"local-test",
            "imapPort":993,"imapSecurity":"ssl","smtpPort":587,"smtpSecurity":"starttls",
            "certificateChecks":"strict"}]""")
        FakeCoreClient { method, params ->
            assertEquals("add_or_update_transport", method)
            assertEquals(expected, params)
            JsonNull
        }.addOrUpdateTransport(3, login)
        assertThrows(IllegalArgumentException::class.java) { TransportLogin("", "", imapPort = -1) }
        assertThrows(IllegalArgumentException::class.java) { TransportLogin("", "", smtpPort = 65536) }
        Unit
    }
}
