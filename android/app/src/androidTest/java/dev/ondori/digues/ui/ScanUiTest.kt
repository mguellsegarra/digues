package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.Manifest
import android.content.Intent
import android.graphics.Bitmap
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.inspectLink
import java.io.File

internal class ScanUiTest : DualProfileFlow() {
    private val photo get() = text(R.string.d_choose_qr_screenshot) and hasClickAction()
    private val gallery get() = icon(R.string.d_choose_qr_screenshot)
    private val torch get() = icon(R.string.d_flashlight)

    @Test fun directAndCameraPickersReadAnotherProfilesQrButWaitForConfirmation() =
        launch("diguesScan", listOf(Manifest.permission.CAMERA)) {
            dual()
            val id = active(first)
            val other = store.profiles.single { it.id != id }
            val invite = runBlocking { store.client.getChatSecurejoinQrCode(other.id) }
            val label = runBlocking { store.client.inspectLink(id, invite) }.label
            val before = runBlocking { store.client.getChatlistEntries(id, null).toSet() }
            val root = File(app.cacheDir, "shared").also { it.mkdirs() }
            val document = File.createTempFile("scan-", ".png", root)
            val formats = runBlocking { renderInvites(app, invite, 630) }
            fun scan(matcher: SemanticsMatcher) {
                choose(Intent.ACTION_GET_CONTENT, document) { click(matcher) }
            }
            fun checkPrompt() {
                visible(hasText(app.getString(R.string.d_chat_with_arg, label)))
                visible(text(R.string.d_start_chat))
                click(text(R.string.d_cancel))
                visible(photo)
                assertEquals(id, store.accountId)
                assertEquals(before, runBlocking { store.client.getChatlistEntries(id, null).toSet() })
            }
            try {
                click(text(R.string.d_contacts) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))
                click(text(R.string.d_new_contact) and hasClickAction())
                document.writeBytes(byteArrayOf(1, 2, 3))
                scan(photo)
                visible(text(R.string.d_no_qr_code_found_in_that_image))
                click(text(R.string.d_ok))
                fun write(code: InviteCode) = document.outputStream().use {
                    check(requireNotNull(code.image).compress(Bitmap.CompressFormat.PNG, 100, it))
                }
                write(formats.digues)
                scan(photo)
                checkPrompt()
                click(text(R.string.d_scan_qr_code) and hasClickAction())
                visible(gallery)
                visible(torch).assertIsOff()
                click(torch)
                visible(torch).assertIsOn()
                click(torch)
                visible(torch).assertIsOff()
                write(formats.standard)
                scan(gallery)
                checkPrompt()
                click(icon(R.string.d_back))
                click(text(R.string.d_chats) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))
                click(icon(R.string.d_switch_profile))
                click(text(R.string.d_add_profile))
                click(text(R.string.d_get_started))
                click(text(R.string.d_use_invite_code) and hasClickAction())
                scan(photo)
                ui.waitUntil(7_000) {
                    ui.onNode(hasSetTextAction()).fetchSemanticsNode().config[SemanticsProperties.EditableText].text == invite
                }
                visible(text(R.string.d_create_profile) and hasClickAction()).assertIsEnabled()
                click(icon(R.string.d_back))
                click(icon(R.string.d_back))
                click(icon(R.string.d_back))
                visible(icon(R.string.d_new_message))
                dual()
                assertEquals(id, active(first))
            } finally { document.delete() }
        }
}
