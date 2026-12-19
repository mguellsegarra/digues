package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.ChatKey

class IdentityTest {
    @Test fun base32RandomBytesMapEvenlyToSixGroups() {
        val key = RecoveryKey.generate(object : java.security.SecureRandom() {
            override fun nextBytes(bytes: ByteArray) {
                for (i in bytes.indices) bytes[i] = (i + 24).toByte()
            }
        })
        assertEquals("YZ23-4567-ABCD-EFGH-IJKL-MNOP", key)
        assertEquals(key, RecoveryKey.parse(key.lowercase().replace("-", " \n")))
    }

    @Test fun toleratesLookalikesButKeepsOldPassphrasesOutOfKeyStorage() {
        assertEquals("OIBA-BCDE-FGHI-JKLM-NOPQ-RSTU", RecoveryKey.parse("018a bcde-fghi-JKLM-NOPQ-rstu"))
        assertNull(RecoveryKey.parse("9".repeat(24)))
        assertNull(RecoveryKey.parse("a".repeat(23)))
        assertNull(RecoveryKey.parse("a".repeat(25)))
        assertTrue(RecoveryKey.wrongKey("Decryption failed"))
        assertFalse(RecoveryKey.wrongKey("No space left on device"))
    }

    @Test fun chatTargetsRequireBothIdsAndRejectSpecialIdsAndAmbiguousKeys() {
        val link = "digues://chat?accountId=17&chatId="
        assertEquals(DeepLink.Chat(ChatKey(17, 990)), DeepLink.parse(link + "990"))
        assertEquals(DeepLink.Chat(ChatKey(17, 4294967295)), DeepLink.parse(link + "4294967295"))
        for (invalid in listOf("", "9", "0", "-1", "+18", "19&chatId=20", "17&%63hatId=10",
            "4294967296", "%2018", "１２", "17&accountId=2")) assertNull(invalid, DeepLink.parse(link + invalid))
        assertNull(DeepLink.parse("digues://chat?chatId=17"))
        assertNull(DeepLink.parse("digues://chat?chatId=17&accountId=0"))
    }

    @Test fun onlyAnIsolatedSharedInviteBypassesRecipientSelection() {
        val code = "ab".repeat(20) + "&a=alice%40example.org&n=Mar%C3%ADa"
        val core = "https://i.delta.chat/#$code"
        val shared = "https://i.digues.me/#$code"
        assertEquals(shared, DeepLink.shareable(core))
        assertEquals(core, DeepLink.pasted("Chat with me on Digues $shared now"))
        assertEquals(core, DeepLink.pasted("#$code"))
        assertEquals(core, DeepLink.sharedInvite(listOf(" $shared ")))
        assertEquals(DeepLink.Qr(core), DeepLink.parse("digues://invite#$code"))
        assertNull(DeepLink.sharedInvite(listOf("Join me $shared")))
        assertNull(DeepLink.sharedInvite(listOf(shared, shared)))
        assertNull(DeepLink.sharedInvite(listOf("dcaccount:example.org")))
        assertNull(DeepLink.parse("https://i.digues.me.evil.test/#$code"))
        assertNull(DeepLink.parse("https://someone@i.digues.me/#$code"))
        assertNull(DeepLink.parse("https://i.digues.me/#" + "ǽ".repeat(2200)))
    }

    @Test fun recognizedCodesReachTheCoreUnchanged() {
        val cases = listOf("dcaccount:https://example.org/new", "dclogin:alice@example.org", "openpgp4fpr:AF", "mailto:a@example.org")
        for (value in cases) assertEquals(DeepLink.Qr(value), DeepLink.parse(value))
        assertNull(DeepLink.parse("file:///data/local/tmp"))
        assertNull(DeepLink.parse("intent://invite"))
    }

    @Test fun secretPasteDetectionCoversWrappedCodesAndVersionedDeviceTransfers() {
        for (text in listOf("link:\nDCLOGIN:user@example.org", "  DcBackup5:local", "dcaccount:relay",
            "dclogin:", "   DCBACKUP2:")) assertTrue(DeepLink.containsCredential(text))
        for (text in listOf("mailto:contact@example.org", "dcaccount", "openpgp4fpr:AF", ""))
            assertFalse(DeepLink.containsCredential(text))
    }
}
