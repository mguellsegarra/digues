package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.R
import dev.ondori.digues.UserError
import dev.ondori.digues.core.*
import java.io.IOException
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.*

class ProfileCodeTest {
    private val source = "mailto:qa@example.org"
    private fun classify(kind: String) = FakeCoreClient { name, args ->
        assertEquals("check_qr", name)
        assertEquals(7, args.first().jsonPrimitive.int)
        assertEquals(source, args[1].jsonPrimitive.content)
        buildJsonObject { put("kind", kind) }
    }

    @Test fun anExistingProfileNeverStartsRegistrationOrJoinsAChat() = runTest {
        val existing = ProfileCode.link("  $source ")
        for (kind in listOf("backup2", "login")) assertEquals(kind, existing.resolve(classify(kind), 7).kind)
        for (kind in listOf("account", "addr", "askVerifyContact", "askVerifyGroup", "askJoinBroadcast", "fprOk", "url")) {
            val failure = runCatching { existing.resolve(classify(kind), 7) }.exceptionOrNull()
            assertEquals(R.string.d_this_isn_t_a_qr_code_for_linking_a_device, (failure as UserError).resource)
        }
    }

    @Test fun anInvitationCannotSilentlyReceiveAnotherDevicesPrivateHistory() = runTest {
        val invitation = ProfileCode.invite("Share $source")
        for (kind in listOf("account", "addr", "askVerifyContact", "askVerifyGroup", "askJoinBroadcast", "fprOk", "login")) {
            assertEquals(kind, invitation.resolve(classify(kind), 7).kind)
        }
        for (kind in listOf("backup2", "proxy", "text")) {
            val failure = runCatching { invitation.resolve(classify(kind), 7) }.exceptionOrNull()
            assertEquals(R.string.d_this_code_can_t_create_a_profile, (failure as UserError).resource)
        }
    }

    @Test fun invalidInputStaysLocalAndTransferVersionsGiveSpecificErrors() = runTest {
        val client = FakeCoreClient { _, _ -> error("invalid code reached the core") }
        for (value in listOf("   ", "é".repeat(2050))) {
            assertTrue(runCatching { ProfileCode.link(value).resolve(client, 7) }.exceptionOrNull() is UserError)
        }
        for (code in listOf(ProfileCode.link(source), ProfileCode.invite(source))) {
            val failure = runCatching { code.resolve(classify("backupTooNew"), 7) }.exceptionOrNull()
            assertEquals(R.string.d_the_other_device_uses_a_newer_version_update_digues_first, (failure as UserError).resource)
            assertFalse(code.toString().contains(source))
        }
    }

    @Test fun retryingAJoinUsesOnlyTheOriginalAccountAndNeverRegistersAgain() = runTest {
        val invite = ChatInvitation(17, QRResult("askVerifyGroup"), source)
        var calls = 0
        val client = FakeCoreClient { name, args ->
            assertEquals("secure_join", name)
            assertEquals(17, args[0].jsonPrimitive.int)
            assertEquals(source, args[1].jsonPrimitive.content)
            if (calls++ == 0) throw IOException()
            JsonPrimitive(35)
        }
        assertTrue(runCatching { invite.join(client) }.exceptionOrNull() is IOException)
        assertEquals(ChatKey(17, 35), invite.join(client))
        assertEquals(2, calls)
        assertFalse(invite.toString().contains(source))
    }

    @Test fun aFailedDraftReadNeverLetsAnInvitationOverwriteTheComposer() = runTest {
        val invite = ChatInvitation(14, QRResult("addr", contactId = 24, draft = "Bon dia"), source)
        var loads = 0
        var writes = 0
        val client = FakeCoreClient { name, args ->
            assertEquals(14, args[0].jsonPrimitive.int)
            when (name) {
                "get_contact" -> wire.encodeToJsonElement(ContactInfo(24, "Quim", "qa@example.org", "#ef1234"))
                "create_chat_by_contact_id" -> JsonPrimitive(10)
                "get_draft" -> when (loads++) {
                    0 -> throw IOException()
                    1 -> wire.encodeToJsonElement(ChatMessage(6, 10, 1, "Bonjour", 0, 0, 0, 0,
                        ContactInfo(1, "Júlia", "j@example.org", "#ef1234"), "Text"))
                    else -> JsonNull
                }
                "misc_set_draft" -> {
                    assertEquals(10, args[1].jsonPrimitive.int)
                    assertEquals("Bon dia", args[2].jsonPrimitive.content)
                    writes++
                    JsonNull
                }
                else -> error(name)
            }
        }
        assertTrue(runCatching { invite.join(client) }.exceptionOrNull() is IOException)
        assertEquals(0, writes)
        assertEquals(ChatKey(14, 10), invite.join(client))
        assertEquals(0, writes)
        assertEquals(ChatKey(14, 10), invite.join(client))
        assertEquals(1, writes)
    }
}
