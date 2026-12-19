package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.ChatListItem

class FolderStripTest {
    private val dms = Folder("Personals", include = setOf("contacts"))
    private val groups = Folder("Grups", include = setOf("groups"))

    @Test fun orderKeepsTheDefaultPageBetweenFoldersWhenEitherIsRemoved() {
        val reordered = ProfileOptions().orderFolders(listOf(dms, null, groups))
        assertEquals(listOf(dms, null, groups), reordered.folderOrder)
        assertEquals(listOf(null, groups), reordered.withoutFolder(dms.id).folderOrder)
        assertEquals(listOf(dms, null), reordered.withoutFolder(groups.id).folderOrder)
        assertEquals(listOf(dms, null), reordered.copy(folders = listOf(dms, dms), allChatsPosition = 12).folderOrder)
        assertThrows(IllegalArgumentException::class.java) { reordered.orderFolders(listOf(null, dms, dms)) }
        assertThrows(IllegalArgumentException::class.java) { reordered.orderFolders(listOf(null, null)) }
    }

    @Test fun unreadCountsDistinctChatsWithMutedColorOnlyWhenAllAreMuted() {
        val muted = ChatListItem(12, "Joan", "", "Single", freshMessageCounter = 16, isMuted = true, lastUpdated = 40)
        val pinned = muted.copy(id = 13, freshMessageCounter = 0, isPinned = true, lastUpdated = 8)
        val newest = muted.copy(id = 14, freshMessageCounter = 1, isMuted = false, isArchived = true, lastUpdated = 92)
        val room = muted.copy(id = 15, chatType = "Group")
        val data = Dialogs(32, listOf(pinned, muted, room), listOf(newest, muted), 1)
        val (all, dm, group) = data.folderPages(listOf(null, dms, groups))
        assertEquals(data.main, all.rows)
        assertEquals(FolderBadge(0, false), all.badge)
        assertEquals(listOf(pinned, newest, muted), dm.rows)
        assertEquals(FolderBadge(2, true), dm.badge)
        assertEquals(FolderBadge(1, false), group.badge)
    }

    @Test fun addingBackAnExcludedChatClearsTheExceptionInOnlyItsOwnFolder() {
        val chat = ChatListItem(11, "Ada", "", "Single")
        val options = ProfileOptions(folders = listOf(dms, groups))
        val hidden = options.toggleChatInFolder(chat, dms.id, remove = true)
        assertFalse(hidden.folders.first().matches(chat))
        assertEquals(hidden, hidden.toggleChatInFolder(chat, dms.id, remove = true))
        val restored = hidden.toggleChatInFolder(chat, dms.id)
        assertTrue(restored.folders.first().matches(chat))
        assertEquals(emptySet<Long>(), restored.folders.first().excluded)
        assertSame(groups, restored.folders.last())
    }

    @Test fun shortLabelAlwaysBelongsToAllEvenAfterReorderingOrAtLargeScales() {
        val long = FolderStrip.measure(300, 1f, listOf(70, 87, 67), 16, listOf(13, 0, 0), 1)
        assertTrue(long.compact)
        assertEquals(listOf(70, 16, 67), long.slots.map { it.title })
        assertEquals(23, long.slots.first().counter)
        assertEquals(long.edge, long.slots.first().left)
        long.slots.zipWithNext().forEach { (a, b) -> assertEquals(a.right, b.left) }
        val wide = FolderStrip.measure(480, 1f, listOf(50, 50), 15, listOf(0, 0))
        assertFalse(wide.compact)
        assertEquals(228, wide.slots.first().width)
        assertEquals(480 - wide.edge, wide.slots.last().right)
        val narrow = FolderStrip.measure(120, 4f, listOf(171, 183), 56, listOf(0, 31))
        assertTrue(narrow.slots.last().right > 120)
        assertTrue(narrow.slots.all { it.labelStart >= it.left })
    }

    @Test fun pagingUsesThePageWhereTheTouchStartedAndStopsAtBoundaries() {
        fun target(from: Int, progress: Float, speed: Float = 0f) = FolderMotion.target(from, progress, speed, 4)
        assertEquals(1, target(0, .61f))
        assertEquals(0, target(1, .37f))
        assertEquals(1, target(1, 1.32f, 3499f))
        assertEquals(2, target(1, 1.05f, 3500f))
        assertEquals(0, target(1, .9f, -4001f))
        assertEquals(0, target(0, 0f, -5000f))
        assertEquals(3, target(3, 3f, 5000f))
        assertEquals(0, FolderMotion.snapDuration(0, 0f, 0f))
        assertEquals(150, FolderMotion.snapDuration(1080, 5f, 0f))
        assertEquals(600, FolderMotion.snapDuration(1080, 1050f, -200f))
        assertEquals(0f, FolderMotion.ease(0f), 0f)
        assertEquals(1f, FolderMotion.ease(1f), 0f)
    }

    @Test fun rowEdgesRemainInteractiveWithoutStealingPageGestures() {
        assertTrue(FolderMotion.rowGesture(70f, 1080f, 2.625f, true, false))
        assertTrue(FolderMotion.rowGesture(1011f, 1080f, 2.625f, true, false))
        assertFalse(FolderMotion.rowGesture(815f, 1080f, 2.625f, true, false))
        assertTrue(FolderMotion.rowGesture(540f, 1080f, 2.625f, false, false))
        assertTrue(FolderMotion.rowGesture(540f, 1080f, 2.625f, true, true))
        assertFalse(FolderMotion.canReveal(100f, 100f, 199))
        assertFalse(FolderMotion.canReveal(84f, 100f, 200))
        assertTrue(FolderMotion.canReveal(85f, 100f, 200))
    }

    @Test fun systemBackInsetsDoNotOverlapTheOnlyUsablePartOfTheGrabArea() {
        fun accepts(x: Float, left: Int, right: Int) =
            FolderMotion.rowGesture(x, 1080f, 2.625f, true, false, left, right)
        assertFalse(accepts(143f, 0, 0))
        assertTrue(accepts(143f, 78, 0))
        assertTrue(accepts(935f, 78, 78))
        assertFalse(accepts(935f, 78, 0))
        assertFalse(accepts(855f, 78, 78))
        assertFalse(accepts(540f, 720, 720))
    }
}
