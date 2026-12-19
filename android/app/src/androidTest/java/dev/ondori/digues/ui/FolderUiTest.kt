package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.rpc
import dev.ondori.digues.core.command
import dev.ondori.digues.core.getFullChatById
import dev.ondori.digues.core.ChatKey
import dev.ondori.digues.core.ChatListItem
import dev.ondori.digues.core.getBasicChatInfo
import dev.ondori.digues.domain.*
import kotlinx.coroutines.flow.first

internal class FolderUiTest : DeviceFlow() {
    private val group = "Girona en tren"
    private val folder = "Girona"
    private val person = "Núria Digues"
    private fun tab(id: Int) = text(id) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)
    private fun navAll() = tab(R.string.d_all_chats) or tab(R.string.d_all)
    private fun row(name: String) = hasText(name) and hasClickAction()
    private fun home(): Long {
        check(store.profile?.name == "Ada Digues")
        check(store.profiles.all { it.address.endsWith("@nine.testrun.org") })
        visible(icon(R.string.d_new_message))
        return requireNotNull(store.accountId)
    }

    private fun options() = store.options.profile(checkNotNull(store.accountId))
    private fun chooseGroup() {
        ui.onNode(text(R.string.d_add_chats)).performScrollTo().performClick()
        visible(text(R.string.d_chat_types))
        visible(hasSetTextAction()).performTextReplacement(group)
        click(row(group))
        click(text(R.string.d_done))
        visible(hasText(group))
    }
    private fun folderList() = options().folders
    private fun page(id: String) = store.dialogs?.folderPages(options().folderOrder)?.single { it.id == id }

    private fun waitChat(id: Long, predicate: (ChatListItem) -> Boolean) = runBlocking {
        withTimeout(12_000) {
            snapshotFlow { store.dialogs?.byId?.get(id) }.first { it != null && predicate(it) }
        }
        ui.waitForIdle()
    }

    @Test fun createReorderAndSwipeBetweenRealFolders() = launch("diguesFolders") {
        val account = home()
        val chats = requireNotNull(store.dialogs).all
        val live = chats.single { it.isEncrypted && it.name == group }
        val peer = chats.single { it.isEncrypted && it.name == person }
        click(tab(R.string.d_settings))
        ui.onNode(text(R.string.d_chat_folders)).performScrollTo().performClick()
        visible(text(R.string.d_create_a_folder))
        if (folderList().none { it.preset == "personal" }) click(text(R.string.d_personal))
        if (folderList().none { it.preset == "unread" }) click(text(R.string.d_unread))
        if (folderList().none { it.title == folder }) {
            click(text(R.string.d_create_a_folder))
            visible(hasSetTextAction()).performTextReplacement(folder)
            visible(text(R.string.d_add_chats_to_exclude))
            chooseGroup()
            ui.onNode(icon(R.string.d_purple)).performScrollTo().performClick()
            click(icon(R.string.d_save))
        }
        if (!options().showTags) click(text(R.string.d_show_folder_tags))
        check(options().showTags)
        val trip = folderList().single { it.title == folder }
        if (trip.included.isEmpty() && live.id in trip.excluded) {
            click(row(folder))
            chooseGroup()
            click(icon(R.string.d_save))
        }
        assertEquals(setOf(live.id), folderList().single { it.id == trip.id }.included)
        assertNotNull(trip.color)
        assertTrue(page(trip.id)?.rows?.map { it.id } == listOf(live.id))
        val before = options().folderOrder
        ui.onAllNodes(icon(R.string.d_more))[0].performClick()
        click(text(R.string.d_move_down))
        assertEquals(before[1], options().folderOrder[0])
        ui.onAllNodes(icon(R.string.d_more))[1].performClick()
        click(text(R.string.d_move_up))
        assertEquals(before, options().folderOrder)
        val grips = ui.onAllNodes(icon(R.string.d_reorder))
        val delta = grips[1].fetchSemanticsNode().boundsInRoot.top - grips[0].fetchSemanticsNode().boundsInRoot.top
        grips[0].performTouchInput { swipe(center, center + Offset(0f, delta * 1.15f), 400) }
        ui.waitForIdle()
        assertEquals(before[1], options().folderOrder[0])
        grips[1].performTouchInput { swipe(center, center - Offset(0f, delta * 1.15f), 400) }
        ui.waitForIdle()
        assertEquals(before, options().folderOrder)
        click(icon(R.string.d_back))
        click(tab(R.string.d_chats))
        click(navAll())
        visible(navAll()).assertIsSelected()
        visible(row(group)).performTouchInput {
            swipe(Offset(width * .78f, height * .48f), Offset(width * .10f, height * .48f), 400)
        }
        ui.waitForIdle()
        visible(tab(R.string.d_personal)).assertIsSelected()
        visible(row(peer.name))
        ui.onAllNodes(row(group)).assertCountEquals(0)
        visible(row(peer.name)).performTouchInput {
            swipe(Offset(width * .2f, height * .48f), Offset(width * .82f, height * .48f), 400)
        }
        ui.waitForIdle()
        visible(navAll()).assertIsSelected()
        assertEquals(account, store.accountId)
        assertFalse(requireNotNull(store.dialogs).byId.getValue(live.id).isArchived)
        val tripTab = hasText(folder) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)
        visible(tripTab).performTouchInput { longClick() }
        click(text(R.string.d_edit_folder))
        visible(hasSetTextAction()).assertTextContains(folder)
        click(icon(R.string.d_back))
        visible(text(R.string.d_create_a_folder))
        click(icon(R.string.d_back))
        click(tripTab)
        visible(row(group))
        ui.onAllNodes(row(person)).assertCountEquals(0)
        visible(row(group)).performTouchInput { longClick() }
        click(text(R.string.d_remove_from_folder))
        visible(text(R.string.d_no_chats_in_this_folder))
        click(navAll())
        visible(row(group)).performTouchInput { longClick() }
        click(text(R.string.d_add_to_folder))
        click(row(folder) and isOff())
        click(tripTab)
        visible(row(group))
        assertEquals(setOf(live.id), folderList().single { it.id == trip.id }.included)
        click(navAll())
    }

    @Test fun rowActionsPreservePinOnUndoAndNeverDeleteOnCancel() = launch("diguesRowSwipes") {
        val account = home()
        val chat = checkNotNull(store.dialogs).all.single { it.name == person && it.isEncrypted }
        val key = ChatKey(account, chat.id)
        check(folderList().isNotEmpty())
        fun current() = requireNotNull(store.dialogs).byId.getValue(chat.id)
        fun sweep(right: Boolean = false, full: Boolean = false) {
            visible(row(person)).performTouchInput {
                val x0 = if (right) .06f else .94f
                val x1 = if (right) .42f else if (full) .18f else .68f
                swipe(Offset(x0 * width, height / 2f), Offset(x1 * width, height / 2f), 480)
            }
            ui.waitForIdle()
        }
        fun openArchive() {
            if (options().archiveHidden) {
                val first = requireNotNull(store.dialogs).main.first().name
                visible(row(first)).performTouchInput { swipe(center, center + Offset(0f, height * 3f), 640) }
                ui.waitForIdle()
            }
            click(text(R.string.d_archived_chats) and hasClickAction())
            visible(row(person))
        }
        if (current().isArchived) {
            openArchive()
            sweep(full = true)
            waitChat(chat.id) { !it.isArchived }
            click(icon(R.string.d_back))
        }
        if (current().freshMessageCounter > 0) {
            sweep(right = true)
            waitChat(chat.id) { it.freshMessageCounter == 0 }
        }
        sweep(right = true)
        waitChat(chat.id) { it.freshMessageCounter > 0 }
        sweep(right = true)
        waitChat(chat.id) { it.freshMessageCounter == 0 }
        if (!current().isMuted) {
            sweep()
            click(icon(R.string.d_mute))
            waitChat(chat.id) { it.isMuted }
        }
        sweep()
        click(icon(R.string.d_unmute))
        waitChat(chat.id) { !it.isMuted }
        sweep()
        click(icon(R.string.d_delete_chat))
        click(text(R.string.d_cancel))
        visible(row(person))
        if (!current().isPinned) {
            sweep()
            click(icon(R.string.d_pin))
            waitChat(chat.id) { it.isPinned }
        }
        sweep(full = true)
        waitChat(chat.id) { it.isArchived }
        click(text(R.string.d_undo))
        waitChat(chat.id) { it.isPinned && !it.isArchived }
        assertTrue(runBlocking { store.client.getBasicChatInfo(key) }.pinned)
        sweep()
        click(icon(R.string.d_unpin))
        waitChat(chat.id) { !it.isPinned }
        sweep(full = true)
        waitChat(chat.id) { it.isArchived }
        if (!options().archiveHidden) {
            visible(text(R.string.d_archived_chats)).performTouchInput { longClick() }
            click(text(R.string.d_hide_from_chat_list))
        }
        assertTrue(options().archiveHidden)
        openArchive()
        sweep(full = true)
        waitChat(chat.id) { !it.isArchived }
        click(icon(R.string.d_back))
        visible(row(person))
        val restored = runBlocking { store.client.getBasicChatInfo(key) }
        assertFalse(restored.archived || restored.pinned || restored.isMuted)
    }

    @Test fun previewLeavesEveryActionAboveNavigationAndPreservesUnread() = launch("diguesPreviewRows") { activity ->
        home()
        val before = checkNotNull(store.dialogs).main.single { it.name == "Test Peer" && it.isEncrypted }
        val original = app.resources.configuration.fontScale
        try {
            for (scale in listOf(1f, 1.3f)) {
                setFontScale(activity, scale)
                visible(row(before.name)).performTouchInput { longClick() }
                val panel = hasAnyAncestor(isDialog())
                val first = visible(panel and text(R.string.d_select)).fetchSemanticsNode()
                val last = visible(panel and text(R.string.d_delete_chat)).fetchSemanticsNode()
                val card = visible(panel and hasContentDescription(before.name)).fetchSemanticsNode()
                assertTrue(card.size.height > 0)
                assertTrue(card.boundsInRoot.bottom < first.boundsInRoot.top)
                assertEquals(first.size.height.toFloat(), first.boundsInRoot.height, 1f)
                assertEquals(last.size.height.toFloat(), last.boundsInRoot.height, 1f)
                val screen = ui.onNode(isDialog()).fetchSemanticsNode()
                val margin = with(ui.density) { 29f * density }
                assertTrue("bottom ${last.boundsInRoot} root ${screen.boundsInRoot}",
                    last.boundsInRoot.bottom <= screen.boundsInRoot.bottom - margin)
                androidx.test.espresso.Espresso.pressBack()
                ui.waitForIdle()
                ui.onNode(isDialog()).assertDoesNotExist()
                waitChat(before.id) { it.freshMessageCounter == before.freshMessageCounter }
                assertEquals(before.isPinned, store.dialogs?.byId?.get(before.id)?.isPinned)
            }
        } finally {
            setFontScale(activity, original)
        }
    }

    @Test fun pullingAndSwipingPinsAndHidesTheArchiveOnlyHere() = launch("diguesArchivePull") { activity ->
        val account = home()
        val before = options().archiveHidden
        val other = store.profiles.single { it.id != account }.id
        val secondary = store.options.profile(other).archiveHidden
        val name = "Arxiu " + System.nanoTime().toString().takeLast(6)
        val target = ChatKey(account, runBlocking { store.client.rpc<Long>("create_group_chat", account, name, true) })
        val archive = text(R.string.d_archived_chats) and hasClickAction()
        fun reveal() {
            val first = requireNotNull(store.dialogs).main.first().name
            visible(row(first)).performTouchInput { swipe(center, center + Offset(0f, height * 3f), 640) }
            visible(archive)
        }
        fun slide(end: Float) {
            visible(archive).performTouchInput {
                swipe(Offset(.94f * width, height / 2f), Offset(end * width, height / 2f), 470)
            }
            ui.waitForIdle()
        }
        try {
            ui.runOnIdle { store.updateProfile(account) { it.copy(archiveHidden = true) } }
            runBlocking {
                store.client.command("set_chat_visibility", account, target.chatId, "Archived")
                store.refresh()
            }
            waitChat(target.chatId) { it.isArchived }
            ui.onNode(archive).assertDoesNotExist()
            reveal()
            slide(.16f)
            visible(text(R.string.d_archive_pinned))
            visible(text(R.string.d_swipe_left_on_the_archive_to_hide_it))
            assertFalse(options().archiveHidden)
            activity.recreate()
            visible(archive)
            slide(.69f)
            click(icon(R.string.d_hide_from_chat_list))
            visible(text(R.string.d_archive_hidden))
            visible(text(R.string.d_pull_down_to_see_the_archive))
            assertTrue(options().archiveHidden)
            ui.onNode(archive).assertDoesNotExist()
            activity.recreate()
            reveal()
            click(archive)
            visible(row(name))
            click(icon(R.string.d_back))
            assertEquals(secondary, store.options.profile(other).archiveHidden)
            assertTrue(runBlocking { store.client.getBasicChatInfo(target) }.archived)
        } finally {
            ui.runOnIdle { store.updateProfile(account) { it.copy(archiveHidden = before) } }
            runBlocking {
                val chat = store.client.getFullChatById(target)
                check(chat.name == name && chat.contactIds.orEmpty().none { it > 9 })
                store.client.command("delete_chat", account, target.chatId)
                store.refresh()
            }
        }
    }

    @Test fun firstPullReturnsTheArchiveAfterPagingInALongList() = launch("diguesLongArchive") { activity ->
        home()
        val data = checkNotNull(store.dialogs)
        check(data.archive.isNotEmpty() && data.main.size >= 16)
        val before = options().archiveHidden
        val personal = options().folders.first { it.title == "Personal" }
        val archive = text(R.string.d_archived_chats) and hasClickAction()
        val first = data.main.first().name
        try {
            ui.runOnIdle { store.updateProfile(data.accountId) { it.copy(archiveHidden = true) } }
            for (scale in listOf(1f, 1.3f)) {
                if (scale != 1f) setFontScale(activity, scale)
                click(hasText(personal.title) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))
                click(navAll())
                ui.onNode(archive).assertDoesNotExist()
                val original = visible(row(first)).fetchSemanticsNode().boundsInRoot.top
                visible(row(first)).performTouchInput { swipe(center, center + Offset(0f, height * 3f), 610) }
                val panel = visible(archive).fetchSemanticsNode().boundsInRoot
                val next = visible(row(first)).fetchSemanticsNode().boundsInRoot
                assertEquals(original, panel.top, 2f)
                assertEquals(panel.bottom, next.top, 1f)
                visible(archive).performTouchInput {
                    swipe(Offset(.865f * width, height / 2f), Offset(.64f * width, height / 2f), 450)
                }
                visible(icon(R.string.d_pin_in_chat_list))
                visible(navAll()).assertIsSelected()
                click(archive)
            }
        } finally {
            ui.runOnIdle { store.updateProfile(data.accountId) { it.copy(archiveHidden = before) } }
            setFontScale(activity, 1f)
        }
    }

    @Test fun stageChatTypesAndExceptionsAndRemoveOnlyTheNewFolder() = launch("diguesFolderEditor") {
        val account = home()
        val previous = options()
        val other = store.profiles.single { it.id != account }.id
        val outside = store.options.profile(other)
        val chat = checkNotNull(store.dialogs).all.single { it.name == person }
        val trip = checkNotNull(store.dialogs).all.single { it.name == group }
        val label = "Comarques " + System.nanoTime().toString().takeLast(5)
        val toggle = SemanticsMatcher.keyIsDefined(SemanticsProperties.ToggleableState)
        val list = hasScrollToIndexAction() and SemanticsMatcher.keyIsDefined(SemanticsProperties.VerticalScrollAxisRange)
        fun openPicker(include: Boolean) {
            ui.onNode(text(if (include) R.string.d_add_chats else R.string.d_add_chats_to_exclude)).performScrollTo().performClick()
            visible(text(R.string.d_chat_types))
        }
        fun choose(query: String, name: String) {
            val field = visible(hasSetTextAction())
            field.performTextReplacement(query)
            val chosen = hasText(name) and toggle
            visible(chosen).assertIsOff()
            click(chosen)
            visible(chosen).assertIsOn()
            field.performTextClearance()
        }
        fun saved() = folderList().single { it.title == label }
        try {
            click(tab(R.string.d_settings))
            ui.onNode(text(R.string.d_chat_folders)).performScrollTo().performClick()
            click(text(R.string.d_create_a_folder))
            visible(hasSetTextAction()).performTextReplacement(label)
            visible(icon(R.string.d_save)).assertIsNotEnabled()
            openPicker(true)
            click(text(R.string.d_groups) and toggle)
            click(icon(R.string.d_back))
            visible(icon(R.string.d_save)).assertIsNotEnabled()
            openPicker(true)
            for (type in FolderCategory.included) {
                val entry = text(type.label) and toggle
                visible(list).performScrollToNode(entry)
                click(entry)
                visible(entry).assertIsOn()
            }
            choose("  nUriA  ", person)
            choose("girona en", group)
            click(text(R.string.d_done))
            val more = hasText(app.getString(R.string.d_show_count_more_chats, 3))
            ui.onNode(more).performScrollTo().performClick()
            ui.onNode(hasText(person)).performScrollTo().assertIsDisplayed()
            ui.onNode(hasText(group)).performScrollTo().assertIsDisplayed()
            openPicker(false)
            click(text(R.string.d_read) and toggle)
            choose("nuria", person)
            click(text(R.string.d_done))
            ui.onNode(icon(R.string.d_purple)).performScrollTo().performClick()
            visible(icon(R.string.d_purple)).assertIsSelected()
            click(icon(R.string.d_no_tag))
            visible(icon(R.string.d_no_tag)).assertIsSelected()
            click(icon(R.string.d_blue))
            assertEquals(previous, options())
            click(icon(R.string.d_save))
            visible(text(R.string.d_create_a_folder))
            val current = saved()
            assertEquals(FolderCategory.included.map { it.code }.toSet(), current.include)
            assertEquals(setOf("read"), current.exclude)
            assertEquals(setOf(trip.id), current.included)
            assertEquals(setOf(chat.id), current.excluded)
            assertFalse(current.matches(chat))
            assertTrue(current.matches(trip))
            assertEquals(FolderTint.Blue.day.toInt(), current.color)
            val pos = options().folderOrder.indexOf(current)
            ui.onAllNodes(icon(R.string.d_more))[pos].performClick()
            click(text(R.string.d_delete_folder))
            click(text(R.string.d_cancel))
            assertEquals(current, saved())
            ui.onAllNodes(icon(R.string.d_more))[pos].performClick()
            click(text(R.string.d_delete_folder))
            val afterCreate = requireNotNull(options().folderRevision)
            assertTrue(afterCreate > (previous.folderRevision ?: Double.NEGATIVE_INFINITY))
            click(text(R.string.d_delete))
            val afterDelete = requireNotNull(options().folderRevision)
            assertTrue(afterDelete > afterCreate)
            if (previous.folderSync != null) runBlocking {
                withTimeout(12_000) { snapshotFlow { options().folderSync?.lastRevision }.first { it == afterDelete } }
            }
            assertEquals(previous.copy(folderRevision = afterDelete,
                folderSync = previous.folderSync?.copy(lastRevision = afterDelete)), options())
            assertEquals(outside, store.options.profile(other))
        } finally {
            val pending = folderList().singleOrNull { it.title == label }
            if (pending != null) ui.runOnIdle { store.updateProfile(account) { it.withoutFolder(pending.id) } }
        }
    }
}
