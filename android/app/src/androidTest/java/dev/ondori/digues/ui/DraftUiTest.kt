package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import java.io.File
import kotlinx.coroutines.flow.*

internal class DraftUiTest : DeviceFlow() {
    private fun saved(key: ChatKey, expected: (ChatMessage?) -> Boolean) = runBlocking {
        withTimeout(12_000) {
            store.events.filter { it.affects(key) }.map { Unit }.onStart { emit(Unit) }.conflate()
                .map { store.client.getDraft(key) }.first(expected)
        }
    }

    @Test fun changingACaptionKeepsTheFileUntilExplicitlyRemovedAndReopeningRestoresBoth() =
        launch("diguesFileDraft") { activity ->
            val account = requireNotNull(store.accountId)
            check(store.profile?.name == "Ada Digues" && store.profiles.all { it.address.endsWith("@nine.testrun.org") })
            val name = "Itinerari " + System.nanoTime().toString().takeLast(6)
            val target = ChatKey(account, runBlocking { store.client.rpc<Long>("create_group_chat", account, name, true) })
            check(runBlocking { store.client.getFullChatById(target).contactIds.orEmpty().none { it > 9 } })
            val file = File.createTempFile("via-verda", ".txt", app.cacheDir)
            val body = "Girona – Olot"
            val short = "Via verda"
            val long = "La via verda fins a Olot"
            val filename = "itinerari.txt"
            try {
                file.writeText(body)
                runBlocking {
                    store.client.setDraft(target, short, null, MessageData(file = file.path, filename = filename, viewtype = "File"))
                    store.refresh()
                    withTimeout(12_000) { snapshotFlow { store.dialogs?.byId?.get(target.chatId) }.filterNotNull().first() }
                }
                check(file.delete())
                visibleDialog(name).performClick()
                visible(hasSetTextAction()).assertTextContains(short)
                visible(hasText(filename) and hasClickAction())
                visible(hasSetTextAction()).performTextReplacement(long)
                click(icon(R.string.d_back))
                val changed = requireNotNull(saved(target) { it?.text == long })
                assertEquals(filename, changed.fileName)
                assertEquals(body, File(requireNotNull(changed.file)).readText())
                visibleDialog(name).performClick()
                visible(hasSetTextAction()).assertTextContains(long)
                activity.recreate()
                visible(hasSetTextAction()).assertTextContains(long)
                click(hasText(filename) and hasClickAction())
                click(icon(R.string.d_back))
                val textOnly = requireNotNull(saved(target) { it != null && it.file == null })
                assertEquals(long, textOnly.text)
                visibleDialog(name).performClick()
                visible(hasSetTextAction()).performTextClearance()
                click(icon(R.string.d_back))
                assertNull(saved(target) { it == null })
            } finally {
                file.delete()
                runBlocking {
                    val current = store.client.getFullChatById(target)
                    check(current.name == name && current.contactIds.orEmpty().none { it > 9 })
                    store.client.command("delete_chat", account, target.chatId)
                }
            }
        }
}
