package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import androidx.compose.ui.test.*
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.getOrNull
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import dev.ondori.digues.media.*

@OptIn(ExperimentalTestApi::class)
internal class CardUiTest : DualProfileFlow() {
    private val testName = "Test Peer"
    private val profileAction get() = SemanticsMatcher("offers to view a contact profile") {
        it.config.getOrNull(SemanticsActions.OnClick)?.label == value(R.string.d_profile)
    }
    private val send get() = text(R.string.d_message) and hasClickAction() and !hasSetTextAction()
    private fun fixture(): Pair<ChatKey, ChatKey> {
        dual()
        val primary = store.profiles.single { it.name == first }.id
        if (store.accountId != primary) switch(first)
        val chat = testGroup(active(first))
        check(runBlocking { store.client.getDraft(chat) } == null)
        return chat to testGroup(store.profiles.single { it.id != primary }.id)
    }

    private fun testPerson(account: Long) = runBlocking {
        val existing = store.client.loadDialogs(account).all.single { it.isEncrypted && it.name == testName }
        val contact = store.client.getContact(account, requireNotNull(existing.dmChatContact))
        check(contact.isKeyContact && !contact.isBlocked)
        contact
    }

    private fun recipient(there: ChatKey) {
        click(icon(R.string.d_back))
        assertEquals(there.accountId, switch(second))
        openGroup()
        ui.waitForIdle()
        if (ui.onAllNodes(icon(R.string.d_scroll_to_newest_message)).fetchSemanticsNodes().isNotEmpty()) {
            click(icon(R.string.d_scroll_to_newest_message))
        }
    }

    private fun finishAtHome() {
        click(icon(R.string.d_back))
        switch(first)
    }

    @Test fun shareKeyedContactImportAndOpenExactlyThatProfileAndChat() = launch("diguesCard") {
        val (here, there) = fixture()
        val person = testPerson(here.accountId)
        val before = runBlocking { history(there).map { it.id }.toSet() }
        openGroup()
        click(icon(R.string.d_attach))
        click(text(R.string.d_contact) and hasClickAction())
        click(hasText(testName) and hasClickAction() and hasAnyAncestor(isDialog()))
        val received = awaitHistory(there) { messages ->
            messages.any { it.id !in before && it.contactCard && !it.needsDownload }
        }.single { it.id !in before && it.contactCard }
        val entries = runBlocking { store.client.rpc<List<VCard>>("parse_vcard", requireNotNull(received.file)) }
        val entry = entries.single()
        assertTrue(entry.addr.equals(person.address, true))
        assertNotNull(entry.key)
        assertTrue(entry.name == testName)
        recipient(there)
        val header = hasText(testName) and profileAction
        latest(header).assertIsEnabled()
        latest(send).performClick()
        ui.waitUntilDoesNotExist(hasText("Girona en tren") and hasClickAction(), 12_000)
        visible(icon(R.string.d_attach))
        val match = runBlocking {
            val id = requireNotNull(store.client.rpc<Long?>("lookup_contact_id_by_addr", there.accountId, person.address))
            val chat = requireNotNull(store.client.rpc<Long?>("get_chat_id_by_contact_id", there.accountId, id))
            check(store.client.getFullChatById(ChatKey(there.accountId, chat)).isEncrypted)
            store.client.getContact(there.accountId, id)
        }
        assertTrue(match.address.equals(person.address, true))
        check(runBlocking { store.client.getDraft(there) } == null)
        click(icon(R.string.d_back))
        latest(header).performClick()
        visible(text(R.string.d_search_24193290) and hasClickAction())
        visible(hasText(match.address, substring = true))
        click(icon(R.string.d_back))
        latest(send)
        finishAtHome()
    }

    @Test fun multiContactImportPreservesBothRecipientsAndOpensTheChosenProfile() = launch("diguesMultiCard") {
        val (here, there) = fixture()
        val person = testPerson(here.accountId)
        val before = runBlocking { history(there).map { it.id }.toSet() }
        val origin = store.profiles.single { it.id == here.accountId }
        val sent = runBlocking {
            val encoded = store.client.rpc<String>("make_vcard", here.accountId, listOf(person.id, 1L))
            val data = app.makeCard(here.accountId, encoded)
            try {
                store.client.sendMsg(here, data)
            } finally { app.discardAttachment(here.accountId, data.file) }
        }
        check(sent > 0)
        val received = awaitHistory(there) { messages ->
            messages.any { it.id !in before && it.contactCard && !it.needsDownload }
        }.single { it.id !in before && it.contactCard }
        val entries = runBlocking { store.client.rpc<List<VCard>>("parse_vcard", requireNotNull(received.file)) }
        assertEquals(2, entries.size)
        assertTrue(entries[0].addr.equals(person.address, true))
        assertTrue(entries[1].addr.equals(origin.address, true))
        switch(second)
        openGroup()
        val show = hasText(app.getString(R.string.d_view_contacts_count, 2)) and hasClickAction()
        latest(show).performClick()
        visible(hasText(first) and hasAnyAncestor(isDialog()))
        visible(hasText(testName) and hasAnyAncestor(isDialog()))
        click(text(R.string.d_add_all))
        val messages = send and hasAnyAncestor(isDialog())
        ui.waitUntilNodeCount(messages, 2, 10_000)
        ui.onAllNodes(messages)[1].assertIsDisplayed().performClick()
        ui.waitUntilDoesNotExist(show, 12_000)
        visible(hasText(first) and hasClickAction())
        visible(icon(R.string.d_attach))
        click(icon(R.string.d_back))
        latest(show).performClick()
        click(text(R.string.d_add_all))
        ui.waitUntilNodeCount(messages, 2, 10_000)
        click(hasText(testName) and hasClickAction() and hasAnyAncestor(isDialog()))
        visible(text(R.string.d_search_24193290) and hasClickAction())
        visible(hasText(person.address, substring = true))
        click(icon(R.string.d_back))
        finishAtHome()
    }

    @Test fun ownAndBlockedCardsStayInertAndSettingsCanRestoreTheContact() = launch("diguesCardBlock") {
        val (here, there) = fixture()
        val person = testPerson(here.accountId)
        val before = runBlocking { history(there).map { it.id }.toSet() }
        val origin = store.profiles.single { it.id == here.accountId }
        val id = runBlocking {
            requireNotNull(store.client.rpc<Long?>("lookup_contact_id_by_addr", there.accountId, person.address))
        }
        check(id > 9 && !runBlocking { store.client.getContact(there.accountId, id) }.isBlocked)
        openGroup()
        click(icon(R.string.d_attach))
        click(text(R.string.d_contact) and hasClickAction())
        click(text(R.string.d_share_my_contact) and hasClickAction())
        val received = awaitHistory(there) { messages ->
            messages.any { it.id !in before && it.contactCard && !it.needsDownload }
        }.single { it.id !in before && it.contactCard }
        val entry = runBlocking { store.client.rpc<List<VCard>>("parse_vcard", requireNotNull(received.file)) }.single()
        assertTrue(entry.addr.equals(origin.address, true))
        val action = hasText(origin.address) and profileAction
        latest(hasText(origin.address)).assertIsDisplayed()
        ui.onAllNodes(action).assertCountEquals(0)
        recipient(there)
        latest(action).assertIsEnabled()
        val header = hasText(person.address) and profileAction
        latest(header).performClick()
        visible(hasText(person.address, substring = true))
        click(text(R.string.d_more_187897ce) and hasClickAction())
        click(text(R.string.d_block_user) and hasClickAction())
        click(text(R.string.d_block_user) and hasClickAction())
        fun blocked() = runBlocking { store.client.getContact(there.accountId, id).isBlocked }
        try {
            runBlocking { withTimeout(10_000) {
                store.events.filter { it.contextId == there.accountId }.map { Unit }.onStart { emit(Unit) }
                    .first { store.client.getContact(there.accountId, id).isBlocked }
            } }
            click(icon(R.string.d_back))
            latest(text(R.string.d_blocked_contact))
            ui.onAllNodes(header).assertCountEquals(0)
            click(icon(R.string.d_back))
            fun tab(label: Int) = text(label) and SemanticsMatcher.expectValue(
                androidx.compose.ui.semantics.SemanticsProperties.Role, androidx.compose.ui.semantics.Role.Tab)
            click(tab(R.string.d_settings))
            ui.onNode(text(R.string.d_privacy_and_security)).performScrollTo().performClick()
            ui.onNode(text(R.string.d_blocked_contacts)).performScrollTo().performClick()
            click(hasText(testName) and hasClickAction())
            click(text(R.string.d_unblock) and hasClickAction())
            visible(text(R.string.d_no_blocked_contacts))
            assertFalse(blocked())
            click(icon(R.string.d_back))
            click(icon(R.string.d_back))
            click(tab(R.string.d_chats))
            openGroup()
            latest(header).assertIsEnabled()
            finishAtHome()
        } finally {
            if (blocked()) runBlocking { store.client.command("unblock_contact", there.accountId, id) }
        }
    }
}
