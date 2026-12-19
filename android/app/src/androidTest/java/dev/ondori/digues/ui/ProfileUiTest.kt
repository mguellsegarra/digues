package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import kotlinx.coroutines.*
import androidx.compose.runtime.snapshotFlow
import dev.ondori.digues.relayQr
import dev.ondori.digues.domain.inspectLink
import dev.ondori.digues.domain.loadDialogs
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.DeepLink
import dev.ondori.digues.domain.ChatInvitation
import java.io.File
import kotlinx.coroutines.flow.*

internal class ProfileUiTest : DualProfileFlow() {
    private fun saved(): ChatKey {
        val dialogs = requireNotNull(store.dialogs)
        val row = dialogs.all.single { it.isSelfTalk }
        click(hasText(row.name) and hasClickAction())
        visible(icon(R.string.d_attach))
        return ChatKey(dialogs.accountId, row.id)
    }

    @Test fun independentDraftsAndBadgesForIdenticalChatIds() = launch("diguesIsolation") {
        dual()
        if (store.profile?.name == first) switch(second)
        val secondary = active(second)
        val unread = store.profiles.single { it.id != secondary }.unread
        check(unread > 0)
        val badge = app.resources.getQuantityString(R.plurals.d_count_unread_in_other_profiles, unread, unread)
        visible(icon(R.string.d_switch_profile) and hasStateDescription(badge))
        visible(text(R.string.d_settings) and hasStateDescription(badge))
        val other = saved()
        val draft = "Ruta de la Núria al pont"
        val previous = runBlocking { store.client.getDraft(other) }
        check(previous == null || previous.text == draft)
        visible(hasSetTextAction()).performTextReplacement(draft)
        click(icon(R.string.d_back))
        visible(hasText(draft) and hasClickAction())
        val primary = switch(first)
        val original = saved()
        check(original.accountId == primary && other.accountId == secondary && primary != secondary)
        assertEquals(other.chatId, original.chatId)
        val old = runBlocking { store.client.getDraft(original) }?.text.orEmpty()
        check(old != draft)
        val editor = visible(hasSetTextAction())
        assertEquals(old, editor.fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsProperties.EditableText].text)
        ui.onAllNodes(hasText(draft, substring = true)).assertCountEquals(0)
        click(icon(R.string.d_back))
        assertEquals(secondary, switch(second))
        assertEquals(other, saved())
        visible(hasSetTextAction()).assertTextContains(draft)
        assertEquals(draft, runBlocking { store.client.getDraft(other) }?.text)
        click(icon(R.string.d_back))
        assertEquals(primary, switch(first))
        assertEquals(old, runBlocking { store.client.getDraft(original) }?.text.orEmpty())
    }

    @Test fun incomingLinksRespectProfileAndNeverApplyBeforeConfirmation() = launch("diguesProfileLinks") { activity ->
        dual()
        if (store.profile?.name == second) switch(first)
        val primary = active(first)
        val target = store.profiles.single { it.name == second }
        val row = requireNotNull(store.dialogs).all.single { it.isSelfTalk }
        val otherKey = ChatKey(target.id, row.id)
        val draft = runBlocking { store.client.getDraft(otherKey) }?.text
        check(draft == "Ruta de la Núria al pont")
        val chatLink = "digues://chat?accountId=${target.id}&chatId=${row.id}"
        activity.deliver(chatLink)
        visible(text(R.string.d_open_chat_in_another_profile))
        visible(hasText(app.getString(R.string.d_arg_is_in_arg, row.name, second)))
        click(text(R.string.d_cancel))
        active(first)
        activity.deliver(chatLink)
        click(text(R.string.d_switch_profile) and hasClickAction())
        assertEquals(target.id, active(second))
        visible(hasSetTextAction()).assertTextContains(draft)
        click(icon(R.string.d_back))
        val before = runBlocking { store.client.listTransports(target.id) }
        activity.deliver(relayQr("nine.testrun.org"))
        visible(text(R.string.d_add_relay) and hasClickAction())
        visible(hasText("nine.testrun.org", substring = true) and !hasClickAction())
        click(text(R.string.d_cancel))
        assertEquals(before, runBlocking { store.client.listTransports(target.id) })
        dual()
        val own = File(app.filesDir, "invite.txt").readText().trim()
        val shareable = DeepLink.shareable(own)
        activity.deliver(shareable)
        visible(text(R.string.d_turn_off_invite_link))
        click(text(R.string.d_cancel))
        active(second)
        activity.deliver(shareable)
        click(text(R.string.d_turn_off))
        runBlocking { withTimeout(20_000L) { snapshotFlow { !store.changing }.first { it } } }
        assertEquals("reviveVerifyContact", runBlocking { store.client.checkQr(target.id, own).kind })
        activity.deliver(shareable)
        visible(text(R.string.d_turn_on_invite_link))
        click(text(R.string.d_turn_on))
        runBlocking { withTimeout(20_000L) { snapshotFlow { !store.changing }.first { it } } }
        active(second)
        assertEquals(primary, switch(first))
        val label = runBlocking { store.client.inspectLink(primary, own).label }
        val beforeChatIds = runBlocking { store.client.getChatlistEntries(primary, null) }
        activity.deliver(shareable)
        visible(hasText(app.getString(R.string.d_chat_with_arg, label)))
        visible(text(R.string.d_start_chat))
        click(text(R.string.d_cancel))
        assertEquals(beforeChatIds, runBlocking { store.client.getChatlistEntries(primary, null) })
        activity.deliver("digues://chat?accountId=4294967294&chatId=${row.id}")
        visible(text(R.string.d_can_t_open_link))
        click(text(R.string.d_ok))
        active(first)
    }

    @Test fun removeOnlyTheAdditionalLocalProfile() = launch("diguesRemoveProfile") {
        dual()
        if (store.profile?.name == second) switch(first)
        val primary = active(first)
        val other = store.profiles.single { it.name == second }
        check(other.id != primary)
        val ids = runBlocking { store.client.getAllAccountIds() }
        click(icon(R.string.d_switch_profile))
        click(text(R.string.d_profiles))
        val row = visible(hasText(second) and hasClickAction() and isNotSelected()).fetchSemanticsNode().boundsInRoot
        val options = ui.onAllNodes(icon(R.string.d_more))
        options.assertCountEquals(2)
        val index = store.profiles.indexOfFirst { it.id == other.id }
        check(row.contains(options[index].fetchSemanticsNode().boundsInRoot.center))
        options[index].performClick()
        visible(text(R.string.d_remove_profile))
        ui.onAllNodes(text(R.string.d_delete_account)).assertCountEquals(0)
        click(text(R.string.d_remove_profile))
        visible(hasText(app.getString(R.string.d_delete_profile_arg, second)))
        click(text(R.string.d_cancel))
        assertEquals(ids, runBlocking { store.client.getAllAccountIds() })
        options[index].performClick()
        click(text(R.string.d_remove_profile))
        visible(hasText(app.getString(R.string.d_delete_profile_arg, second)))
        click(text(R.string.d_remove_profile))
        runBlocking {
            withTimeout(20_000L) { snapshotFlow { store.error != null || store.profiles.size == 1 && !store.changing }.first { it } }
        }
        check(store.error == null)
        assertEquals(primary, active(first))
        assertEquals(ids - other.id, runBlocking { store.client.getAllAccountIds() })
        assertEquals(primary, paired().accountId)
        ui.onAllNodes(hasText(second)).assertCountEquals(0)
    }

    @Test fun addSwitchAndReturn() = launch("diguesProfiles") {
        check(store.profiles.map { it.name }.toSet() in listOf(setOf(first), setOf(first, second)))
        if (store.profiles.size == 1) {
            paired()
            click(icon(R.string.d_switch_profile))
            click(text(R.string.d_add_profile))
            click(text(R.string.d_get_started))
            visible(hasSetTextAction()).performTextReplacement(second)
            click(text(R.string.d_continue))
            visible(hasText("nine.testrun.org"))
            click(text(R.string.d_create_profile))
        } else if (store.profile?.name == first) switch(second)
        val other = active(second)
        visible(icon(R.string.d_new_message))
        check(store.profiles.size == 2)
        assertTrue(store.dialogs?.all?.none { it.name == "Test Peer" } == true)
        val otherMessages = store.dialogs?.byId?.keys.orEmpty()
        fun fingerprint() = File(app.filesDir, "invite.txt").readText().substringAfter('#').substringBefore('&')
        val otherIdentity = fingerprint()
        val primary = switch(first)
        check(primary != other)
        check(fingerprint() != otherIdentity)
        visible(hasText("Test Peer") and hasClickAction())
        assertTrue(requireNotNull(store.dialogs).byId.keys.intersect(otherMessages).isNotEmpty())
        assertEquals(other, switch(second))
        check(fingerprint() == otherIdentity)
        ui.onAllNodes(hasText("Test Peer")).assertCountEquals(0)
        val prior = store.profiles.map { it.id }
        runBlocking {
            withContext(Dispatchers.Main) {
                val last = prior.last()
                store.moveProfile(last, 0)
                assertEquals(last, store.profiles.first().id)
                check(store.client.getAllAccountIds().filter { it in prior } == prior.reversed())
                store.moveProfile(last, 1)
                check(store.client.getAllAccountIds().filter { it in prior } == prior)
            }
        }
        active(second)
    }

    @Test fun changingProfileOrderPersistsWithoutSwitchingOrReplacingDrafts() = launch("diguesOrder") { activity ->
        dual()
        val account = active(first)
        val before = store.profiles.map { it.id }
        val invites = File(app.filesDir, "invite.txt").readBytes()
        fun drafts() = runBlocking {
            before.associateWith { id ->
                val chat = store.client.loadDialogs(id).all.single { it.isSelfTalk }
                store.client.getDraft(ChatKey(id, chat.id))?.text
            }
        }
        val original = drafts()
        fun move(index: Int, expected: List<Long>) {
            click(icon(R.string.d_switch_profile))
            click(text(R.string.d_profiles))
            val from = store.profiles[index]
            val row = visible(hasText(from.name) and hasClickAction()).fetchSemanticsNode().boundsInRoot
            val more = ui.onAllNodes(icon(R.string.d_more))[index]
            check(row.contains(more.fetchSemanticsNode().boundsInRoot.center))
            more.performClick()
            ui.onNode(text(R.string.d_delete_account)).assertDoesNotExist()
            val action = text(if (index == 0) R.string.d_move_down else R.string.d_move_up)
            visible(action)
            runBlocking {
                val changed = async(start = CoroutineStart.UNDISPATCHED) {
                    withTimeout(15_000L) {
                        store.events.first { it.kind == "AccountsChanged" && store.client.getAllAccountIds() == expected }
                    }
                }
                click(action)
                changed.await()
            }
            click(icon(R.string.d_back))
            activity.recreate()
            visible(icon(R.string.d_new_message))
            assertEquals(account, active(first))
            assertEquals(expected, store.profiles.map { it.id })
            assertEquals(expected, runBlocking { store.client.getAllAccountIds() })
            check(invites.contentEquals(File(app.filesDir, "invite.txt").readBytes()))
            assertEquals(original, drafts())
        }
        move(1, before.reversed())
        move(0, before)
    }

    @Test fun setupHidesCredentialsAndRestoresSelectionWhenACodeFails() = launch("diguesSetupLinks") { activity ->
        dual()
        val account = active(first)
        val addresses = runBlocking { store.client.listTransports(account) }
        val original = runBlocking { store.client.getAllAccountIds() }
        val hide = store.options.hideInRecents
        val invite = File(app.filesDir, "invite.txt").readBytes()
        fun verify() {
            assertEquals(account, active(first))
            assertEquals(original, runBlocking { store.client.getAllAccountIds() })
            check(invite.contentEquals(File(app.filesDir, "invite.txt").readBytes()))
            assertEquals(addresses, runBlocking { store.client.listTransports(account) })
        }
        val secret = "dclogin://local@relay.example/?p=localTestOnly&v=1"
        activity.deliver(secret)
        visible(text(R.string.d_add_relay) and hasClickAction())
        visible(hasText("local@relay.example", substring = true))
        ui.onNode(hasText("localTestOnly", substring = true)).assertDoesNotExist()
        click(text(R.string.d_cancel))
        verify()
        click(icon(R.string.d_switch_profile))
        click(text(R.string.d_add_profile))
        click(text(R.string.d_i_already_have_a_profile))
        val field = visible(hasSetTextAction())
        fun secure(required: Boolean) {
            ui.waitForIdle()
            activity.onActivity {
                val flag = android.view.WindowManager.LayoutParams.FLAG_SECURE
                assertEquals(required, it.window.attributes.flags and flag != 0)
            }
        }
        secure(hide)
        for (sample in listOf("Account: $secret", " DCBACKUP5:local", "  DCACCOUNT:https://relay.example/new")) {
            field.performTextReplacement(sample)
            val fields = field.fetchSemanticsNode().config
            assertTrue(fields.contains(androidx.compose.ui.semantics.SemanticsProperties.Password))
            val visibleText = fields[androidx.compose.ui.semantics.SemanticsProperties.EditableText].text
            check(visibleText.length == sample.length && visibleText.all { it == '•' })
            secure(true)
            field.performTextClearance()
            secure(hide)
        }
        field.performTextReplacement("mailto:qa@example.org")
        click(text(R.string.d_link_this_device))
        visible(text(R.string.d_this_isn_t_a_qr_code_for_linking_a_device))
        click(text(R.string.d_ok))
        verify()
        click(icon(R.string.d_back))
        click(text(R.string.d_get_started))
        visible(hasSetTextAction()).performTextReplacement("Joana")
        click(text(R.string.d_use_invite_code) and hasClickAction())
        visible(text(R.string.d_invitation_code))
        visible(text(R.string.d_create_profile)).assertIsNotEnabled()
        visible(hasSetTextAction()).performTextReplacement("no és una invitació")
        click(text(R.string.d_create_profile))
        visible(text(R.string.d_this_code_can_t_create_a_profile))
        click(text(R.string.d_ok))
        click(icon(R.string.d_back))
        visible(hasSetTextAction() and hasText("Joana"))
        click(icon(R.string.d_back))
        click(icon(R.string.d_back))
        verify()
    }

    @Test fun failedInvitationRetainsTheAccountAndCannotFollowAnotherProfile() = launch("diguesRetryInvite") { activity ->
        dual()
        val account = active(first)
        val ids = runBlocking { store.client.getAllAccountIds() }
        val servers = runBlocking { store.client.listTransports(account) }
        val invitation = ChatInvitation(account, QRResult("askVerifyGroup"), "expired")
        val problem = text(R.string.android_invite_open_failed)
        runBlocking(Dispatchers.Main) { store.openInvitation(invitation) }
        visible(problem)
        activity.recreate()
        visible(problem)
        click(text(R.string.d_retry))
        visible(problem)
        assertSame(invitation, store.failedInvitation)
        click(text(R.string.d_cancel))
        ui.waitForIdle()
        assertNull(store.failedInvitation)
        assertEquals(account, active(first))
        assertEquals(ids, runBlocking { store.client.getAllAccountIds() })
        assertEquals(servers, runBlocking { store.client.listTransports(account) })
        val other = switch(second)
        try {
            runBlocking(Dispatchers.Main) { store.openInvitation(invitation) }
            ui.waitForIdle()
            assertNull(store.failedInvitation)
            assertNull(store.pendingChat)
            assertEquals(other, active(second))
            ui.onNode(problem).assertDoesNotExist()
        } finally {
            if (store.accountId == other) runBlocking(Dispatchers.Main) { store.switchTo(account) }
        }
        assertEquals(account, active(first))
    }

    @Test fun profileShortcutsSelectAndToggleOfflineWithoutChangingProfile() = launch("diguesShortcuts") { activity ->
        dual()
        val account = active(requireNotNull(store.profile).name)
        val offline = store.options.offline
        check(!offline && !store.inCall && !store.sharingLocation)
        try {
            click(icon(R.string.d_switch_profile))
            click(text(R.string.d_select_chats) and hasClickAction())
            visible(icon(R.string.d_select_all))
            click(icon(R.string.d_cancel))
            click(icon(R.string.d_switch_profile))
            click(text(R.string.d_go_offline))
            visible(text(R.string.d_offline))
            assertTrue(store.options.offline)
            activity.recreate()
            visible(text(R.string.d_offline))
            click(icon(R.string.d_switch_profile))
            click(text(R.string.d_go_online))
            assertFalse(store.options.offline)
            assertEquals(account, store.accountId)
            assertEquals(account, runBlocking { store.client.getSelectedAccountId() })
        } finally {
            ui.runOnIdle { if (store.options.offline != offline) store.update { it.copy(offline = offline) } }
        }
    }
}
