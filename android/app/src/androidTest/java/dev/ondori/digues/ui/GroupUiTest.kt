package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.test.*
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.test.core.app.ActivityScenario
import dev.ondori.digues.MainActivity
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.flow.*

internal class GroupUiTest : DualProfileFlow() {
    private val groupName = "Girona en tren"
    private val channelName = "Horaris de Girona"
    private val greeting = "Ens trobem al vestíbul de l’estació?"
    private val announcement = "Dissabte, tren de les 9.15 a Girona"
    private val mention = "@Núria Digues Mirem els horaris?"
    private val answer = "Surt a les 9.15 des de la via dos"

    private fun row(name: String) = hasText(name) and hasClickAction()
    private fun awaitDialog(id: Long, predicate: (ChatListItem) -> Boolean) = runBlocking {
        withTimeout(60_000L) {
            store.events.filter { it.contextId == id || it.overflow }.map { Unit }.onStart { emit(Unit) }.conflate()
                .map { store.client.loadDialogs(id).all.singleOrNull(predicate) }.filterNotNull().first()
        }
    }

    private fun home(name: String): Long {
        dual()
        val account = if (store.profile?.name == name) active(name) else switch(name)
        visible(icon(R.string.d_new_message))
        return account
    }

    private fun sendOnce(key: ChatKey, body: String, edit: (() -> Unit)? = null) {
        check(key.accountId == store.accountId)
        if (runBlocking { history(key) }.none { it.isOutgoing && it.text == body }) {
            val text = visible(hasSetTextAction(), 45_000L)
            if (edit != null) edit() else text.performTextReplacement(body)
            text.assertTextContains(body)
            click(icon(R.string.d_send))
        }
        val list = awaitHistory(key) { messages -> messages.any { it.text == body && it.isOutgoing && it.state >= 24 } }
        assertEquals(1, list.count { it.text == body && it.isOutgoing })
    }

    private fun connect(activity: ActivityScenario<MainActivity>, primary: Long, secondary: Long): Long {
        val link = runBlocking { store.client.getChatSecurejoinQrCode(secondary) }
        val checked = runBlocking { store.client.inspectLink(primary, link) }
        check(checked.action == LinkAction.Contact)
        val contact = requireNotNull(checked.result.contactId)
        val existing = store.dialogs?.all?.singleOrNull { it.dmChatContact == contact }
        if (existing == null) {
            activity.deliver(DeepLink.shareable(link))
            click(text(R.string.d_start_chat))
        } else click(row(existing.name))
        val chat = awaitDialog(primary) { it.dmChatContact == contact && it.isEncrypted }
        val key = ChatKey(primary, chat.id)
        val person = runBlocking { store.client.getContact(primary, contact) }
        check(person.isKeyContact && person.displayName == second)
        visible(icon(R.string.d_attach), 45_000L)
        sendOnce(key, greeting)
        val peer = awaitDialog(secondary) { it.name == first && it.isEncrypted }
        awaitHistory(ChatKey(secondary, peer.id)) { lines -> lines.any { !it.isOutgoing && it.text == greeting } }
        click(icon(R.string.d_back))
        return contact
    }

    private fun create(name: String, isChannel: Boolean, member: String? = null): ChatKey {
        val dialogs = requireNotNull(store.dialogs)
        val existing = dialogs.all.singleOrNull { it.name == name }
        if (existing == null) {
            click(icon(R.string.d_new_message))
            click(text(if (isChannel) R.string.d_new_channel else R.string.d_new_group))
            if (member != null) {
                click(row(member))
                visible(row(member)).assertIsOn()
                click(icon(R.string.d_next))
            }
            val field = if (isChannel) R.string.d_channel_name else R.string.d_group_name
            visible(text(field) and hasSetTextAction()).performTextReplacement(name)
            click(icon(R.string.d_create))
        } else click(row(name))
        visible(icon(R.string.d_attach))
        val chat = awaitDialog(dialogs.accountId) { it.name == name }
        assertEquals(if (isChannel) "OutBroadcast" else "Group", chat.chatType)
        return ChatKey(dialogs.accountId, chat.id)
    }

    private fun waitForMembers(key: ChatKey, expected: List<Long>) = runBlocking {
        withTimeout(15_000L) {
            store.events.filter { it.affects(key) }.map { Unit }.onStart { emit(Unit) }.conflate()
                .map { store.client.getFullChatById(key).contactIds.orEmpty().filter { it > 9 } }.first { it.sorted() == expected.sorted() }
        }
    }

    private fun group(account: Long): ChatKey {
        val dialogs = requireNotNull(store.dialogs)
        val chat = dialogs.all.single { it.isGroup && it.name == groupName }
        val id = dialogs.all.single { it.name == second && it.isEncrypted }.dmChatContact
        val key = ChatKey(account, chat.id)
        val members = runBlocking { store.client.getFullChatById(key).contactIds.orEmpty().filter { it > 9 } }
        check(members == listOf(id) && dialogs.accountId == account)
        return key
    }

    private fun openMessage(body: String) {
        val row = hasText(body) and hasClickAction()
        val list = ui.onNode(hasScrollToIndexAction())
        list.performScrollToNode(row)
        // The translucent header and composer cover both ends of this reverse-layout list.
        val center = list.fetchSemanticsNode().boundsInRoot.center.y
        val message = visible(row).fetchSemanticsNode().boundsInRoot.center.y
        list.performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.ScrollBy) { it(0f, center - message) }
        ui.waitForIdle()
        visible(row).performTouchInput { longClick() }
        visible(icon(R.string.d_message_info))
    }

    private fun choose(action: Int) {
        ui.onNode(text(action) and hasClickAction()).performScrollTo().assertIsDisplayed().performClick()
        ui.waitForIdle()
    }

    @OptIn(ExperimentalTestApi::class)
    @Test fun concealedTextReservesItsFullBoundsAndBlocksAccessibilityUntilRevealed() = launch("diguesSpoiler") {
        val account = home(first)
        val chat = group(account)
        val other = store.profiles.single { it.name == second }.id
        val destination = ChatKey(other, awaitDialog(other) { it.isGroup && it.name == groupName && it.isEncrypted }.id)
        val phrase = "A les deu visitarem els jardins de la Francesa i després baixarem fins al riu per la pujada de Sant Domènec."
        val prefix = "La sorpresa és aquesta"
        val body = "$prefix\n||$phrase||"
        val visibleBody = "$prefix\n$phrase"
        check(runBlocking { store.client.getDraft(chat) } == null)
        click(row(groupName))
        sendOnce(chat, body)
        val delivered = awaitHistory(destination) { messages -> messages.any { it.text == body && !it.isOutgoing } }
        assertEquals(1, delivered.count { it.text == body && !it.isOutgoing })
        val hidden = hasText(value(R.string.d_reveal_spoiler), substring = true) and hasText(prefix, substring = true)
        ui.onNode(hasScrollToIndexAction()).performScrollToNode(hidden)
        val concealed = visible(hidden)
        val before = concealed.fetchSemanticsNode().boundsInRoot
        ui.onAllNodes(hasText("Sant Domènec", substring = true)).assertCountEquals(0)
        concealed.performCustomAccessibilityActionWithLabel(value(R.string.d_reveal_spoiler))
        ui.waitForIdle()
        val after = visible(hasText(visibleBody)).fetchSemanticsNode().boundsInRoot
        assertEquals(before, after)
        click(icon(R.string.d_back))
        visible(icon(R.string.d_new_message))
        click(row(groupName))
        ui.onNode(hasScrollToIndexAction()).performScrollToNode(hidden)
        val touch = visible(hidden)
        // The keyboard may have closed while switching screens.
        val beforeTap = touch.fetchSemanticsNode().boundsInRoot
        assertEquals(before.size, beforeTap.size)
        touch.performTouchInput { click(center) }
        val again = visible(hasText(visibleBody)).fetchSemanticsNode().boundsInRoot
        assertEquals(beforeTap, again)
        ui.onNode(icon(R.string.d_message_info)).assertDoesNotExist()
    }

    @OptIn(ExperimentalTestApi::class)
    @Test fun formatSelectionSendAndReopenFromBothProfiles() = launch("diguesFormat") {
        val account = home(first)
        val chat = group(account)
        val other = store.profiles.single { it.name == second }.id
        val destination = ChatKey(other, awaitDialog(other) { it.isGroup && it.name == groupName && it.isEncrypted }.id)
        val plain = "Passeig per la Devesa"
        val body = "Passeig per la **Devesa**"
        val draft = runBlocking { store.client.getDraft(chat) }
        val beforeEdit = "Ara vinc"
        check(draft == null || draft.text in setOf(body, beforeEdit) && draft.quote == null && draft.file == null)
        click(row(groupName))
        val field = visible(hasSetTextAction())
        field.performTextReplacement(plain)
        field.performTextInputSelection(TextRange(plain.indexOf("Devesa"), plain.length))
        field.performCustomAccessibilityActionWithLabel(value(R.string.d_format))
        click(text(R.string.d_bold))
        field.assertTextContains(body)
        val range = field.fetchSemanticsNode().config[SemanticsProperties.TextSelectionRange]
        assertEquals("Devesa", body.substring(range.min, range.max))
        field.performKeyInput { withKeyDown(Key.CtrlLeft) { pressKey(Key.B) } }
        field.assertTextContains(plain)
        field.performCustomAccessibilityActionWithLabel(value(R.string.d_format))
        click(text(R.string.d_link))
        val target = visible(hasSetTextAction() and hasAnyAncestor(isDialog()))
        target.performTextReplacement("javascript:alert()")
        visible(text(R.string.d_add)).assertIsNotEnabled()
        target.performTextReplacement("girona.cat")
        click(text(R.string.d_add))
        field.assertTextContains("Passeig per la [Devesa](https://girona.cat)")
        field.performTextReplacement(plain)
        field.performTextInputSelection(TextRange(plain.indexOf("Devesa"), plain.length))
        field.performKeyInput { withKeyDown(Key.CtrlLeft) { pressKey(Key.B) } }
        field.assertTextContains(body)
        if (runBlocking { history(chat) }.none { it.text == body && it.isOutgoing }) click(icon(R.string.d_send))
        else field.performTextClearance()
        val local = awaitHistory(chat) { messages -> messages.any { it.text == body && it.isOutgoing } }
        assertEquals(1, local.count { it.text == body && it.isOutgoing })
        val remote = awaitHistory(destination) { messages -> messages.any { it.text == body && !it.isOutgoing } }
        assertEquals(1, remote.count { it.text == body && !it.isOutgoing })
        ui.onNode(hasScrollToIndexAction()).performScrollToNode(hasText(plain) and hasClickAction())
        val displayed = ui.onNode(hasText(plain), useUnmergedTree = true)
            .fetchSemanticsNode().config[SemanticsProperties.Text].single { it.text == plain }
        assertTrue(displayed.spanStyles.any { span ->
            span.item.fontWeight == androidx.compose.ui.text.font.FontWeight.Bold &&
                displayed.text.substring(span.start, span.end) == "Devesa"
        })
        field.performTextReplacement(beforeEdit)
        openMessage(plain)
        choose(R.string.d_edit)
        field.assertTextContains(body)
        visible(text(R.string.d_edit_message) and hasText(plain))
        click(icon(R.string.d_cancel_editing))
        field.assertTextContains(beforeEdit)
        field.performTextClearance()
        click(icon(R.string.d_back))
        visible(icon(R.string.d_new_message))
        assertNull(runBlocking { store.client.getDraft(chat) })
    }

    @OptIn(ExperimentalTestApi::class)
    @Test fun mentionsAndSearchHighlightTheActualVisibleWords() = launch("diguesMentions") {
        val account = home(first)
        group(account)
        click(row(groupName))
        visible(icon(R.string.d_attach))
        ui.onNode(hasScrollToIndexAction()).performScrollToNode(hasText(mention) and hasClickAction())
        val label = ui.onNode(hasText(mention), useUnmergedTree = true)
        label.assertIsDisplayed().performFirstLinkClick { it.start == 0 && it.end == second.length + 1 }
        visible(text(R.string.d_open_chat))
        visible(hasText(second) and hasAnyAncestor(isDialog()))
        click(text(R.string.d_open_chat))
        visible(row(second) and !hasText(answer))
        visible(icon(R.string.d_audio_call))
        visible(hasSetTextAction())
        click(icon(R.string.d_back))
        visible(row(groupName))
        click(icon(R.string.d_search_in_chat))
        visible(hasSetTextAction()).performTextReplacement("via dos")
        visible(hasText(app.getString(R.string.d_count_of_count, 1, 1)))
        val message = ui.onNode(hasText(answer), useUnmergedTree = true)
        val highlighted = message.fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsProperties.Text]
            .single { it.text == answer }
        assertTrue(highlighted.spanStyles.any { span ->
            span.item.background == androidx.compose.ui.graphics.Color(0xffffd66b) &&
                highlighted.text.substring(span.start, span.end) == "via dos"
        })
    }

    @Test fun avatarsAndTogglingReflectBothProfilesInTheEncryptedGroup() = launch("diguesReactors") {
        val account = home(first)
        val chat = group(account)
        val other = store.profiles.single { it.name == second }.id
        val group = awaitDialog(other) { it.isGroup && it.name == groupName && it.isEncrypted }
        val destination = ChatKey(other, group.id)
        val local = runBlocking { history(chat) }.single { it.text == mention && it.isOutgoing }
        val remote = runBlocking { history(destination) }.single { it.text == mention && !it.isOutgoing }
        val emoji = "👍"
        fun count(m: ChatMessage) = m.reactions?.reactions?.singleOrNull { it.emoji == emoji }?.count ?: 0
        fun reaction(m: ChatMessage) = m.reactions?.reactions?.singleOrNull { it.isFromSelf }?.emoji
        fun waitForBoth(n: Int) {
            awaitHistory(chat) { list -> list.any { it.id == local.id && count(it) == n && (reaction(it) == emoji) == (n == 2) } }
            awaitHistory(destination) { list -> list.any { it.id == remote.id && count(it) == n && reaction(it) == emoji } }
        }
        check(runBlocking { store.client.getFullChatById(destination) }.contactIds.orEmpty().filter { it > 9 } == listOf(remote.fromId))
        if (reaction(remote) != emoji) runBlocking { store.client.sendReaction(MessageKey(other, remote.id), listOf(emoji)) }
        val both = hasContentDescription(emoji, substring = true) and hasContentDescription(first, substring = true) and
            hasContentDescription(second, substring = true) and hasClickAction() and isSelected()
        val single = hasContentDescription(app.getString(R.string.d_arg_from_arg, emoji, second)) and hasClickAction() and isNotSelected()
        click(row(groupName))
        visible(icon(R.string.d_attach))
        val timeline = ui.onNode(hasScrollToIndexAction())
        timeline.performScrollToNode(hasText(mention) and hasClickAction())
        fun toggle(matcher: SemanticsMatcher, updated: SemanticsMatcher) {
            val viewport = timeline.fetchSemanticsNode().boundsInRoot
            val top = viewport.top + viewport.height * .18f
            val bottom = viewport.bottom - viewport.height * .18f
            val y = visible(matcher).fetchSemanticsNode().boundsInRoot.center.y
            // Scroll-to-node includes the content behind the translucent header and composer.
            if (y !in top..bottom) timeline.performTouchInput {
                val dy = (viewport.center.y - y).coerceIn(-height * .32f, height * .32f)
                down(center)
                moveBy(Offset(0f, dy / 2f), 90L)
                moveBy(Offset(0f, dy / 2f), 90L)
                move(180L)
                up()
            }
            ui.waitForIdle()
            check(visible(matcher).fetchSemanticsNode().boundsInRoot.center.y in top..bottom)
            click(matcher)
            visible(updated)
        }
        if (reaction(local) == emoji) {
            waitForBoth(2)
            toggle(both, single)
        }
        waitForBoth(1)
        toggle(single, both)
        waitForBoth(2)
        visible(both)
        toggle(both, single)
        waitForBoth(1)
        toggle(single, both)
        waitForBoth(2)
        visible(both)
        assertEquals(account, store.accountId)
    }

    @Test fun viewReceiptAndOriginalThenFollowBookmarkBackToItsGroup() = launch("diguesDetails") {
        val account = home(first)
        val key = group(account)
        val originals = runBlocking { history(key) }
        val incoming = originals.single { !it.isOutgoing && it.text == answer }
        val saved = requireNotNull(store.dialogs).all.single { it.isSelfTalk }
        val destination = ChatKey(account, saved.id)
        val draft = runBlocking { store.client.getDraft(destination) }
        click(row(groupName))
        openMessage(answer)
        click(icon(R.string.d_message_info))
        visible(text(R.string.d_received))
        visible(text(R.string.d_sent))
        visible(text(R.string.d_technical_details))
        click(icon(R.string.d_close))
        openMessage(mention)
        click(icon(R.string.d_message_info))
        visible(text(R.string.d_sent))
        if (originals.single { it.text == mention }.state == 28) visible(hasText(second))
        click(icon(R.string.d_close))
        openMessage(answer)
        choose(R.string.d_original_message)
        visible(text(R.string.d_original_message))
        visible(hasText(answer) and !hasClickAction())
        click(icon(R.string.d_close))
        if (incoming.savedMessageId == null) {
            openMessage(answer)
            choose(R.string.d_message_save)
        }
        val copy = awaitHistory(destination) { messages -> messages.any { it.originalMsgId == incoming.id } }
            .single { it.originalMsgId == incoming.id }
        assertEquals(answer, copy.text)
        click(icon(R.string.d_back))
        click(row(saved.name))
        openMessage(answer)
        choose(R.string.d_show_in_chat)
        visible(row(groupName))
        openMessage(answer)
        choose(R.string.d_unsave)
        awaitHistory(destination) { messages -> messages.none { it.id == copy.id } }
        val after = runBlocking { store.client.getMessage(MessageKey(account, incoming.id)) }
        assertEquals(answer, after.text)
        assertNull(after.savedMessageId)
        assertEquals(draft?.text, runBlocking { store.client.getDraft(destination) }?.text)
    }

    @Test fun replyPrivatelyPreservesTextAndQuotesAGroupMessage() = launch("diguesPrivateReply") {
        val account = home(first)
        val key = group(account)
        val other = store.profiles.single { it.name == second }.id
        val contact = requireNotNull(store.dialogs).all.single { it.name == second && it.isEncrypted }
        val target = ChatKey(account, contact.id)
        val destination = ChatKey(other, awaitDialog(other) { it.name == first && it.isEncrypted }.id)
        val incoming = runBlocking { history(key) }.single { it.fromId == contact.dmChatContact && it.text == answer }
        val note = "Gràcies! Ja tinc el bitllet de tornada."
        val draft = runBlocking { store.client.getDraft(target) }
        check(draft == null || draft.text == note && draft.file == null)
        if (runBlocking { history(target) }.none { it.text == note }) {
            click(row(second))
            visible(hasSetTextAction()).performTextReplacement(note)
            click(icon(R.string.d_back))
            visible(hasText(note) and hasText(second) and hasClickAction())
            click(row(groupName))
            openMessage(answer)
            choose(R.string.d_reply_privately)
            visible(hasText(app.getString(R.string.d_reply_to_arg, second)))
            visible(hasSetTextAction()).assertTextContains(note)
            val quote = runBlocking { store.client.getDraft(target) }?.quote
            assertEquals(incoming.id, quote?.messageId)
            assertEquals(key.chatId, quote?.chatId)
            sendOnce(target, note) {}
        }
        val received = awaitHistory(destination) { list -> list.any { it.text == note } }.single { it.text == note }
        assertFalse(received.isOutgoing)
        assertEquals(answer, received.quote?.text)
        assertEquals(1, runBlocking { history(target) }.count { it.text == note })
        assertFalse(runBlocking { history(key) }.any { it.text == note })
    }

    @Test fun forwardToSecondSavedChatWithoutSwitchingOrChangingItsDraft() = launch("diguesForward") {
        val account = home(first)
        group(account)
        val other = store.profiles.single { it.name == second }.id
        val self = requireNotNull(store.dialogs).all.single { it.isSelfTalk }
        val destination = awaitDialog(other) { it.isSelfTalk }
        val source = ChatKey(account, self.id)
        val target = ChatKey(other, destination.id)
        assertEquals(self.id, destination.id)
        val draft = runBlocking { store.client.getDraft(target) }?.text
        check(draft == "Ruta de la Núria al pont")
        val existing = runBlocking { history(source) }.map { it.id }
        if (runBlocking { history(target) }.none { it.text == answer }) {
            click(row(groupName))
            openMessage(answer)
            choose(R.string.d_forward)
            visible(text(R.string.d_forward_to))
            click(row(first))
            click(row(second) and hasAnyAncestor(isPopup()))
            click(row(destination.name) and hasText(requireNotNull(draft)))
            visible(row(groupName))
        }
        val sent = awaitHistory(target) { messages -> messages.any { it.text == answer } }.single { it.text == answer }
        assertTrue(sent.isOutgoing && sent.isForwarded)
        assertEquals(account, active(first))
        assertEquals(existing, runBlocking { history(source) }.map { it.id })
        assertEquals(draft, runBlocking { store.client.getDraft(target) }?.text)
    }

    @Test fun editPinAndDeleteForEveryoneAcrossProfiles() = launch("diguesGroupActions") {
        val account = home(first)
        val source = group(account)
        val other = store.profiles.single { it.name == second }.id
        val target = ChatKey(other, awaitDialog(other) { it.isGroup && it.name == groupName }.id)
        val before = "Anem a la via tres"
        val after = "Correcció, és la via dos"
        val previous = runBlocking { history(source) }.singleOrNull { it.isOutgoing && it.text in setOf(before, after) }
        check(runBlocking { store.client.getDraft(source) } == null)
        click(row(groupName))
        if (previous?.text != after) {
            sendOnce(source, before)
            awaitHistory(target) { list -> list.any { it.text == before && !it.isOutgoing } }
            openMessage(before)
            choose(R.string.d_edit)
            visible(hasSetTextAction()).assertTextContains(before).performTextReplacement(after)
            click(icon(R.string.d_done))
        }
        val edited = awaitHistory(target) { list -> list.any { it.text == after && it.isEdited && !it.isOutgoing } }
        val remote = edited.single { it.text == after }
        val message = runBlocking { history(source) }.single { it.isOutgoing && it.text == after }
        if (!message.isPinned) {
            openMessage(after)
            choose(R.string.d_pin)
        }
        visible(text(R.string.d_pinned_message))
        assertTrue(runBlocking { store.client.getMessage(MessageKey(account, message.id)) }.isPinned)
        click(icon(R.string.d_pinned_messages))
        choose(R.string.d_unpin)
        awaitHistory(source) { list -> list.any { it.id == message.id && !it.isPinned } }
        openMessage(after)
        choose(R.string.d_delete)
        click(text(R.string.d_delete_for_everyone))
        awaitHistory(source) { list -> list.none { it.id == message.id } }
        awaitHistory(target) { list -> list.none { it.id == remote.id } }
        assertTrue(runBlocking { history(source) }.any { it.text == answer })
    }

    @Test fun chipDeletionBackTrackingAndMemberChanges() = launch("diguesMembership") {
        val account = home(first)
        val contact = requireNotNull(store.dialogs).all.single { it.name == second && it.isEncrypted }
        val id = requireNotNull(contact.dmChatContact)
        val title = "Passejades pel barri vell"
        val current = store.dialogs?.all?.singleOrNull { it.name == title }
        if (current == null) {
            click(icon(R.string.d_new_message))
            click(text(R.string.d_new_group))
            ui.onAllNodes(icon(R.string.d_next)).assertCountEquals(0)
            click(row(second))
            visible(row(second)).assertIsOn()
            click(row("Test Peer"))
            visible(row("Test Peer")).assertIsOn()
            click(row("Test"))
            visible(row("Test Peer")).assertIsOn()
            click(row("Test"))
            visible(row("Test Peer")).assertIsOff()
            click(icon(R.string.d_next))
            val editor = visible(hasSetTextAction())
            editor.performTextReplacement(title)
            click(icon(R.string.d_back))
            visible(row(second)).assertIsOn()
            visible(row("Test Peer")).assertIsOff()
            click(icon(R.string.d_next))
            visible(hasSetTextAction()).assertTextContains(title)
            click(icon(R.string.d_create))
        } else click(row(title))
        visible(icon(R.string.d_attach))
        val chat = awaitDialog(account) { it.name == title && it.isGroup }
        val key = ChatKey(account, chat.id)
        click(row(title))
        val members = runBlocking { store.client.getFullChatById(key).contactIds.orEmpty().filter { it > 9 } }
        check(members.all { it == id })
        if (id in members) {
            click(row(second))
            click(text(R.string.d_remove_from_group))
            visible(hasText(app.getString(R.string.d_remove_arg_from_this_group, second)))
            click(text(R.string.d_remove))
            waitForMembers(key, emptyList())
        }
        click(text(R.string.d_add_member))
        visible(text(R.string.d_invite_by_link))
        click(row(second) and isToggleable())
        visible(row(second) and isToggleable()).assertIsOn()
        click(text(R.string.d_add))
        waitForMembers(key, listOf(id))
        visible(row(second))
        click(text(R.string.d_more_187897ce) and hasClickAction())
        click(text(R.string.d_duplicate_group))
        visible(hasSetTextAction()).assertTextContains(title)
        visible(hasText(second))
        click(icon(R.string.d_back))
        visible(text(R.string.d_add_member))
        assertEquals(1, runBlocking { store.client.loadDialogs(account) }.all.count { it.name == title })
    }

    @Test fun startEncryptedChatCreateGroupMentionMemberAndSearchBySender() = launch("diguesGroup") { activity ->
        val primary = home(first)
        val secondary = store.profiles.single { it.name == second }.id
        val contact = connect(activity, primary, secondary)
        val group = create(groupName, false, second)
        val info = runBlocking { store.client.getFullChatById(group) }
        check(info.contactIds?.filter { it > 9 } == listOf(contact) && info.isEncrypted)
        sendOnce(group, mention) {
            val editor = visible(hasSetTextAction())
            editor.performTextReplacement("@Nú")
            click(row(second))
            editor.assertTextContains("@Núria Digues ")
            editor.performTextInput("Mirem els horaris?")
        }
        val target = awaitDialog(secondary) { it.name == groupName && it.isEncrypted }
        val other = ChatKey(secondary, target.id)
        val incoming = awaitHistory(other) { lines -> lines.any { !it.isOutgoing && it.text == mention } }
        assertEquals(first, incoming.first { it.text == mention }.sender.displayName)
        click(icon(R.string.d_back))
        assertEquals(secondary, home(second))
        click(row(groupName))
        if (target.isContactRequest) click(text(R.string.d_accept))
        visible(icon(R.string.d_attach))
        sendOnce(other, answer)
        click(icon(R.string.d_back))
        awaitHistory(group) { lines -> lines.any { !it.isOutgoing && it.text == answer } }
        assertEquals(primary, home(first))
        click(row(groupName))
        visible(hasText(answer))
        click(icon(R.string.d_search_in_chat))
        click(icon(R.string.d_search_by_sender))
        val sender = runBlocking { store.client.getContact(primary, contact) }
        click(row(second) and hasText(sender.address))
        visible(icon(R.string.d_show_as_list))
        visible(hasSetTextAction()).performTextReplacement("via dos")
        visible(hasText(app.getString(R.string.d_count_of_count, 1, 1)))
        click(icon(R.string.d_show_as_list))
        visible(hasText(answer) and hasClickAction())
        click(icon(R.string.d_close))
    }

    @Test fun broadcastLinkCreatesAReadOnlySubscriptionOnTheOtherProfile() = launch("diguesBroadcast") { activity ->
        val primary = home(first)
        val secondary = store.profiles.single { it.name == second }.id
        val source = create(channelName, true)
        val code = runBlocking { store.client.getChatSecurejoinQrCode(primary, source.chatId) }
        val checked = runBlocking { store.client.inspectLink(secondary, code) }
        check(checked.action == LinkAction.Broadcast && checked.label == channelName)
        click(icon(R.string.d_back))
        assertEquals(secondary, home(second))
        if (store.dialogs?.all?.none { it.name == channelName } == true) {
            activity.deliver(DeepLink.shareable(code))
            visible(text(R.string.d_join_channel))
            visible(hasText(app.getString(R.string.d_join_the_channel_arg, channelName)))
            click(text(R.string.d_join))
        } else click(row(channelName))
        visible(icon(R.string.d_search_in_chat))
        val received = awaitDialog(secondary) { it.chatType == "InBroadcast" && it.name == channelName }
        val subscription = ChatKey(secondary, received.id)
        assertFalse(runBlocking { store.client.getBasicChatInfo(subscription) }.canSend == true)
        ui.onAllNodes(icon(R.string.d_attach)).assertCountEquals(0)
        click(icon(R.string.d_back))
        assertEquals(primary, home(first))
        click(row(channelName))
        visible(icon(R.string.d_attach))
        runBlocking {
            withTimeout(60_000L) {
                store.events.filter { it.contextId == primary || it.overflow }.map { Unit }.onStart { emit(Unit) }.conflate()
                    .map { store.client.getFullChatById(source).contactIds.orEmpty().filter { it > 9 } }
                    .first { members -> members.size == 1 && store.client.getContact(primary, members.single()).displayName == second }
            }
        }
        sendOnce(source, announcement)
        awaitHistory(subscription) { lines -> lines.any { !it.isOutgoing && it.text == announcement } }
        click(icon(R.string.d_back))
        assertEquals(secondary, home(second))
        click(row(channelName))
        visible(hasText(announcement))
        ui.onAllNodes(hasSetTextAction()).assertCountEquals(0)
        click(icon(R.string.d_back))
        home(first)
        Unit
    }

    @OptIn(ExperimentalTestApi::class)
    @Test fun wideTableOpensPansZoomsAndCopiesTheEntireMessageGrid() = launch("diguesTable") {
        val account = home(first)
        val chat = group(account)
        val destination = testGroup(store.profiles.single { it.name == second }.id)
        val body = """
            **Parada** | Hora | Activitat | Durada | Punt de trobada
            :--- | :---: | :--- | ---: | :---
            Girona | 09.15 | Cafè | 20 min | Estació
            Devesa | 09.45 | Passeig | 30 min | Plàtans
            Sant Feliu | 10.30 | Basílica | 25 min | Escales
            Banys Àrabs | 11.00 | Visita | 20 min | Entrada
            Muralla | 11.30 | Panoràmica | 45 min | Torre
            Sant Domènec | 12.30 | Dinar | 90 min | Plaça
            El Call | 14.15 | Museu | 35 min | Carrer de la Força
            Onyar | 15.10 | Cases | 25 min | Pont
            Rambla | 15.45 | Mercat | 30 min | Arcades
            Santa Clara | 16.30 | Gelat | 15 min | Cantonada
            Vista Alegre | 17.30 | Jardins | 25 min | Font
            Sant Narcís | 18.15 | Concert | 60 min | Teatre
            Estació | 20.00 | Tornada | 30 min | Via dos
        """.trimIndent()
        check(runBlocking { store.client.getDraft(chat) } == null)
        click(row(groupName))
        sendOnce(chat, body)
        awaitHistory(destination) { messages -> messages.any { it.text == body && !it.isOutgoing } }
        val footer = text(R.string.d_show_table) and hasClickAction()
        ui.onNode(hasScrollToIndexAction()).performScrollToNode(footer)
        visible(footer).performClick()
        val inside = hasAnyAncestor(isDialog())
        visible(icon(R.string.d_copy_table))
        val percent = SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "100%")
        visible(inside and percent)
        click(icon(R.string.android_fit_width) and inside)
        visible(icon(R.string.android_original_size) and inside)
        visible(hasText("Parada") and inside)
        visible(hasText("Punt de trobada") and inside)
        click(icon(R.string.android_original_size) and inside)
        visible(inside and percent)
        click(icon(R.string.d_zoom) and inside)
        val enlarged = SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "200%")
        val zoomed = visible(inside and enlarged)
        zoomed.performTouchInput { swipeLeft() }
        zoomed.performTouchInput { swipeUp() }
        zoomed.performTouchInput { swipeUp() }
        click(icon(R.string.d_zoom) and inside)
        visible(inside and percent)
        click(icon(R.string.d_copy_table))
        val clip = ui.runOnIdle {
            app.getSystemService(android.content.ClipboardManager::class.java).primaryClip
        }
        val plain = checkNotNull(clip).getItemAt(0).text.toString()
        assertTrue(plain.startsWith("Parada\tHora\tActivitat\tDurada\tPunt de trobada\nGirona\t09.15"))
        assertTrue(plain.endsWith("Tornada\t30 min\tVia dos"))
        assertEquals(14, plain.lines().size)
        assertTrue(plain.lines().all { it.split('\t').size == 5 })
        click(icon(R.string.d_back) and inside)
        visible(footer)
    }

    @Test fun privatePhotoRepliesShowOriginalAndJumpAcrossChats() = launch("diguesPhotoReply") {
        val account = home(second)
        val chat = testGroup(account)
        val contact = requireNotNull(store.dialogs).all.single { it.isEncrypted && it.name == first && !it.isGroup }
        val target = ChatKey(account, contact.id)
        val caption = "Un trosset del cel de Girona"
        val body = "Em passes la foto sencera?"
        val photo = runBlocking { history(chat) }.last { !it.isOutgoing && it.text == caption && it.file != null }
        check(photo.fromId == contact.dmChatContact && photo.viewType == "Image")
        val draft = runBlocking { store.client.getDraft(target) }
        check(draft == null || draft.quote?.messageId == photo.id && draft.text.isBlank())
        val exists = runBlocking { history(target) }.any { it.isOutgoing && it.text == body }
        if (!exists) {
            openGroup()
            latest(hasContentDescription(caption)).performTouchInput { longClick() }
            visible(icon(R.string.d_message_info))
            choose(R.string.d_reply_privately)
            visible(icon(R.string.d_cancel_reply))
            visible(hasText(app.getString(R.string.d_reply_to_arg, first)) and icon(R.string.d_photo) and hasText(caption))
            sendOnce(target, body)
        } else visibleDialog(first).performClick()
        val sent = runBlocking { history(target) }.single { it.isOutgoing && it.text == body }
        val quoted = requireNotNull(sent.quote)
        assertEquals(chat.chatId, quoted.chatId)
        assertEquals(photo.id, quoted.messageId)
        assertEquals(photo.file, quoted.image)
        assertEquals("Image", quoted.viewType)
        val preview = hasText(caption) and icon(R.string.d_photo) and hasClickAction()
        visible(preview).performClick()
        visible(row(groupName))
        latest(hasContentDescription(caption))
        assertEquals(account, store.accountId)
        assertFalse(runBlocking { history(chat) }.any { it.text == body })
        click(icon(R.string.d_back))
        visible(hasText(body) and hasClickAction())
        visible(preview)
        click(icon(R.string.d_back))
        if (!exists) {
            visible(row(groupName))
            click(icon(R.string.d_back))
        }
        visible(icon(R.string.d_new_message))
        switch(first)
    }
}
