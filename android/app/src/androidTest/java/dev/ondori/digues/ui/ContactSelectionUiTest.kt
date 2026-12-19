package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*

internal class ContactSelectionUiTest : DeviceFlow() {
    private fun row(name: String) = hasText(name) and hasClickAction()

    @Test fun deleteSelectedAndSwipeRemoveOnlyTheFilteredContactsKeepingChatsAndDrafts() =
        launch("diguesContactBatch") {
            val account = checkNotNull(store.accountId)
            check(store.profile?.name == "Ada Digues" && store.profiles.all { it.address.endsWith("@nine.testrun.org") })
            fun contacts() = runBlocking { store.client.rpc<List<ContactInfo>>("get_contacts", account, 0, null) }
            val unique = "Tramuntana" + System.nanoTime().toString().takeLast(6)
            val added = mutableMapOf<Long, String>()
            val names = listOf("A $unique", "B $unique", "C $unique")
            val existing = contacts().map { it.id }.toSet()
            var chat: ChatKey? = null
            try {
                val dir = java.io.File(app.cacheDir, "local-contacts-" + System.nanoTime())
                try {
                    runBlocking {
                        RPCClient(NativeTransport(dir)).use { source ->
                            for ((i, name) in names.withIndex()) {
                                val id = source.addAccount()
                                source.command("add_pseudo_transport", id, "$unique-$i@example.invalid")
                                source.setConfig(id, "displayname", name)
                                val card = source.rpc<String>("make_vcard", id, listOf(1L))
                                val contact = store.client.rpc<List<Long>>("import_vcard_contents", account, card).single()
                                check(contact > 9 && contact !in existing)
                                added[contact] = name
                            }
                        }
                    }
                } finally {
                    dir.deleteRecursively()
                }
                check(contacts().filter { it.id in added }.associate { it.id to it.displayName } == added) {
                    "Expected three key contacts, got " + contacts().count { it.id in added }
                }
                val existingChat = ChatKey(account, runBlocking {
                    store.client.rpc<Long>("create_chat_by_contact_id", account, added.keys.first())
                })
                check(runBlocking { store.client.getFullChatById(existingChat) }.contactIds?.single() == added.keys.first())
                chat = existingChat
                runBlocking { store.client.setDraft(existingChat, "Passeig vora mar", null) }
                click(text(R.string.d_contacts) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))
                visible(hasSetTextAction()).performTextReplacement(unique)
                visible(row(names[0]))
                click(icon(R.string.d_edit))
                click(icon(R.string.d_select_all))
                for (name in names) visible(row(name)).assertIsOn()
                click(icon(R.string.d_deselect_all))
                for (name in names) visible(row(name)).assertIsOff()
                click(row(names[0]))
                click(row(names[1]))
                click(icon(R.string.d_delete))
                visible(text(R.string.d_this_removes_these_contacts_from_your_list_existing_chats_and_messages_e368e09c))
                click(text(R.string.d_cancel))
                for (name in names.take(2)) visible(row(name)).assertIsOn()
                click(icon(R.string.d_delete))
                click(hasText(app.getString(R.string.d_delete_count_contacts, 2)))
                visible(icon(R.string.d_edit))
                val last = visible(row(names[2]))
                last.performTouchInput { swipe(Offset(width * .86f, height * .48f), Offset(width * .18f, height * .48f), 400) }
                visible(hasText(app.getString(R.string.d_delete_arg, names[2])))
                visible(text(R.string.d_this_removes_the_contact_from_your_list_existing_chats_and_messages_ar_4270c619))
                click(text(R.string.d_delete_contact))
                visible(text(R.string.d_no_results))
                assertEquals(existing, contacts().map { it.id }.toSet())
                assertEquals("Passeig vora mar", runBlocking { store.client.getDraft(existingChat) }?.text)
            } finally {
                val temporary = chat
                runBlocking {
                    if (temporary != null && store.client.getFullChatById(temporary).contactIds?.singleOrNull() == added.keys.first()) {
                        store.client.command("delete_chat", account, temporary.chatId)
                    }
                    val kept = store.client.rpc<List<ContactInfo>>("get_contacts", account, 0, null)
                    for (person in kept) if (person.displayName == added[person.id]) store.client.deleteContact(ContactKey(account, person.id))
                }
            }
        }
}
