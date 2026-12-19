package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*

class StorageTest {
    private val regular = ChatListItem(12, "Family", "", "Group")
    private val work = regular.copy(id = 13L, name = "Work")
    private val chats = mapOf(12L to regular, 13L to work, 14L to regular.copy(id = 14, isSelfTalk = true),
        15L to regular.copy(id = 15, isDeviceTalk = true))
    private fun attachment(id: Long, chat: Long, path: String, bytes: Long = 26L, type: String = "Image") =
        StoredAttachment(MessageKey(1, id), chat, path, path, type, bytes, 125)
    private fun usage(vararg items: StoredAttachment) = StorageUsage.measure(1, 200, 19, items.toList(), chats)

    @Test fun physicalSizeCountsEachFileOnceAndReconcilesDatabaseAndCache() {
        val report = usage(attachment(21, 12, "a"), attachment(23, 12, "a"), attachment(24, 13, "b", 30, "Webxdc"),
            attachment(25, 12, "s", 10, "Sticker"), attachment(26, 13, "e", 0))
        assertEquals(219L, report.total)
        assertEquals(26L, report.sizes[StorageKind.Media])
        assertEquals(144L, report.sizes[StorageKind.Messages])
        assertEquals(listOf(36L, 30L), report.chats.map { it.second })
        assertEquals(listOf(24L, 23L), report.items.map { it.file.key.messageId })
        assertEquals(listOf(21L, 23L), report.deletionIds(report.review(StorageKind.Media, 12), 12))
    }

    @Test fun aReferenceInSavedMessagesDeviceTalkOrAnUnknownChatProtectsAllCopies() {
        for (chat in listOf(14L, 15L, 42L)) {
            val report = usage(attachment(21, 12, "a"), attachment(24, chat, "a"))
            assertTrue(report.items.isEmpty())
        }
    }

    @Test fun refuseChangedSelectionAndNeverDeleteCopiesInAnotherChatFromASingleChat() {
        val original = usage(attachment(21, 12, "a"))
        val shared = usage(attachment(21, 12, "a"), attachment(24, 13, "a"))
        assertTrue(shared.review(null, 13).isEmpty())
        assertThrows(IllegalArgumentException::class.java) { shared.deletionIds(original.items, null) }
        assertThrows(IllegalArgumentException::class.java) { shared.deletionIds(shared.items, 13) }
        assertEquals(listOf(21L, 24L), shared.deletionIds(shared.items, null))
        assertThrows(IllegalArgumentException::class.java) {
            usage(attachment(23, 12, "b").copy(key = MessageKey(2, 23)))
        }
    }

    @Test fun onlyAShorterRetentionTimeCanDeleteMessagesNow() {
        assertTrue(warnBeforeDelete(0, 3600))
        assertTrue(warnBeforeDelete(86400, 3600))
        assertFalse(warnBeforeDelete(3600, 86400))
        assertFalse(warnBeforeDelete(3600, 0))
        assertFalse(warnBeforeDelete(3600, 3600))
    }
}
