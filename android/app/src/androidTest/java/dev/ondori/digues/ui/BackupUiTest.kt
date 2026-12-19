package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.app.KeyguardManager
import android.content.ClipboardManager
import android.content.Intent
import android.os.Build
import android.view.WindowManager
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.RecoveryKey
import dev.ondori.digues.domain.DeepLink
import com.google.zxing.RGBLuminanceSource
import dev.ondori.digues.R
import java.io.File
import java.nio.file.Files
import kotlinx.coroutines.flow.*

internal class BackupUiTest : DualProfileFlow() {
    private val openSettings get() = text(R.string.d_settings) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)
    private val restore get() = text(R.string.d_restore) and hasClickAction()

    private fun begin(): Long {
        dual()
        val account = active(first)
        click(openSettings)
        click(text(R.string.d_backup) and hasClickAction())
        visible(text(R.string.d_show_recovery_key))
        return account
    }

    private fun secure(activity: ActivityScenario<MainActivity>, expected: Boolean) {
        ui.waitForIdle()
        activity.onActivity {
            val flags = it.window.attributes.flags
            assertEquals(expected, flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
        }
    }

    @Test fun hideKeyOnStopAndPreserveLinkAcrossRecreation() = launch("diguesRecovery") { activity ->
        check(!app.getSystemService(KeyguardManager::class.java).isDeviceSecure)
        val account = begin()
        val hide = store.options.hideInRecents
        secure(activity, hide)
        val clipboard = app.getSystemService(ClipboardManager::class.java)
        try {
            click(text(R.string.d_show_recovery_key))
            visible(text(R.string.d_hide_recovery_key))
            secure(activity, true)
            click(text(R.string.d_copy))
            visible(text(R.string.d_copied))
            val code = clipboard.primaryClip?.getItemAt(0)?.text?.toString()
            check(code != null && RecoveryKey.parse(code) == code)
            check(code == runBlocking { store.secrets.backupKey(requireNotNull(store.profile).address) })
            check(clipboard.primaryClipDescription?.extras?.getBoolean("android.content.extra.IS_SENSITIVE") == true)
            activity.moveToState(Lifecycle.State.CREATED).moveToState(Lifecycle.State.RESUMED)
            visible(text(R.string.d_show_recovery_key))
            secure(activity, hide)
            click(icon(R.string.d_back))
            click(text(R.string.d_link_a_device) and hasClickAction())
            visible(text(R.string.d_copy_code))
            secure(activity, true)
            val transfer = requireNotNull(store.transfer)
            check(transfer.account == account && !transfer.code.isNullOrBlank())
            activity.recreate()
            visible(text(R.string.d_copy_code))
            secure(activity, true)
            assertSame(transfer, store.transfer)
            click(icon(R.string.d_back))
            visible(text(R.string.d_link_a_device) and hasClickAction())
            runBlocking { withTimeout(20_000L) { snapshotFlow { store.transfer == null && !store.changing }.first { it } } }
            check(!transfer.active && transfer.code == null)
            secure(activity, hide)
        } finally {
            if (Build.VERSION.SDK_INT >= 28) clipboard.clearPrimaryClip()
        }
        check(active(first) == account)
    }

    private fun accounts() = runBlocking { store.client.getAllAccountIds().toSet() }

    private fun temporaryCopies() = app.cacheDir.listFiles().orEmpty().filter {
        it.name.startsWith("picked-") || it.name.startsWith("backup-")
    }.mapTo(mutableSetOf()) { it.name }

    @Test fun saveRetryAndRestoreFromAnAlreadyClosedProvider() = launch("diguesSaveRestore") { activity ->
        val originalId = begin()
        val original = requireNotNull(store.profile)
        val ids = accounts()
        val snapshots = temporaryCopies()
        val old = store.options
        val group = testGroup(originalId)
        val expected = runBlocking { store.client.getMessageIds(group) }
        check(expected.isNotEmpty())
        val folder = File(app.cacheDir, "shared").also { it.mkdirs() }
        val document = Files.createTempFile(folder.toPath(), "archive-", ".tar").toFile()
        var restored: Long? = null
        try {
            ui.runOnIdle { store.update { it.copy(offline = true) } }
            choose(Intent.ACTION_CREATE_DOCUMENT, document) { click(text(R.string.d_save_backup)) }
            visible(text(R.string.d_backup_saved), 90_000)
            check(document.length() > 0L)
            check(store.options.profile(originalId).lastBackup != old.profile(originalId).lastBackup)
            assertEquals(snapshots, temporaryCopies())
            val correct = runBlocking { store.secrets.backupKey(original.address) }
            val keyField = hasSetTextAction() and isDialogDescendant()
            val retry = restore and isDialogDescendant()
            choose(Intent.ACTION_OPEN_DOCUMENT, document) { click(restore) }
            visible(text(R.string.d_enter_the_recovery_key_or_passphrase_for_this_backup), 90_000)
            secure(activity, true)
            assertEquals(ids, accounts())
            assertEquals(originalId, active(first))
            check((temporaryCopies() - snapshots).size == 1)
            check(document.delete())
            visible(retry).assertIsNotEnabled()
            visible(keyField).performTextReplacement(RecoveryKey.generate())
            click(retry)
            visible(text(R.string.d_wrong_recovery_key_check_it_and_try_again), 90_000)
            visible(retry).assertIsNotEnabled()
            assertEquals(ids, accounts())
            assertEquals(originalId, active(first))
            activity.recreate()
            visible(text(R.string.d_wrong_recovery_key_check_it_and_try_again))
            secure(activity, true)
            visible(keyField).performTextReplacement(correct.lowercase().replace('-', ' '))
            click(retry)
            val id = runBlocking {
                withTimeout(90_000L) {
                    snapshotFlow { store.importing == null && !store.changing }.first { it }
                    check(store.error == null)
                    requireNotNull(store.accountId)
                }
            }
            check(id !in ids && store.profile?.address == original.address)
            restored = id
            assertEquals(ids + id, accounts())
            assertEquals(expected, runBlocking { store.client.getMessageIds(ChatKey(id, group.chatId)) })
            assertEquals(snapshots, temporaryCopies())
            secure(activity, old.hideInRecents)
        } finally {
            document.delete()
            runBlocking(Dispatchers.Main) {
                val id = restored
                if (id != null && store.accountId == id && id !in ids && store.profile?.address == original.address)
                    store.removeProfile(id, onRelay = false)
                if (store.accountId != originalId && store.profiles.any { it.id == originalId }) store.switchTo(originalId)
                store.update { it.copy(offline = old.offline) }
            }
        }
        assertEquals(ids, accounts())
        assertEquals(originalId, active(first))
    }
    private fun isDialogDescendant() = hasAnyAncestor(isDialog())


    @Test fun cancelOnWelcomeThenUseALegacyArchiveWithNoPassphrase() = launch("diguesLegacyBackup") { activity ->
        dual()
        val account = active(first)
        val address = requireNotNull(store.profile).address
        val ids = accounts()
        val snapshots = temporaryCopies()
        val old = store.options
        val folder = File(app.cacheDir, "shared").also { it.mkdirs() }
        val source = Files.createTempDirectory(folder.toPath(), "restoring-").toFile()
        fun chooseBackup(archive: File) {
            choose(Intent.ACTION_OPEN_DOCUMENT, archive) { click(text(R.string.d_or_restore_from_a_backup)) }
        }
        try {
            ui.runOnIdle { store.update { it.copy(offline = true) } }
            click(icon(R.string.d_switch_profile))
            click(text(R.string.d_add_profile))
            click(text(R.string.d_i_already_have_a_profile))
            val title = text(R.string.d_welcome_back)
            visible(title)
            runBlocking {
                store.client.exportLocked(account, app.cacheDir, RecoveryKey.generate()) { file ->
                    file.copyTo(File(source, "protected.tar"))
                }
            }
            val encrypted = File(source, "protected.tar")
            chooseBackup(encrypted)
            visible(text(R.string.d_enter_the_recovery_key_or_passphrase_for_this_backup), 90_000)
            click(text(R.string.d_cancel) and isDialogDescendant())
            ui.waitUntil(7_000) { store.importing == null }
            secure(activity, old.hideInRecents)
            visible(title)
            assertEquals(snapshots, temporaryCopies())
            assertEquals(ids, accounts())
            check(encrypted.delete())
            runBlocking { store.client.command("export_backup", account, source.path, null) }
            val plain = source.listFiles().orEmpty().single { it.extension == "tar" }
            chooseBackup(plain)
            runBlocking { withTimeout(90_000L) {
                snapshotFlow { store.importing == null || store.importing?.phase == BackupImport.Phase.Key }.first { it }
            } }
            check(store.importing == null && store.error == null)
            val added = requireNotNull(store.accountId)
            check(added !in ids && store.profile?.address == address)
            visible(icon(R.string.d_new_message))
            visibleDialog("Girona en tren")
            assertEquals(ids + added, accounts())
            assertEquals(snapshots, temporaryCopies())
        } finally {
            source.deleteRecursively()
            runBlocking(Dispatchers.Main) {
                store.importing?.cancel()
                snapshotFlow { store.importing == null }.first { it }
                val id = store.accountId
                if (id != null && id !in ids && store.profile?.address == address)
                    store.removeProfile(id, onRelay = false)
                if (store.accountId != account && store.profiles.any { it.id == account }) store.switchTo(account)
                store.update { it.copy(offline = old.offline) }
            }
        }
        assertEquals(ids, accounts())
        assertEquals(account, active(first))
    }

    @Test fun welcomeKeepsTheSavedBackupAndOffersTheActiveProfile() = launch("diguesFirstBackup") { activity ->
        dual()
        val account = active(first)
        val other = store.profiles.single { it.id != account }.id
        val old = store.options.profile(account).lastBackup
        val originalFiles = temporaryCopies()
        val folder = File(app.cacheDir, "shared").also { it.mkdirs() }
        val document = Files.createTempFile(folder.toPath(), "welcome-", ".tar").toFile()
        fun step(n: Int) = hasContentDescription(app.getString(R.string.d_step_count_of_4, n))
        try {
            ui.runOnIdle { store.welcome = WelcomeSession(account) }
            visible(step(3))
            visible(text(R.string.android_welcome_backup))
            visible(text(R.string.d_show_recovery_key))
            ui.onNode(icon(R.string.d_new_message)).assertDoesNotExist()
            choose(Intent.ACTION_CREATE_DOCUMENT, document) { click(text(R.string.d_save_backup)) }
            visible(text(R.string.d_backup_saved), 90_000)
            check(document.length() > 0L)
            check(store.options.profile(account).lastBackup != old)
            assertEquals(originalFiles, temporaryCopies())
            activity.recreate()
            visible(text(R.string.d_backup_saved))
            click(text(R.string.d_continue))
            visible(step(4))
            visible(text(R.string.d_your_profile_is_ready))
            fun invite(): String {
                val image = visible(icon(R.string.d_qr_code)).captureToImage()
                val pixels = IntArray(image.width * image.height)
                image.readPixels(pixels)
                val decoded = requireNotNull(readQr(RGBLuminanceSource(image.width, image.height, pixels)))
                val link = DeepLink.parse(decoded) as DeepLink.Qr
                check(DeepLink.shareable(link.code) == decoded)
                return link.code
            }
            val code = invite()
            visible(text(R.string.d_share_my_link)).assertIsEnabled()
            runBlocking {
                assertEquals("withdrawVerifyContact", store.client.checkQr(account, code).kind)
                assertEquals("askVerifyContact", store.client.checkQr(other, code).kind)
            }
            activity.recreate()
            visible(step(4))
            check(code == invite())
            click(text(R.string.d_not_now))
            visible(icon(R.string.d_new_message))
            assertNull(store.welcome)
            assertNull(store.error)
            assertEquals(account, active(first))
        } finally {
            check(document.delete() || !document.exists())
            ui.runOnIdle { store.updateProfile(account) { it.copy(lastBackup = old) } }
        }
    }

    @Test fun receiveSecondDeviceFromTheWelcomeScreen() = launch("diguesReceiveLink") { activity ->
        dual()
        val account = active(first)
        val ids = accounts()
        val old = store.options
        val directory = Files.createTempDirectory(app.cacheDir.toPath(), "device-source-").toFile()
        val address = "device-${System.nanoTime()}@example.invalid"
        val title = "Passeig vora el Ter"
        val document = File(directory, "Passeig.txt").apply { writeText("Des del pont fins a la Devesa 🐾") }
        try {
            ui.runOnIdle { store.update { it.copy(offline = true) } }
            click(icon(R.string.d_switch_profile))
            click(text(R.string.d_add_profile))
            click(text(R.string.d_i_already_have_a_profile))
            val field = visible(hasSetTextAction())
            runBlocking {
                RPCClient(NativeTransport(File(directory, "source"))).use { source ->
                    val id = source.addAccount()
                    source.command("add_pseudo_transport", id, address)
                    source.setConfig(id, "displayname", "Júlia")
                    check(source.isConfigured(id))
                    val saved = ChatKey(id, source.rpc("create_chat_by_contact_id", id, 1))
                    val message = source.sendMsg(saved, MessageData(text = title, viewtype = "File", file = document.path))
                    val provider = async(Dispatchers.IO) { source.command("provide_backup", id) }
                    try {
                        withTimeout(120_000L) {
                            val code = source.rpc<String>("get_backup_qr", id)
                            check(code.startsWith("DCBACKUP", true))
                            field.performTextReplacement(code)
                            secure(activity, true)
                            click(text(R.string.d_link_this_device))
                            snapshotFlow { store.changing to store.accountId }.first {
                                !it.first && (it.second !in ids || store.error != null)
                            }
                            check(store.error == null)
                            provider.await()
                        }
                    } finally {
                        if (provider.isActive) source.command("stop_ongoing_process", id)
                    }
                    val copy = requireNotNull(store.accountId)
                    check(copy !in ids && store.profile?.address == address && store.profile?.name == "Júlia")
                    assertEquals(ids + copy, store.client.getAllAccountIds().toSet())
                    val attachment = store.client.getMessage(MessageKey(copy, message))
                    assertEquals(title, attachment.text)
                    val path = File(requireNotNull(attachment.file))
                    check(!path.canonicalFile.toPath().startsWith(directory.canonicalFile.toPath()))
                    assertTrue(document.readBytes().contentEquals(path.readBytes()))
                    visible(icon(R.string.d_new_message))
                    visible(hasText(title, substring = true))
                    secure(activity, old.hideInRecents)
                }
            }
        } finally {
            directory.deleteRecursively()
            runBlocking(Dispatchers.Main) {
                val id = store.accountId
                if (id != null && id !in ids && store.profile?.address == address)
                    store.removeProfile(id, onRelay = false)
                if (store.accountId != account && store.profiles.any { it.id == account }) store.switchTo(account)
                store.update { it.copy(offline = old.offline) }
            }
        }
        assertEquals(ids, accounts())
        assertEquals(account, active(first))
    }
}
