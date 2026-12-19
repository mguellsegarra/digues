package dev.ondori.digues

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.PollDraft
import dev.ondori.digues.domain.PollUpdate
import java.io.IOException
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

class WebxdcCacheTest {
    private val key = MessageKey(3, 42)
    private val other = MessageKey(4, 42)
    private val cache = WebxdcCache { _, info, _ -> info.selfAddr }
    private val create = PollDraft("Where?", listOf("Girona", "Vic"), anonymous = false).creation("creator")
    private val vote = PollUpdate(1, "vote", voter = "reader", ids = listOf("o2"))

    private fun event(kind: String = "WebxdcStatusUpdate", id: MessageKey = key) =
        requireNotNull(CoreEvent.parse(buildJsonObject {
            put("contextId", id.accountId)
            putJsonObject("event") {
                put("kind", kind)
                put("chatId", 12)
                put("msgId", id.messageId)
                put("n", 11)
            }
        }))

    private fun poll(onRead: suspend (Long) -> PollUpdate?) = FakeCoreClient { name, params ->
        when (name) {
            "get_webxdc_info" -> wire.encodeToJsonElement(WebxdcInfo("Poll",
                sourceCodeUrl = PollDraft.SOURCE, selfAddr = "member-${params[0]}"))
            "get_webxdc_status_updates" -> {
                val serial = params[2].jsonPrimitive.long
                val update = onRead(serial)
                JsonPrimitive(buildJsonArray {
                    if (update != null) addJsonObject {
                        put("serial", serial + 1)
                        put("payload", wire.encodeToJsonElement(update))
                    }
                }.toString())
            }
            else -> error(name)
        }
    }

    @Test(timeout = 5000) fun aVoteDuringFirstLoadIsAppliedOnceBeforePublishing() = runBlocking {
        val started = CompletableDeferred<Unit>()
        val resume = CompletableDeferred<Unit>()
        val calls = mutableListOf<Long>()
        val client = poll { serial ->
            calls += serial
            if (serial == 0L) {
                started.complete(Unit)
                resume.await()
                create
            } else vote
        }
        val pending = async { cache.load(client, key, refresh = false) }
        started.await()
        cache.invalidate(event())
        cache.invalidate(event("MsgsChanged"))
        resume.complete(Unit)
        val result = pending.await()
        assertEquals(2L, result.serial)
        assertEquals(1, result.poll?.count("o2"))
        assertSame(result, cache.load(client, key, refresh = false))
        assertEquals(listOf(0L, 1L), calls)
    }

    @Test(timeout = 5000) fun removalDuringRefreshCannotRestoreCachedOrPendingState() = runBlocking {
        for (remove in listOf<() -> Unit>(
            { cache.invalidate(event("MsgDeleted")) },
            { cache.invalidate(event("WebxdcInstanceDeleted")) },
            { cache.forget(key.accountId) }
        )) {
            val started = CompletableDeferred<Unit>()
            val resume = CompletableDeferred<Unit>()
            val client = poll { serial ->
                if (serial == 0L) create else {
                    started.complete(Unit)
                    resume.await()
                    vote
                }
            }
            assertEquals(1L, cache.load(client, key, refresh = false).serial)
            cache.invalidate(event())
            val pending = async { runCatching { cache.load(client, key, refresh = false) } }
            started.await()
            remove()
            resume.complete(Unit)
            assertTrue(pending.await().isFailure)
            assertTrue(runCatching { cache.load(poll { throw IOException() }, key, refresh = false) }.isFailure)
        }
    }

    @Test(timeout = 5000) fun sameIdsStayIndependentAndReadFailuresRetryFromLastSerial() = runBlocking {
        val next = poll { if (it == 0L) create else vote }
        val a = cache.load(next, key, refresh = false)
        val b = cache.load(next, other, refresh = false)
        assertNotEquals(a.voter, b.voter)
        cache.invalidate(event())
        assertSame(b, cache.load(next, other, refresh = false))
        val failed = poll { throw IOException() }
        assertSame(a, cache.load(failed, key, refresh = false))
        assertTrue(runCatching { cache.load(failed, key, refresh = true) }.isFailure)
        val fresh = cache.load(next, key, refresh = false)
        assertEquals(2L, fresh.serial)
        assertEquals(1, fresh.poll?.total)
        cache.invalidate(event("EventChannelOverflow", MessageKey(0, 0)))
        assertNotSame(fresh, cache.load(next, key, refresh = false))
        assertNotSame(b, cache.load(next, other, refresh = false))
    }

    @Test(timeout = 5000) fun anUpdateStormHandsOffToTheNextCoalescedRead() = runBlocking {
        val started = CompletableDeferred<Unit>()
        val resume = CompletableDeferred<Unit>()
        val again = CompletableDeferred<Unit>()
        val finish = CompletableDeferred<Unit>()
        val client = poll { serial ->
            when (serial) {
                0L -> { started.complete(Unit); resume.await(); create }
                1L -> { again.complete(Unit); finish.await(); vote }
                else -> PollUpdate(1, "retract", voter = "reader")
            }
        }
        val pending = async { cache.load(client, key, refresh = false) }
        started.await()
        cache.invalidate(event())
        resume.complete(Unit)
        again.await()
        cache.invalidate(event())
        finish.complete(Unit)
        assertEquals(2L, pending.await().serial)
        val next = cache.load(client, key, refresh = false)
        assertEquals(3L, next.serial)
        assertEquals(0, next.poll?.total)
    }
}
