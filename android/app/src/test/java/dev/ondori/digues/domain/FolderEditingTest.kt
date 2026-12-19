package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.ChatListItem

class FolderEditingTest {
    private val chat = ChatListItem(27, "Núria", "#6600ff", "Single")
    private val muted = chat.copy(id = 28, isMuted = true, freshMessageCounter = 2)
    private val channel = chat.copy(id = 29, chatType = "InBroadcast", freshMessageCounter = 1)

    @Test fun anExplicitChatSwitchesSidesAndUncheckingRestoresTheTypeRules() {
        val excluded = Folder("Canals", include = setOf("channels"), excluded = setOf(channel.id))
        assertFalse(excluded.matches(channel))
        val included = excluded.toggleEntry(channel.id, true)
        assertTrue(included.matches(channel))
        assertTrue(included.excluded.isEmpty())
        val removed = included.toggleEntry(channel.id, true)
        assertTrue(removed.included.isEmpty())
        assertTrue(removed.matches(channel))
        assertEquals(excluded, removed.toggleEntry(channel.id, false))
    }

    @Test fun removingTheFinalInclusionDisablesSavingButKeepsTheExceptions() {
        val empty = Folder("Vies").toggleType("read", false)
        val active = empty.toggleType("groups", true)
        assertTrue(active.valid)
        assertEquals(empty, active.toggleType("groups", true))
        assertFalse(empty.valid)
        assertTrue(empty.toggleEntry(chat.id, true).valid)
        assertFalse(empty.toggleEntry(chat.id, true).toggleEntry(chat.id, false).valid)
    }

    @Test fun pickerSearchIgnoresCaseDiacriticsAndOuterWhitespace() {
        val chats = listOf(chat, channel.copy(name = "De cap de setmana"))
        assertEquals(listOf(chat), chats.forFolderPicker("   NURi "))
        assertSame(chats, chats.forFolderPicker(" "))
        assertEquals(emptyList<ChatListItem>(), chats.forFolderPicker("Pineta"))
    }

    @Test fun recommendationsCannotRepeatAndKeepInboxRules() {
        val all = FolderPreset.entries.fold(ProfileOptions()) { value, item -> item.addTo(value, item.name) }
        assertEquals(4, all.folders.size)
        assertSame(all, FolderPreset.Unread.addTo(all, "Unreads"))
        fun membership(option: FolderPreset) =
            listOf(chat, muted, channel, channel.copy(id = 30, isArchived = true)).filter(
                all.folders.single { it.preset == option.key }::matches
            ).map { it.id }
        assertEquals(listOf(28L, 29L), membership(FolderPreset.Unread))
        assertEquals(listOf(27L, 28L), membership(FolderPreset.Personal))
        assertEquals(listOf(27L, 29L), membership(FolderPreset.Active))
        assertEquals(listOf(28L), membership(FolderPreset.Muted))
    }

    @Test fun staleOrIncompleteDropCannotDeleteTabsOrUndoAnUnrelatedRename() {
        val one = Folder("Olot")
        val two = Folder("Vic")
        val profile = ProfileOptions(folders = listOf(one, two))
        val before = listOf("main", one.id, two.id)
        val after = listOf(two.id, "main", one.id)
        val fresh = profile.copy(folders = listOf(one.copy(title = "Trens"), two))
        val moved = fresh.reorderFolders(before, after)
        assertEquals(listOf("Vic", null, "Trens"), moved.folderOrder.map { it?.title })
        assertSame(moved, moved.reorderFolders(before, after))
        assertSame(profile, profile.reorderFolders(before, listOf("main", two.id, two.id)))
        assertSame(profile, profile.reorderFolders(before, listOf(two.id, "main")))
    }
}
