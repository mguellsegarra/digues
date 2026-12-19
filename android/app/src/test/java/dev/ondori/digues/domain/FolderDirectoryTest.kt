package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import java.io.IOException
import kotlinx.coroutines.runBlocking

internal class FolderDirectoryTest {
    private val name = folderFileName("ada@example.org")
    private val previous = name.removeSuffix(".json") + ".previous.json"
    private val link = FolderLink("content://local/test", name)
    private val before = ProfileOptions(folderSync = link, folderRevision = 1.0,
        folders = listOf(Folder("Viatges", include = setOf("groups"))))
    private val first = FolderSnapshot.from(before, emptyList(), 0).bytes()
    private val edited = before.copy(showTags = true, folderRevision = 2.0)
    private val latest = FolderSnapshot.from(edited, emptyList(), 0).bytes()

    private class Directory : FolderDirectory {
        val content = mutableMapOf<String, ByteArray>()
        var fail: String? = null
        var creations = 0
        var truncated = false
        var beforePromotion: (() -> Unit)? = null
        var reads = 0
        private fun fault(at: String) {
            if (fail == at) {
                fail = null
                throw IOException(at)
            }
        }
        override fun find(name: String): String? {
            fault("list")
            return name.takeIf(content::containsKey)
        }
        override fun read(id: String): ByteArray {
            reads++
            fault("read$reads")
            return content.getValue(id)
        }
        override fun create(name: String): String {
            creations++
            fault("create")
            check(content.put(name, byteArrayOf()) == null)
            return name
        }
        override fun write(id: String, data: ByteArray) {
            fault("write")
            content[id] = if (truncated) data.copyOf(data.size / 2) else data
            beforePromotion?.invoke()
        }
        override fun rename(id: String, name: String): String {
            fault(if (id.startsWith("digues-")) "promote" else "backup")
            check(name !in content)
            content[name] = content.getValue(id)
            content.remove(id)
            return name
        }
        override fun delete(id: String) { content.remove(id) }
    }

    private fun directory() = Directory().also { it.content[name] = first }
    private fun FolderDirectory.sync(profile: ProfileOptions, current: () -> Boolean = { true }) = runBlocking {
        reconcile(profile, emptyList(), 0) { current() }
    }

    @Test fun createPullKeepPushAndDeleteLastFolder() {
        val docs = Directory()
        val made = requireNotNull(docs.sync(before))
        assertEquals(1.0, made.folderSync?.lastRevision)
        assertArrayEquals(first, docs.content[name])
        val copy = requireNotNull(docs.sync(ProfileOptions(folderSync = link, lastBackup = 17)))
        assertEquals(17L, copy.lastBackup)
        assertEquals(before.folders, copy.folders)
        assertEquals(copy, docs.sync(copy))
        assertEquals(1, docs.creations)
        val changed = requireNotNull(docs.sync(edited))
        assertEquals(2.0, changed.folderSync?.lastRevision)
        assertArrayEquals(latest, docs.content[name])
        val removed = changed.recordFolderEdit(changed.copy(folders = emptyList()), 978307203000)
        assertTrue(requireNotNull(docs.sync(removed)).folders.isEmpty())
        assertTrue(requireNotNull(docs.sync(edited)).folders.isEmpty())
        assertEquals(setOf(name), docs.content.keys)
    }

    @Test fun incompleteDirectoryListingMalformedFileAndReadFailureDoNotStartAWritingSession() {
        for (error in listOf("list", "read1", "malformed")) {
            val docs = directory()
            if (error == "malformed") docs.content[name] = "{}".encodeToByteArray() else docs.fail = error
            val original = docs.content.getValue(name).clone()
            assertThrows(Exception::class.java) { docs.sync(edited) }
            assertArrayEquals(original, docs.content[name])
            assertEquals(0, docs.creations)
        }
    }

    @Test fun failedCopiesNeverReplaceTheKnownGoodFile() {
        for (step in listOf("create", "write", "read2", "read3", "read4", "backup", "promote", "truncated")) {
            val docs = directory()
            docs.fail = step
            docs.truncated = step == "truncated"
            assertThrows(Exception::class.java) { docs.sync(edited) }
            assertEquals(step, setOf(name), docs.content.keys)
            assertArrayEquals(step, first, docs.content[name])
        }
    }

    @Test fun rejectedRevisionAfterStagingDoesNotAffectTheFile() {
        val docs = directory()
        var count = 0
        assertNull(docs.sync(edited) { ++count == 1 })
        assertEquals(1, docs.creations)
        assertEquals(setOf(name), docs.content.keys)
        assertArrayEquals(first, docs.content[name])
    }

    @Test fun anotherDeviceMayWriteWhilePreparingTheStagedFile() {
        val docs = directory()
        val other = FolderSnapshot.from(edited.copy(folderRevision = 10.0), emptyList(), 0).bytes()
        docs.beforePromotion = { docs.content[name] = other }
        assertThrows(IllegalStateException::class.java) { docs.sync(edited) }
        assertEquals(setOf(name), docs.content.keys)
        assertArrayEquals(other, docs.content[name])
        assertEquals(10.0, docs.sync(edited)?.folderRevision)
    }

    @Test fun interruptBetweenRenamesRestoresOnlyAValidPreviousSnapshot() {
        val docs = Directory()
        docs.content[previous] = byteArrayOf(123)
        assertThrows(IllegalArgumentException::class.java) { docs.sync(before) }
        assertEquals(setOf(previous), docs.content.keys)
        docs.content[previous] = latest
        assertTrue(requireNotNull(docs.sync(before)).showTags)
        assertEquals(setOf(name), docs.content.keys)
        assertArrayEquals(latest, docs.content[name])
    }

    @Test fun lostReadAfterPromotionKeepsBothCopiesUntilVerifiedOnRetry() {
        val docs = directory()
        docs.fail = "read5"
        assertThrows(IOException::class.java) { docs.sync(edited) }
        assertArrayEquals(latest, docs.content[name])
        assertArrayEquals(first, docs.content[previous])
        assertEquals(2.0, docs.sync(edited)?.folderSync?.lastRevision)
        assertEquals(setOf(name), docs.content.keys)
        assertArrayEquals(latest, docs.content[name])
    }

    @Test fun anUnexpectedNewerSiblingIsNotDiscardedOrOverwritten() {
        val docs = directory()
        docs.content[previous] = latest
        assertThrows(IllegalStateException::class.java) { docs.sync(edited) }
        assertArrayEquals(first, docs.content[name])
        assertArrayEquals(latest, docs.content[previous])
        assertEquals(0, docs.creations)
    }
}
