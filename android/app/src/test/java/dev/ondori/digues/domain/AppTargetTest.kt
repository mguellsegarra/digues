package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.*
import java.io.IOException

internal class AppTargetTest {
    private val chat = ChatKey(7, 42)
    private val notice = MessageRoute(chat, 34, 31)
    private val parent = ChatMessage(31, 42, 23, "", 16, 110, 150, 151, ContactInfo(23, "Ada", "", "#A9309A"),
        "Webxdc", file = "train.xdc", downloadState = "Done")
    private val info = parent.copy(id = 34, viewType = "Text", file = null, isInfo = true, parentId = 31,
        systemMessageType = "WebxdcInfoMessage")

    private fun client(
        item: ChatMessage = info, app: ChatMessage = parent, href: () -> String? = { error("Unexpected lookup") }
    ) = FakeCoreClient { name, args ->
        assertEquals(7, args.first().jsonPrimitive.int)
        val message = args.last().jsonPrimitive.long
        when (name) {
            "get_message" -> wire.encodeToJsonElement(if (message == 34L) item else app)
            "get_webxdc_href" -> {
                assertEquals(34, message)
                JsonPrimitive(href())
            }
            else -> error(name)
        }
    }

    @Test fun activeAlertOverridesTheEmbeddedLinkAndOlderMessagesCanResolveItFromCore() = runTest {
        val embedded = client(info.copy(webxdcHref = "#figueres")) { throw AssertionError() }
        val destination = AppTarget(MessageKey(7, 31), parent, "#figueres")
        assertEquals(destination, embedded.resolveApp(notice))
        assertEquals(destination.copy(href = "#girona"), embedded.resolveApp(notice.copy(href = "#girona")))
        assertEquals(destination, client { "#figueres" }.resolveApp(notice))
        assertEquals(destination, client().resolveApp(notice.copy(messageId = 31, href = "#figueres")))
        assertNull(client { throw IOException() }.resolveApp(notice).href)
        assertTrue(runCatching { client { throw CancellationException() }.resolveApp(notice) }
            .exceptionOrNull() is CancellationException)
    }

    @Test fun unrelatedMissingOrMismatchedParentsNeverLaunchAnotherApp() = runTest {
        val cases = listOf(client(info.copy(parentId = null)), client(info.copy(parentId = 34)),
            client(info.copy(chatId = 44)), client(info.copy(isInfo = false)), client(info.copy(id = 33)),
            client(info.copy(systemMessageType = "Unknown")), client(info.copy(parentId = 32)),
            client(app = parent.copy(id = 33)), client(app = parent.copy(chatId = 43)),
            client(app = parent.copy(viewType = "Image")))
        for (invalid in cases) assertTrue(runCatching { invalid.resolveApp(notice) }.exceptionOrNull() is IllegalArgumentException)
    }

    @Test fun stillDownloadingIsDifferentFromReady() = runTest {
        val pending = parent.copy(downloadState = "Available", file = null)
        val app = client(app = pending) { "#girona" }.resolveApp(notice)
        assertTrue(app.message.canDownload)
        assertEquals(MessageKey(chat.accountId, parent.id), app.key)
    }
}
