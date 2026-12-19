package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.content.Intent
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import java.io.File
import kotlinx.coroutines.flow.first

internal class PeerEditorUiTest : DeviceFlow() {
    private val name get() = icon(R.string.d_name) and hasSetTextAction()
    private val description get() = icon(R.string.d_description) and hasSetTextAction()
    private val done get() = icon(R.string.d_done)
    private fun row(name: String) = hasText(name) and hasClickAction()

    @Test fun cancelSaveAndRemoveMetadataFromAnEmptyGroup() = exercise(false, "diguesEditGroup")
    @Test fun cancelSaveAndRemoveMetadataFromAnUnpublishedChannel() = exercise(true, "diguesEditChannel")

    private fun exercise(channel: Boolean, option: String) = launch(option) {
        val account = requireNotNull(store.accountId)
        check(store.profile?.name == "Ada Digues" && store.profiles.all { it.address.endsWith("@nine.testrun.org") })
        val suffix = System.nanoTime().toString().takeLast(6)
        val original = "Andanes " + suffix
        val updated = "Vies verdes " + suffix
        val body = "Girona, Olot i Ripoll\nSortides de cap de setmana"
        val photo = File.createTempFile("avatar-", ".png", File(app.cacheDir, "shared").also { it.mkdirs() })
        app.resources.openRawResource(R.drawable.minai).use { input -> photo.outputStream().use { input.copyTo(it) } }
        val key = runBlocking {
            val id = if (channel) store.client.rpc<Long>("create_broadcast", account, original)
                else store.client.rpc<Long>("create_group_chat", account, original, true)
            ChatKey(account, id)
        }
        fun info() = runBlocking { store.client.getFullChatById(key) }
        fun details() = runBlocking { store.client.rpc<String>("get_chat_description", account, key.chatId) }
        fun edit() {
            click(icon(R.string.d_edit))
            visible(text(if (channel) R.string.d_edit_channel else R.string.d_edit_group))
            visible(done).assertIsNotEnabled()
        }
        val saved = info()
        fun verify() {
            val current = info()
            check(current.name == original || current.name == updated)
            check(current.contactIds.orEmpty().none { it > 9 })
        }
        try {
            verify()
            assertNull(saved.profileImage)
            assertEquals("", details())
            store.refresh()
            runBlocking {
                withTimeout(12_000) {
                    snapshotFlow { store.dialogs?.byId?.get(key.chatId) }.first { it?.name == original }
                }
            }
            visibleDialog(original).performClick()
            visible(icon(R.string.d_attach))
            click(row(original))
            edit()
            visible(name).assertTextContains(original)
            visible(description).performTextReplacement(body)
            visible(name).performTextReplacement("   ")
            visible(done).assertIsNotEnabled()
            visible(name).performTextReplacement(updated)
            choose(Intent.ACTION_GET_CONTENT, photo) { click(icon(R.string.d_set_photo)) }
            visible(icon(R.string.d_change_photo))
            click(icon(R.string.d_cancel))
            visible(icon(R.string.d_edit))
            assertEquals(original, info().name)
            assertNull(info().profileImage)
            assertEquals("", details())
            edit()
            visible(name).performTextReplacement("  " + updated + "  ")
            visible(description).performTextReplacement("  " + body + "  ")
            choose(Intent.ACTION_GET_CONTENT, photo) { click(icon(R.string.d_set_photo)) }
            visible(icon(R.string.d_change_photo))
            click(done)
            visible(row(body))
            assertEquals(updated, info().name)
            assertEquals(body, details())
            val avatar = requireNotNull(info().profileImage)
            assertTrue(File(avatar).length() > 0)
            visible(row(body)).performTouchInput { longClick() }
            click(text(R.string.d_edit_description))
            visible(name).assertTextContains(updated)
            visible(description).assertTextContains(body).performTextClearance()
            ui.onNode(text(R.string.d_remove_photo)).performScrollTo().performClick()
            click(text(R.string.d_remove))
            visible(icon(R.string.d_set_photo))
            click(done)
            visible(icon(R.string.d_edit))
            assertNull(info().profileImage)
            assertEquals("", details())
            assertEquals(updated, info().name)
            assertEquals(account, store.accountId)
        } finally {
            photo.delete()
            verify()
            runBlocking {
                store.client.command("delete_chat", account, key.chatId)
                store.refresh()
            }
        }
    }
}
