package dev.ondori.digues.webxdc

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import java.io.File
import java.io.IOException
import java.nio.file.Files
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

class AppSitesTest {
    private val first = MessageKey(2, 14)
    private val second = first.copy(accountId = 65538)
    private val third = first.copy(messageId = 15)

    private fun files(body: suspend (File) -> Unit) = runBlocking {
        val root = Files.createTempDirectory("digues-sites-").toFile()
        try { body(root) } finally { root.deleteRecursively() }
    }

    @Test fun onlyConfirmedDeletionsAreSweptAcrossLaunches() = files { root ->
        val cleared = mutableListOf<MessageKey>()
        val instance = AppSites({ root }) { cleared.add(it.key) }
        val unrelated = File(root, "acc0-msg0.localhost").apply { writeText("unchanged") }
        for (key in listOf(first, second, third)) instance.remember(key)
        var accountRemoved = false
        val core = FakeCoreClient { name, args ->
            when (name) {
                "get_all_account_ids" -> arg(if (accountRemoved) listOf(2L) else listOf(2L, 65538L))
                "get_existing_msg_ids" -> {
                    val account = args[0].jsonPrimitive.long
                    val ids = args[1].jsonArray.map { it.jsonPrimitive.long }
                    if (account == 2L) assertEquals(setOf(14L, 15L), ids.toSet()) else assertEquals(listOf(14L), ids)
                    arg(if (account == 2L) listOf(15L) else ids)
                }
                else -> error(name)
            }
        }
        instance.sweep(core) { it == first }
        assertTrue(cleared.isEmpty())
        val restarted = AppSites({ root }) { cleared.add(it.key) }
        accountRemoved = true
        restarted.sweep(core) { false }
        assertEquals(setOf(first, second), cleared.toSet())
        assertEquals(2, cleared.size)
        assertEquals("unchanged", unrelated.readText())
        assertEquals(2, requireNotNull(root.list()).size)
    }

    @Test fun neitherAnRpcFailureNorAFailedWebViewClearLosesTheMarker() = files { root ->
        val instance = AppSites({ root }) { throw IOException() }
        instance.remember(first)
        val client = FakeCoreClient { name, _ ->
            if (name == "get_all_account_ids") arg(listOf(2)) else throw IOException()
        }
        assertTrue(runCatching { instance.sweep(client) { false } }.exceptionOrNull() is IOException)
        assertEquals(1, requireNotNull(root.list()).size)
        val gone = FakeCoreClient { _, _ -> JsonArray(emptyList()) }
        assertTrue(runCatching { instance.sweep(gone) { false } }.exceptionOrNull() is IOException)
        assertEquals(1, requireNotNull(root.list()).size)
        val site = CompletableDeferred<MessageKey>()
        AppSites({ root }) { site.complete(it.key) }.sweep(gone) { false }
        assertTrue(site.isCompleted)
        assertEquals(first, site.await())
        assertTrue(requireNotNull(root.list()).isEmpty())
    }

    @Test fun concurrentOpenIsExcludedFromAnEarlierSnapshot() = files { root ->
        val cleared = mutableListOf<MessageKey>()
        val instance = AppSites({ root }) { cleared.add(it.key) }
        instance.remember(first)
        val core = FakeCoreClient { _, _ ->
            instance.remember(second)
            JsonArray(emptyList())
        }
        instance.sweep(core) { false }
        assertEquals(listOf(first), cleared)
        assertEquals(1, requireNotNull(root.list()).size)
    }
}
