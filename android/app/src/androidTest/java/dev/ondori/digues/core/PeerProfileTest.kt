package dev.ondori.digues.core

import android.content.ClipData
import android.content.ContentValues
import android.content.Intent
import android.os.Build
import android.provider.MediaStore
import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.runtime.snapshots.ObserverHandle
import org.junit.Before
import org.junit.After
import dev.ondori.digues.*
import dev.ondori.digues.domain.*
import dev.ondori.digues.media.*
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import kotlin.math.*
import kotlinx.coroutines.flow.*
import org.junit.Assume.assumeTrue

/** Explicit opt-in only. This suite provisions an empty emulator and writes to its paired test peer. */
class PeerProfileTest {
    private lateinit var observer: ObserverHandle

    @Before fun flushSnapshotsWithoutAnActivity() {
        val handler = Handler(Looper.getMainLooper())
        observer = Snapshot.registerGlobalWriteObserver { handler.post { Snapshot.sendApplyNotifications() } }
    }

    @After fun detach() { observer.dispose() }

    private suspend fun store(): AppStore {
        val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as DiguesApplication
        val store = app.store
        store.awaitStarted()
        check(store.started && !store.options.offline)
        return store
    }

    @Test fun inspectStorageAndTranscode() = runBlocking {
        assumeTrue(InstrumentationRegistry.getArguments().getString("diguesPeerStorage") == "true")
        withTimeout(120_000L) {
            val chat = withContext(Dispatchers.Main) { paired() }
            val store = chat.store
            val files = chat.client.storageUsage(chat.account, store.cacheSize())
            val stored = files.review(null, chat.key.chatId)
            assertTrue(stored.size >= 7)
            assertTrue(files.chats.any { it.first.id == chat.key.chatId && it.second > 0 })
            assertTrue(files.sizes.getValue(StorageKind.Media) > 0)
            assertTrue(files.sizes.getValue(StorageKind.Audio) > 0)
            assertTrue(files.sizes.getValue(StorageKind.Files) > 0)
            val chosen = stored.first { it.file.type == "Video" }
            val original = File(chosen.file.path)
            val upload = LibraryItem.privateFile(original, "video/mp4")
            val cfg = store.options
            val app = store.app
            for (quality in listOf("standard", "high", "original")) {
                val exported = app.prepareMedia(chat.account, upload, cfg.copy(compression = quality), false)
                val path = requireNotNull(exported.file)
                assertEquals(quality == "original", original.path == path)
                try {
                    val result = requireNotNull(MediaCache.describe(chat.account, path, "Video"))
                    assertEquals(MediaSize(640, 360), result.size)
                    assertTrue(result.durationMs in 4900..5200)
                    assertTrue(result.bytes > 0)
                    assertNotNull(MediaCache.thumbnail(result, 120))
                } finally {
                    app.discardAttachment(chat.account, path)
                }
            }
            val draft = app.outgoing(chat.account, "jpg")
            try {
                original.inputStream().use { input -> draft.outputStream().use { input.copyTo(it) } }
                store.clearCaches()
                assertEquals(original.length(), draft.length())
                assertTrue(original.length() > 0L)
                val updated = chat.client.storageUsage(chat.account, store.cacheSize())
                assertEquals(files.deletionIds(listOf(chosen), chat.key.chatId), updated.deletionIds(listOf(chosen), chat.key.chatId))
            } finally { app.discardAttachment(chat.account, draft.path) }
        }
        Unit
    }

    @Test fun provisionEmptyEmulator() = runBlocking {
        assumeTrue(InstrumentationRegistry.getArguments().getString("diguesPeerSetup") == "true")
        withTimeout(120_000) {
            withContext(Dispatchers.Main) {
                val store = store()
                check(store.accountId == null && store.client.getAllAccountIds().isEmpty())
                store.update { it.copy(notificationSound = false) }
                store.create("Ada Digues", "nine.testrun.org")
                check(store.profile?.name == "Ada Digues")
                withContext(Dispatchers.IO) { check(File(store.app.filesDir, "invite.txt").length() > 0) }
            }
        }
    }

    private suspend fun paired(): ChatController {
        val store = store()
        val id = requireNotNull(store.accountId)
        check(store.profile?.name == "Ada Digues" && store.profiles.size == 1)
        val chat = snapshotFlow { store.dialogs?.all?.singleOrNull { it.name == "Test Peer" && it.isEncrypted } }
            .filterNotNull().first()
        val key = ChatKey(id, chat.id)
        val c = ChatController(store, key, null)
        check(c.client.getDraft(key) == null)
        return c
    }

    private suspend fun ChatController.history() = client.getMessages(account, client.getMessageIds(key)).values
        .mapNotNull { (it as? MessageResult.Message)?.message }

    private suspend fun ChatController.delivered(id: Long) {
        val result = store.events.filter { it.affects(key) }.map { Unit }.onStart { emit(Unit) }.conflate()
            .map { client.getMessage(message(id)) }.first { it.state >= 24 }
        check(result.state >= 26)
    }

    private suspend fun restoredCopy(c: ChatController, block: suspend (CoreClient, Long) -> Unit) {
        val folder = File(c.store.app.cacheDir, "restore-test-" + UUID.randomUUID())
        val transport = withContext(Dispatchers.IO) { NativeTransport(folder) }
        try {
            RPCClient(transport).use { other ->
                val account = other.addAccount()
                block(other, account)
                assertTrue(other.isConfigured(account))
                val original = c.client.getContact(c.account, 1)
                val restored = other.getContact(account, 1)
                check(original.address == restored.address)
                val chat = other.loadDialogs(account).all.single { it.isEncrypted && it.name == "Test Peer" }
                val key = ChatKey(account, chat.id)
                val rich = other.rpc<List<Long>>("search_messages", account, "Girona", key.chatId)
                assertTrue(rich.isNotEmpty())
                assertTrue(other.getMessageIds(key).size >= 15)
                other.removeAccount(account)
            }
        } finally {
            withContext(NonCancellable + Dispatchers.IO) { folder.deleteRecursively() }
        }
    }

    @Test fun backupRoundTrip() = runBlocking {
        assumeTrue(InstrumentationRegistry.getArguments().getString("diguesPeerBackup") == "true")
        withTimeout(120_000L) {
            withContext(Dispatchers.Main) {
                val c = paired()
                val address = c.client.getContact(c.account, 1).address
                val key = c.store.secrets.backupKey(address)
                check(key == c.store.secrets.backupKey(address, RecoveryKey.generate()))
                check(RecoveryKey.parse(key) == key)
                c.client.exportLocked(c.account, c.store.app.cacheDir, key) { file ->
                    restoredCopy(c) { other, account ->
                        val invalid = runCatching { other.command("import_backup", account, file.path, RecoveryKey.generate()) }
                        assertTrue(invalid.isFailure)
                        assertFalse(other.isConfigured(account))
                        other.command("import_backup", account, file.path, key)
                    }
                }
            }
        }
    }

    @Test fun cancellingEitherBeforeOrAfterTheQrReleasesTheProfileAndAllowsANewTransfer() = runBlocking {
        assumeTrue(InstrumentationRegistry.getArguments().getString("diguesCancelTransfer") == "true")
        withTimeout(60_000L) {
            withContext(Dispatchers.Main) {
                val c = paired()
                val store = c.store
                val before = c.client.getConfig(c.account, "backup_transfer_timestamp")
                for (waitForCode in listOf(false, true, true)) {
                    val transfer = DeviceTransfer(store, c.account)
                    store.transfer = transfer
                    transfer.start()
                    try {
                        assertTrue(store.changing)
                        if (waitForCode) {
                            val codeReady = snapshotFlow { transfer.code != null || transfer.failure != null }.first { it }
                            assertTrue(codeReady)
                            assertNull(transfer.failure)
                            check(!transfer.code.isNullOrBlank())
                        }
                    } finally {
                        transfer.close()
                        transfer.close()
                    }
                    snapshotFlow { !store.changing && store.transfer == null }.first { it }
                    assertNull(transfer.code)
                    assertFalse(transfer.finished)
                    check(before == c.client.getConfig(c.account, "backup_transfer_timestamp"))
                    assertEquals(c.account, store.accountId)
                }
            }
        }
    }

    @Test fun linkSecondDevice() = runBlocking {
        assumeTrue(InstrumentationRegistry.getArguments().getString("diguesPeerTransfer") == "true")
        withTimeout(120_000L) {
            withContext(Dispatchers.Main) {
                val c = paired()
                val transfer = DeviceTransfer(c.store, c.account)
                c.store.transfer = transfer
                transfer.start()
                try {
                    val code = snapshotFlow { transfer.code to transfer.failure }
                        .first { it.first != null || it.second != null }.first
                    check(!code.isNullOrEmpty())
                    restoredCopy(c) { other, account ->
                        assertEquals("backup2", other.checkQr(account, code).kind)
                        other.getBackup(account, code)
                    }
                    val result = snapshotFlow { transfer.finished to transfer.failure }.first { it.first || it.second != null }
                    assertTrue(result.first)
                    assertNull(result.second)
                } finally { transfer.close() }
            }
        }
    }

    @Test fun shareFromPhotoLibrary() = runBlocking {
        assumeTrue(InstrumentationRegistry.getArguments().getString("diguesPeerShare") == "true" && Build.VERSION.SDK_INT >= 29)
        withTimeout(120_000L) {
            withContext(Dispatchers.Main) {
                val c = paired()
                val app = c.store.app
                val caption = "Dues fotos de la passejada"
                val history = c.history()
                check(history.none { it.isOutgoing && it.text == caption })
                val media = history.filter { it.viewType == "Image" && !it.isOutgoing && it.file != null }.take(2)
                check(media.size == 2)
                val shares = withContext(Dispatchers.IO) {
                    val resolver = app.contentResolver
                    media.mapIndexed { i, photo ->
                        val values = ContentValues().apply {
                            put(MediaStore.MediaColumns.DISPLAY_NAME, "Girona-${photo.id}-$i.jpg")
                            put(MediaStore.MediaColumns.MIME_TYPE, "image/jpeg")
                            put(MediaStore.MediaColumns.RELATIVE_PATH, "Pictures/Digues")
                            put(MediaStore.MediaColumns.IS_PENDING, 1)
                        }
                        val uri = requireNotNull(resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values))
                        try {
                            requireNotNull(resolver.openOutputStream(uri)).use { output ->
                                File(requireNotNull(photo.file)).inputStream().use { it.copyTo(output) }
                            }
                            values.clear()
                            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                            check(resolver.update(uri, values, null, null) == 1)
                            app.grantUriPermission(app.packageName, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            uri
                        } catch (e: Exception) {
                            resolver.delete(uri, null, null)
                            throw e
                        }
                    }
                }
                val intent = Intent(Intent.ACTION_SEND_MULTIPLE).setType("image/jpeg")
                    .putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList(shares))
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                intent.clipData = ClipData.newRawUri("Girona", shares.first()).apply { addItem(ClipData.Item(shares.last())) }
                val model = InboundShare(c.store, c.account, intent)
                try {
                    model.load()
                    snapshotFlow { model.loading }.first { !it }
                    assertNull(model.failure)
                    assertEquals(2, model.files.size)
                    assertTrue(c.client.shareDestinations(c.account, "Test Peer").any { it.id == c.chat })
                    model.toggle(c.key)
                    model.caption = caption
                    model.send()
                    snapshotFlow { model.sending }.first { !it }
                    assertNull(model.failure)
                    assertTrue(model.completed)
                    val added = c.history().filter { it.isOutgoing && it.viewType == "Image" && it.id !in history.map { m -> m.id } }
                        .sortedBy { it.id }
                    assertEquals(2, added.size)
                    assertTrue(added.first().text.isEmpty())
                    assertEquals(caption, added.last().text)
                    for (photo in added) c.delivered(photo.id)
                } finally {
                    model.close()
                    for (uri in shares) app.revokeUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
            }
        }
    }

    @Test fun replyToPeer() = runBlocking {
        assumeTrue(InstrumentationRegistry.getArguments().getString("diguesPeerReply") == "true")
        withTimeout(120_000) {
            withContext(Dispatchers.Main) {
                val c = paired()
                val welcome = c.history().single { it.text == "Hola, Ada! 👋 Com va el viatge?" && !it.isOutgoing }
                check(c.history().none { it.isOutgoing && it.text.contains("Acabo d’arribar") })
                c.react(welcome, "👍")
                c.quote(welcome)
                c.setText("Molt bé! Acabo d’arribar a Girona 🚆")
                c.submit()
                snapshotFlow { c.sending }.first { !it }
                c.delivered(requireNotNull(c.lastSent))
                c.client.command("wait_for_all_work_done", c.account)
            }
        }
    }

    @Test fun sendPhotoVoiceEditForwardAndLocation() = runBlocking {
        assumeTrue(InstrumentationRegistry.getArguments().getString("diguesPeerSend") == "true")
        withTimeout(180_000) {
            withContext(Dispatchers.Main) {
                val c = paired()
                val history = c.history()
                val picture = history.first { it.text == "El camí cap al riu" && !it.isOutgoing && it.viewType == "Image" }
                val rich = history.first { !it.isOutgoing && "Girona, dissabte" in it.text }
                val reply = history.first { it.isOutgoing && "Acabo d’arribar" in it.text }
                check(history.any { it.quote?.messageId == reply.id && !it.isOutgoing })
                check(history.none { it.isOutgoing && it.hasLocation })
                val edit = c.sendContent(MessageData(text = "Sortim a les sis"))
                c.delivered(edit)
                c.edit(c.client.getMessage(c.message(edit)))
                c.setText("Sortim a les set")
                c.submit()
                snapshotFlow { c.sending }.first { !it }
                val edited = c.client.getMessage(c.message(edit))
                assertTrue(edited.isEdited && edited.text == "Sortim a les set")
                c.react(rich, "❤️")
                c.client.forwardMessages(c.key, listOf(rich.id))
                val photo = PhotoRenderer.export(c.store.app, c.account, requireNotNull(picture.file),
                    PhotoEdit(contrast = 1.1f, crop = Crop(.12f, .05f, .92f, .95f)), emptyMap())
                try {
                    c.delivered(c.sendContent(MessageData("Una altra vista del riu", "Image", photo.owned, "Girona.jpg")))
                } finally {
                    withContext(Dispatchers.IO) { File(requireNotNull(photo.owned)).delete() }
                }
                val tone = withContext(Dispatchers.IO) {
                    val dir = c.store.app.cacheDir
                    val hz = 48000
                    val data = ByteBuffer.allocate(4 * hz).order(ByteOrder.LITTLE_ENDIAN).apply {
                        repeat(hz * 2) { frame -> putShort((sin(frame * 2 * PI * 440.0 / hz) * 9500).toInt().toShort()) }
                    }
                    val wav = File(dir, "note-" + UUID.randomUUID() + ".wav")
                    val encoded = File(dir, "note-" + UUID.randomUUID() + ".m4a")
                    try {
                        wav.writeBytes(waveHeader(hz, data.capacity()) + data.array())
                        encodeVoice(wav, encoded, VoiceTrim(2000, 100, 1900), hz)
                        encoded
                    } finally { wav.delete() }
                }
                try { c.delivered(c.sendVoice(tone.path)) } finally { withContext(Dispatchers.IO) { tone.delete() } }
                val place = Geo(41.98249, 2.82349)
                val where = c.sendContent(place.data())
                c.delivered(where)
                val stored = c.client.getLocations(c.account, c.chat).single { it.msgId == where }
                assertTrue(stored.geo.distance(place) < 10)
                c.client.command("wait_for_all_work_done", c.account)
                check(c.store.error == null)
            }
        }
    }
}
