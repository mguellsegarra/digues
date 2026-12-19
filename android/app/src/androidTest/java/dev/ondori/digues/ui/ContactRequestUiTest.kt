package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import dev.ondori.digues.relayQr
import java.io.File
import kotlinx.coroutines.flow.*

internal class ContactRequestUiTest : DualProfileFlow() {
    private val sender = "Laia Digues"
    private val greeting = "Hola, Núria! Em passes els horaris del tren?"
    private val response = "Sí, sortim de Girona a les 10.15"
    private val directory get() = File(app.noBackupFilesDir, "test-request-sender")

    private fun recipient(): Long {
        dual()
        return if (store.profile?.name == second) active(second) else switch(second)
    }

    private fun participant(account: Long) = runBlocking {
        withTimeout(60_000L) {
            store.events.filter { it.contextId == account || it.overflow }.map { Unit }.onStart { emit(Unit) }.conflate()
                .map { store.client.loadDialogs(account).all.singleOrNull { it.name == sender && it.isEncrypted } }
                .filterNotNull().first()
        }
    }

    private fun withSender(account: Long, create: Boolean, block: suspend (CoreClient, ChatKey) -> Unit) {
        check(create || directory.isDirectory)
        runBlocking {
            val transport = NativeTransport(directory)
            RPCClient(transport).use { client ->
                val ids = client.getAllAccountIds()
                val id = if (ids.isEmpty() && create) client.addAccount() else ids.single()
                if (create && !client.isConfigured(id)) {
                    client.setConfig(id, "displayname", sender)
                    client.addTransportFromQr(id, relayQr("nine.testrun.org"))
                }
                check(client.getConfig(id, "displayname") == sender)
                val card = store.client.rpc<String>("make_vcard", account, listOf(1L))
                val contact = client.rpc<List<Long>>("import_vcard_contents", id, card).single()
                val person = client.getContact(id, contact)
                check(person.isKeyContact && person.displayName == second && person.address.endsWith("@nine.testrun.org"))
                check(person.address == store.profiles.single { it.name == second }.address)
                val target = ChatKey(id, client.rpc<Long>("create_chat_by_contact_id", id, contact))
                check(client.getFullChatById(target).isEncrypted)
                transport.startIo()
                try { block(client, target) } finally { transport.stopIo() }
            }
        }
    }

    @Test fun receiveFirstContactFromAnUnknownEncryptedSender() = launch("diguesFirstContact") {
        val account = recipient()
        val known = runBlocking { store.client.loadDialogs(account).all.singleOrNull { it.name == sender } }
        check(known == null || known.isContactRequest && directory.exists())
        withSender(account, true) { client, target ->
            val ids = client.getMessageIds(target)
            val sent = client.getMessages(target.accountId, ids).values.mapNotNull { (it as? MessageResult.Message)?.message }
            if (sent.none { it.isOutgoing && it.text == greeting }) client.sendMsg(target, MessageData(text = greeting))
            val chat = participant(account)
            check(chat.isContactRequest)
            val key = ChatKey(account, chat.id)
            val received = awaitHistory(key) { messages -> messages.any { it.text == greeting && !it.isOutgoing } }
            check(received.count { it.text == greeting } == 1)
            val targetInfo = store.client.getFullChatById(key)
            check(targetInfo.isContactRequest && !targetInfo.allowsReply)
        }
        check(runBlocking { store.client.loadDialogs(store.profiles.single { it.name == first }.id).all.none { it.name == sender } })
    }

    @Test fun acceptOnlyAfterTwoCancelledConfirmationsThenReplyToTheSameSender() = launch("diguesAcceptRequest") {
        val account = recipient()
        val chat = participant(account)
        val key = ChatKey(account, chat.id)
        check(directory.exists())
        val initial = runBlocking { history(key) }
        check(initial.count { !it.isOutgoing && it.text == greeting } == 1)
        visibleDialog(sender).performClick()
        if (chat.isContactRequest) {
            visible(hasText(app.getString(R.string.d_arg_wants_to_chat_with_you, sender)))
            ui.onNode(hasSetTextAction()).assertDoesNotExist()
            ui.onNode(icon(R.string.d_attach)).assertDoesNotExist()
            click(text(R.string.d_block) and hasClickAction())
            visible(hasText(app.getString(R.string.d_block_arg, sender)))
            click(text(R.string.d_cancel))
            click(icon(R.string.d_delete))
            visible(text(R.string.d_delete_this_chat_and_its_messages_from_all_your_devices))
            click(text(R.string.d_cancel))
            check(runBlocking { store.client.getFullChatById(key).isContactRequest })
            click(text(R.string.d_accept))
        }
        visible(icon(R.string.d_attach))
        ui.onNode(text(R.string.d_block) and hasClickAction()).assertDoesNotExist()
        val updated = runBlocking { store.client.getFullChatById(key) }
        check(!updated.isContactRequest && updated.allowsReply)
        withSender(account, false) { client, target ->
            if (initial.none { it.isOutgoing && it.text == response }) {
                visible(hasSetTextAction()).performTextReplacement(response)
                click(icon(R.string.d_send))
            }
            val local = awaitHistory(key) { lines -> lines.any { it.isOutgoing && it.text == response && it.state >= 26 } }
            assertEquals(1, local.count { it.isOutgoing && it.text == response })
            coroutineScope {
                val updates = EventDispatcher(client)
                val job = updates.start(this)
                try {
                    withTimeout(60_000L) {
                        updates.events.filter { it.affects(target) }.map { Unit }.onStart { emit(Unit) }.conflate().first {
                            val ids = client.getMessageIds(target)
                            val messages = client.getMessages(target.accountId, ids).values
                                .mapNotNull { (it as? MessageResult.Message)?.message }
                            messages.count { !it.isOutgoing && it.text == response } == 1
                        }
                    }
                } finally { job.cancelAndJoin() }
            }
        }
        click(icon(R.string.d_back))
        switch(first)
        check(directory.deleteRecursively())
    }
}
