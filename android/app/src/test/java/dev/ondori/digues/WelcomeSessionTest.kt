package dev.ondori.digues

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.FakeCoreClient
import dev.ondori.digues.core.arg
import java.io.IOException
import kotlinx.coroutines.*
import kotlinx.serialization.json.JsonPrimitive

class WelcomeSessionTest {
    @Test(timeout = 5000) fun duplicateReadersUseOneInviteOnlyForTheirOwnSetup() = runBlocking {
        var requests = 0
        val gate = CompletableDeferred<Unit>()
        val client = FakeCoreClient { name, params ->
            assertEquals("get_chat_securejoin_qr_code", name)
            val call = ++requests
            assertEquals(arg(listOf(if (call == 2) 12L else 9L, null)), params)
            gate.await()
            JsonPrimitive("invite-$call")
        }
        val first = WelcomeSession(9)
        val file = async(start = CoroutineStart.UNDISPATCHED) { first.invite(client) }
        val screen = async(start = CoroutineStart.UNDISPATCHED) { first.invite(client) }
        assertEquals(1, requests)
        gate.complete(Unit)
        assertEquals("invite-1", file.await())
        assertEquals(file.await(), screen.await())
        assertEquals("invite-2", WelcomeSession(12).invite(client))
        assertEquals("invite-3", WelcomeSession(9).invite(client))
    }

    @Test fun failedReadCanBeRetriedWithoutCachingAnEmptyCode() = runBlocking {
        val setup = WelcomeSession(4)
        var calls = 0
        val client = FakeCoreClient { _, _ ->
            if (++calls == 1) throw IOException()
            JsonPrimitive("retried")
        }
        assertTrue(runCatching { setup.invite(client) }.exceptionOrNull() is IOException)
        assertEquals("retried", setup.invite(client))
        assertEquals("retried", setup.invite(client))
        assertEquals(2, calls)
    }
}
