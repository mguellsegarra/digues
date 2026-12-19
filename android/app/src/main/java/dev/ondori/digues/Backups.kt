package dev.ondori.digues

import android.content.ClipData
import android.content.ClipboardManager
import android.net.Uri
import android.os.Build
import android.os.PersistableBundle
import android.os.SystemClock
import androidx.compose.runtime.*
import dev.ondori.digues.core.*
import dev.ondori.digues.media.saveFile
import java.io.File
import java.nio.file.Files
import java.util.UUID
import kotlinx.coroutines.*

internal class SecretClipboard(private val store: AppStore) {
    private var current: String? = null
    private var until = 0L
    private var timer: Job? = null
    private val clipboard get() = requireNotNull(store.app.getSystemService(ClipboardManager::class.java))

    fun copy(value: String) {
        val token = UUID.randomUUID().toString()
        val clip = ClipData.newPlainText(null, value)
        clip.description.extras = PersistableBundle().apply {
            putBoolean("android.content.extra.IS_SENSITIVE", true)
            putString("dev.ondori.digues.clip", token)
        }
        clipboard.setPrimaryClip(clip)
        current = token
        until = SystemClock.elapsedRealtime() + 120_000L
        timer?.cancel()
        timer = store.scope.launch { delay(120_000L); expire() }
    }

    fun expire() {
        val token = current ?: return
        if (!store.foreground || SystemClock.elapsedRealtime() < until) return
        val description = clipboard.primaryClipDescription ?: return
        current = null
        if (description.extras?.getString("dev.ondori.digues.clip") != token) return
        if (Build.VERSION.SDK_INT >= 28) clipboard.clearPrimaryClip()
        else clipboard.setPrimaryClip(ClipData.newPlainText(null, ""))
    }
}

internal suspend fun CoreClient.exportLocked(
    account: Long, cache: File, passphrase: String, consume: suspend (File) -> Unit
) {
    require(passphrase.isNotBlank())
    val directory = withContext(Dispatchers.IO) { Files.createTempDirectory(cache.toPath(), "backup-").toFile() }
    try {
        command("export_backup", account, directory.path, passphrase)
        val file = withContext(Dispatchers.IO) { directory.listFiles()?.singleOrNull { it.isFile && it.extension == "tar" && it.length() > 0 } }
            ?: throw UserError(R.string.d_the_backup_file_couldn_t_be_created)
        consume(file)
    } finally {
        withContext(NonCancellable + Dispatchers.IO) { directory.deleteRecursively() }
    }
}

internal suspend fun AppStore.saveBackup(id: Long, destination: Uri) = profileOperation {
    require(id == accountId && destination.scheme == "content")
    val address = client.getContact(id, 1).address
    val secret = secrets.backupKey(address)
    savingBackup = id
    try {
        client.exportLocked(id, app.cacheDir, secret) { file -> app.saveFile(file, destination) }
        updateProfile(id) { it.copy(lastBackup = System.currentTimeMillis()) }
    } finally { savingBackup = null }
}

internal class DeviceTransfer(private val store: AppStore, val account: Long) {
    var code by mutableStateOf<String?>(null)
        private set
    var progress by mutableIntStateOf(0)
        private set
    var finished by mutableStateOf(false)
        private set
    var failure by mutableStateOf<Int?>(null)
        private set
    var stopping by mutableStateOf(false)
        private set
    private var provider: Job? = null
    private var started = false
    val active get() = provider?.isActive == true
    val transferring get() = !finished && failure == null && progress > 0

    fun start() {
        if (active || account != store.accountId) return
        code = null
        progress = 0
        finished = false
        failure = null
        stopping = false
        provider = store.scope.launch {
            try {
                store.profileOperation {
                    val before = store.client.getConfig(account, "backup_transfer_timestamp")
                    if (stopping || store.accountId != account) return@profileOperation
                    started = true
                    coroutineScope {
                        val events = launch(start = CoroutineStart.UNDISPATCHED) {
                            store.events.collect { event ->
                                if (event.kind == "ImexProgress" && event.contextId == account) {
                                    val amount = event.progress ?: return@collect
                                    if (amount > 0) progress = amount.coerceAtMost(1000)
                                }
                            }
                        }
                        val qr = launch {
                            try {
                                val value = store.client.rpc<String>("get_backup_qr", account)
                                if (stopping) stopProvider()
                                else if (account == store.accountId) code = value
                            } catch (e: CancellationException) {
                                throw e
                            } catch (_: Exception) {
                                failure = R.string.d_transfer_failed
                                stopProvider()
                            }
                        }
                        try {
                            store.client.command("provide_backup", account)
                            val after = store.client.getConfig(account, "backup_transfer_timestamp")
                            if (!stopping) {
                                if (after != null && after != before) finished = true
                                else failure = R.string.d_the_transfer_didn_t_finish_try_again_and_keep_this_screen_open_until_y_1c29f747
                            }
                        } finally {
                            events.cancel()
                            qr.cancel()
                        }
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (!stopping) failure = e.userMessage(R.string.d_transfer_failed)
            } finally {
                started = false
                code = null
                if (stopping && store.transfer === this@DeviceTransfer) store.transfer = null
            }
        }
    }

    fun close() {
        if (stopping) return
        stopping = true
        code = null
        if (active && started) store.action { stopProvider() }
        else if (store.transfer === this) store.transfer = null
    }

    private suspend fun stopProvider() {
        if (started && store.transfer === this) store.client.command("stop_ongoing_process", account)
    }
}

internal class BackupImport(private val store: AppStore, val owner: Long?) {
    enum class Phase { Reading, Importing, Key, WrongKey }

    var phase by mutableStateOf(Phase.Reading)
        private set
    var cancelling by mutableStateOf(false)
        private set
    private var answer: CompletableDeferred<String?>? = null
    private var reader: Job? = null

    fun submit(key: String) {
        if (!cancelling && key.isNotEmpty()) answer?.complete(key)
    }

    fun cancel() {
        if (cancelling) return
        cancelling = true
        reader?.cancel()
        answer?.complete(null)
        if (phase == Phase.Importing && store.accountId == owner) store.cancelSetup()
    }

    suspend fun run(source: Uri) {
        var local: File? = null
        try {
            coroutineScope {
                val job = async(Dispatchers.IO) { local = store.app.copyFile(source).file }
                reader = job
                try { job.await() } finally { reader = null }
            }
            // Older backups may be unprotected. Keep the original file open for retries from one-shot providers.
            var key: String? = null
            while (!cancelling && store.accountId == owner) {
                phase = Phase.Importing
                try {
                    store.create("", "", backup = requireNotNull(local), key = key)
                    return
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    if (cancelling || store.accountId != owner) return
                    if (!dev.ondori.digues.domain.RecoveryKey.wrongKey(e.message)) throw e
                }
                val next = CompletableDeferred<String?>()
                answer = next
                phase = if (key == null) Phase.Key else Phase.WrongKey
                key = null
                key = try { next.await() ?: return } finally { answer = null }
            }
        } catch (e: java.io.IOException) {
            if (!cancelling) throw UserError(R.string.d_couldn_t_read_the_selected_backup_file)
        } finally {
            withContext(NonCancellable + Dispatchers.IO) { local?.delete() }
        }
    }
}

internal fun AppStore.restoreBackup(owner: Long?, source: Uri) {
    if (accountId != owner || importing != null || changing) return
    val operation = BackupImport(this, owner)
    importing = operation
    action(R.string.d_couldn_t_read_the_selected_backup_file) {
        try { operation.run(source) } finally { if (importing === operation) importing = null }
    }
}
