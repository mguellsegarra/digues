package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

class LinkScanTest {
    private val id = 4L
    private val sender = ContactInfo(18, "Te\u202Est", "test@example.org", "#101010")

    @Test fun resolvesContactThroughTheOwningProfileAndKeepsServerDraft() = runBlocking {
        val client = FakeCoreClient { op, args ->
            assertEquals(id, args[0].jsonPrimitive.long)
            when (op) {
                "check_qr" -> arg(mapOf("kind" to "addr", "contact_id" to 18, "draft" to "hello"))
                "get_contact" -> {
                    assertEquals(18L, args[1].jsonPrimitive.long)
                    wire.encodeToJsonElement(sender)
                }
                else -> error(op)
            }
        }
        val link = client.inspectLink(id, "mailto:test@example.org?body=hello")
        assertEquals(LinkAction.Contact, link.action)
        assertEquals("Test", link.label)
        assertEquals("hello", link.result.draft)
    }

    @Test fun staleWithdrawConfirmationCanNeverTurnTheLinkBackOn() = runBlocking {
        var changed = false
        var writes = 0
        val client = FakeCoreClient { op, args ->
            assertEquals(id, args.first().jsonPrimitive.long)
            when (op) {
                "check_qr" -> arg(mapOf("kind" to if (changed) "reviveVerifyGroup" else "withdrawVerifyGroup"))
                "set_config_from_qr" -> { writes++; JsonNull }
                else -> error(op)
            }
        }
        val proposal = client.inspectLink(id, "openpgp4fpr:AF")
        changed = true
        assertTrue(runCatching { client.applyLinkSettings(proposal) }.isFailure)
        assertEquals(0, writes)
        val newProposal = client.inspectLink(id, "openpgp4fpr:AF")
        assertEquals(LinkAction.Revive, newProposal.action)
        client.applyLinkSettings(newProposal)
        assertEquals(1, writes)
    }

    @Test fun promptLabelsNeverEchoCredentialsOrPermitUnsafeUrls() = runBlocking {
        var response = QRResult("proxy", host = "::1", port = 5000)
        val client = FakeCoreClient { name, _ ->
            check(name == "check_qr")
            wire.encodeToJsonElement(response)
        }
        val proxy = client.inspectLink(id, "socks5://u:pw@[::1]:5000")
        assertEquals("[::1]", proxy.label)
        response = response.copy(port = 0)
        assertTrue(runCatching { client.inspectLink(id, "socks5://[::1]:0") }.isFailure)
        response = QRResult("login", address = "person@example.org")
        val code = "dclogin:person@example.org?p=test&v=1"
        assertEquals("person@example.org", client.inspectLink(id, code).label)
        assertFalse(DeepLink.parse(code).toString().contains("p=test"))
        response = QRResult("text", text = code)
        assertEquals(LinkAction.Unsupported, client.inspectLink(id, code).action)
        response = QRResult("url")
        for (invalid in listOf("file:///data", "javascript:void(0)", "https://a@b.org/login", "intent://active")) {
            assertEquals(LinkAction.Unsupported, client.inspectLink(id, invalid).action)
        }
        assertEquals(LinkAction.Web, client.inspectLink(id, "https://example.org/a").action)
    }

    @Test fun rejectsOversizeUtf8BeforeInvokingCoreOrLookingForAnEmbeddedInvite() = runBlocking {
        val client = FakeCoreClient { _, _ -> error("core must not be called") }
        val e = runCatching { client.inspectLink(id, "好".repeat(1500) + " mailto:test@example.org") }.exceptionOrNull()
        assertTrue(e is IllegalArgumentException)
    }

    @Test fun destinationMustExistAndBelongToAConfiguredAccount() = runBlocking {
        var configured = false
        var returned = 11L
        val client = FakeCoreClient { op, args ->
            when (op) {
                "get_all_account_ids" -> arg(listOf(id))
                "is_configured" -> {
                    assertEquals(id, args.first().jsonPrimitive.long)
                    arg(configured)
                }
                "get_basic_chat_info" -> {
                    check(configured)
                    assertEquals(id, args.first().jsonPrimitive.long)
                    wire.encodeToJsonElement(ChatInfo(returned, "Chat", "Single", "#001122"))
                }
                else -> error(op)
            }
        }
        assertNull(client.existingChat(ChatKey(1, 11)))
        assertNull(client.existingChat(ChatKey(id, 11)))
        configured = true
        assertNull(client.existingChat(ChatKey(id, 9)))
        assertEquals(11L, client.existingChat(ChatKey(id, 11))?.id)
        returned = 15L
        assertNull(client.existingChat(ChatKey(id, 11)))
    }

    @Test fun allRecognizedScanKindsHaveDistinctDecisions() = runBlocking {
        val options = mapOf(
            "account" to LinkAction.Relay, "login" to LinkAction.Relay, "backup2" to LinkAction.Backup,
            "backupTooNew" to LinkAction.BackupTooNew, "fprMismatch" to LinkAction.Mismatch,
            "fprWithoutAddr" to LinkAction.MissingAddress, "askJoinBroadcast" to LinkAction.Broadcast,
            "askVerifyGroup" to LinkAction.Group, "withdrawJoinBroadcast" to LinkAction.Withdraw,
            "reviveVerifyContact" to LinkAction.Revive, "text" to LinkAction.Text, "other" to LinkAction.Unsupported
        )
        for ((kind, action) in options) {
            val client = FakeCoreClient { _, _ ->
                wire.encodeToJsonElement(QRResult(kind, domain = "example.org", name = "Channel", grpname = "Group"))
            }
            assertEquals(kind, action, client.inspectLink(id, "message").action)
        }
    }
}
