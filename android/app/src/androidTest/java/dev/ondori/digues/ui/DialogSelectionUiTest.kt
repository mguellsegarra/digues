package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.flow.first

internal class DialogSelectionUiTest : DualProfileFlow() {
    private fun row(name: String) = hasText(name) and hasClickAction()
    private fun folder(name: String) = hasText(name) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)
    private fun waitRows(predicate: (Dialogs) -> Boolean) = runBlocking {
        withTimeout(20_000) { snapshotFlow { store.dialogs }.first { it != null && predicate(it) } }
        ui.waitForIdle()
    }
    private fun select(vararg names: String) {
        click(icon(R.string.d_select_chats))
        for (name in names) {
            click(row(name))
            visible(row(name)).assertIsSelected()
        }
    }

    @Test fun handlesNewMailAndLimitsReadAllToTheOpenFolderOrProfile() = launch("diguesReadBatch") {
        dual()
        val account = active(first)
        val other = store.profiles.single { it.id != account }.id
        val group = testGroup(account)
        val sender = testGroup(other)
        val peer = requireNotNull(store.dialogs).main.single { it.isEncrypted && it.name == "Test Peer" }
        val trip = "Girona en tren"
        val folder = folder("Girona")
        val main = folder(value(R.string.d_all_chats)) or folder(value(R.string.d_all))
        check(store.options.profile(account).folders.single { it.title == "Girona" }.included == setOf(group.chatId))
        val before = runBlocking {
            store.client.command("markfresh_chat", account, peer.id)
            store.client.command("markfresh_chat", other, sender.chatId)
            store.client.loadDialogs(other).byId.getValue(sender.chatId).freshMessageCounter
        }
        check(before > 0)
        waitRows { it.byId.getValue(peer.id).freshMessageCounter > 0 }
        visible(row(peer.name)).performTouchInput { longClick() }
        click(text(R.string.d_select))
        visible(row(peer.name)).assertIsSelected()
        val stamp = "El regional arriba a les " + java.time.LocalTime.now().withNano(0)
        runBlocking { store.client.sendMsg(sender, MessageData(text = stamp)) }
        awaitHistory(group) { rows -> rows.any { it.text == stamp } }
        waitRows { it.byId.getValue(group.chatId).freshMessageCounter > 0 }
        visible(row(peer.name)).assertIsSelected()
        visible(row(trip)).assertIsNotSelected()
        click(row(trip))
        visible(row(trip)).assertIsSelected()
        click(folder)
        visible(icon(R.string.d_select_chats))
        select()
        click(icon(R.string.d_read_all))
        waitRows { it.byId.getValue(group.chatId).freshMessageCounter == 0 }
        check(requireNotNull(store.dialogs).byId.getValue(peer.id).freshMessageCounter > 0)
        click(main)
        select(peer.name)
        click(icon(R.string.d_more))
        click(text(R.string.d_mark_as_read))
        waitRows { it.byId.getValue(peer.id).freshMessageCounter == 0 }
        runBlocking { store.client.command("markfresh_chat", account, group.chatId) }
        waitRows { it.byId.getValue(group.chatId).freshMessageCounter > 0 }
        select()
        click(icon(R.string.d_read_all))
        waitRows { it.all.none { row -> row.freshMessageCounter > 0 } }
        assertEquals(before, runBlocking { store.client.loadDialogs(other).byId.getValue(sender.chatId).freshMessageCounter })
        assertEquals(account, active(first))
    }

    @Test fun pinMuteArchiveAndDeleteOnlyNewlyCreatedEmptyGroups() = launch("diguesActionBatch") {
        dual()
        val account = active(first)
        val names = arrayOf("Caminada " + System.nanoTime(), "Sopar " + System.nanoTime())
        val created = mutableMapOf<Long, String>()
        fun current() = requireNotNull(store.dialogs).byId
        fun verifyNewGroups() = runBlocking {
            for ((id, name) in created) {
                val chat = store.client.getFullChatById(ChatKey(account, id))
                check(chat.name == name && chat.contactIds.orEmpty().none { it > 9 })
            }
        }
        try {
            runBlocking {
                for (name in names) created[store.client.rpc<Long>("create_group_chat", account, name, true)] = name
            }
            check(created.size == 2)
            waitRows { it.main.map(ChatListItem::id).containsAll(created.keys) }
            verifyNewGroups()
            fun expect(predicate: (ChatListItem) -> Boolean) =
                waitRows { data -> created.keys.all { data.byId[it]?.let(predicate) == true } }
            select(*names)
            click(icon(R.string.d_pin))
            expect { it.isPinned }
            select(*names)
            click(icon(R.string.d_unpin))
            expect { !it.isPinned }
            select(*names)
            click(icon(R.string.d_mute))
            expect { it.isMuted }
            select(*names)
            click(icon(R.string.d_unmute))
            expect { !it.isMuted }
            select(*names)
            click(icon(R.string.d_archive))
            expect { it.isArchived }
            if (store.options.profile(account).archiveHidden) {
                val top = requireNotNull(store.dialogs).main.first().name
                visible(row(top)).performTouchInput { swipe(center, center + androidx.compose.ui.geometry.Offset(0f, height * 3f), 640) }
                ui.waitForIdle()
            }
            click(text(R.string.d_archived_chats) and hasClickAction())
            select(*names)
            click(icon(R.string.d_unarchive))
            expect { !it.isArchived }
            click(icon(R.string.d_back))
            select(*names)
            click(icon(R.string.d_delete))
            click(text(R.string.d_cancel))
            for (name in names) visible(row(name)).assertIsSelected()
            check(created.keys.all { current().containsKey(it) })
            verifyNewGroups()
            click(icon(R.string.d_delete))
            visible(text(R.string.d_these_chats_and_their_messages_will_be_deleted_from_this_device_your_o_cba9724f))
            click(text(R.string.d_delete))
            waitRows { data -> created.keys.none { it in data.byId } }
            val after = runBlocking { store.client.loadDialogs(account) }
            assertTrue(created.keys.none { it in after.byId })
        } finally {
            runBlocking {
                val remaining = store.client.loadDialogs(account)
                for ((id, name) in created) {
                    if (remaining.byId[id]?.name == name) {
                        val members = store.client.getFullChatById(ChatKey(account, id)).contactIds
                        check(members.orEmpty().none { it > 9 })
                        store.client.command("delete_chat", account, id)
                    }
                }
            }
        }
    }

    private fun withPinnedGroups(names: List<String>, test: (Long, Map<Long, String>, List<Long>) -> Unit) {
        dual()
        val account = active(first)
        val before = store.options.profile(account).pinnedOrder
        val created = linkedMapOf<Long, String>()
        try {
            runBlocking {
                for (prefix in names) {
                    val name = prefix + " " + System.nanoTime().toString().takeLast(6)
                    val id = store.client.rpc<Long>("create_group_chat", account, name, true)
                    created[id] = name
                    store.client.command("set_chat_visibility", account, id, "Pinned")
                }
                store.refresh()
            }
            waitRows { data -> created.keys.all { data.byId[it]?.isPinned == true } }
            val pins = checkNotNull(store.dialogs).main.orderedPins(before).pinIds()
            check(pins.size == created.size && pins.toSet() == created.keys)
            test(account, created, pins)
        } finally {
            ui.runOnIdle { store.updateProfile(account) { it.copy(pinnedOrder = before) } }
            runBlocking {
                for ((id, name) in created) {
                    val chat = store.client.getFullChatById(ChatKey(account, id))
                    check(chat.name == name && chat.contactIds.orEmpty().none { it > 9 })
                    store.client.command("delete_chat", account, id)
                }
                store.refresh()
            }
        }
    }

    @Test fun reorderPinsByDraggingAndAccessibilityWithoutMovingOtherDialogs() = launch("diguesReorderPins") { activity ->
        withPinnedGroups(listOf("Andana", "Estació", "Passeig")) { account, created, pins ->
            val other = store.profiles.single { it.id != account }.id
            val secondary = store.options.profile(other).pinnedOrder
            fun order() = store.options.profile(account).pinnedOrder
            fun top(id: Long) = visible(row(created.getValue(id))).fetchSemanticsNode().boundsInRoot.top
            fun action(id: Long, label: Int) = visible(row(created.getValue(id))).fetchSemanticsNode()
                .config[SemanticsActions.CustomActions].single { it.label == value(label) }
            fun checkOrder(ids: List<Long>) {
                ui.waitForIdle()
                assertEquals(ids, order())
                val screen = ids.map(::top)
                check(screen.zipWithNext().all { (a, b) -> a < b })
            }
            val (a, b, c) = pins
            assertTrue(top(a) < top(b) && top(b) < top(c))
            select()
            val source = visible(row(created.getValue(a)) and icon(R.string.d_reorder))
            source.performTouchInput {
                val handle = Offset(width * .943f, height * .63f)
                swipe(handle, handle + Offset(0f, height * 2.08f), 530)
            }
            checkOrder(listOf(b, c, a))
            visible(row(created.getValue(a))).assertIsNotSelected()
            click(icon(R.string.d_cancel))
            activity.recreate()
            checkOrder(listOf(b, c, a))
            select()
            val up = action(a, R.string.d_move_up)
            assertTrue(ui.runOnIdle { up.action() })
            checkOrder(listOf(b, a, c))
            val down = action(b, R.string.d_move_down)
            assertTrue(ui.runOnIdle { down.action() })
            checkOrder(pins)
            val stale = action(b, R.string.d_move_down)
            visible(row(created.getValue(a))).performTouchInput {
                down(Offset(width * .942f, height * .63f))
                moveBy(Offset(0f, height * 1.21f), 160)
            }
            runBlocking {
                store.client.command("set_chat_visibility", account, c, "Normal")
                store.refresh()
            }
            waitRows { data -> data.byId[c]?.isPinned == false }
            visible(row(created.getValue(a))).performTouchInput { up() }
            assertFalse(ui.runOnIdle { stale.action() })
            checkOrder(pins)
            click(icon(R.string.d_cancel))
            assertEquals(secondary, store.options.profile(other).pinnedOrder)
            runBlocking {
                val actual = store.client.loadDialogs(account)
                assertEquals(setOf(a, b), actual.main.pinIds().toSet())
            }
        }
    }

    @Test fun holdingTheGripAtTheEdgeReachesTheLastPinAndCancellationKeepsTheOrder() =
        launch("diguesDragEdges") {
            withPinnedGroups(List(16) { "Via " + (it + 1) }) { account, created, pins ->
                select()
                val start = row(created.getValue(pins.first()))
                val end = row(created.getValue(pins.last()))
                val viewport = visible(hasScrollToIndexAction() and
                    SemanticsMatcher.keyIsDefined(SemanticsProperties.VerticalScrollAxisRange))
                val area = viewport.fetchSemanticsNode().boundsInRoot
                fun hold(row: SemanticsMatcher, y: Float) {
                    val bounds = visible(row).fetchSemanticsNode().boundsInRoot
                    val handle = Offset(bounds.left + bounds.width * .94f, bounds.top + bounds.height * .63f) - area.topLeft
                    viewport.performTouchInput {
                        down(handle)
                        moveBy(Offset(0f, (y - handle.y) / 4f), 80)
                        moveTo(Offset(handle.x, y), 220)
                    }
                    ui.waitForIdle()
                }
                hold(start, area.height * .966f)
                visible(end)
                viewport.performTouchInput { up() }
                ui.waitForIdle()
                val reordered = pins.drop(1) + pins.first()
                assertEquals(reordered, store.options.profile(account).pinnedOrder)
                hold(start, area.height * .033f)
                visible(row(created.getValue(pins[1])))
                viewport.performTouchInput { cancel() }
                ui.waitForIdle()
                assertEquals(reordered, store.options.profile(account).pinnedOrder)
                click(icon(R.string.d_cancel))
                visible(row(created.getValue(pins[1])))
            }
        }
}
