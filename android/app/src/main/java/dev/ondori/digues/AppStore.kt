package dev.ondori.digues

import android.app.Application
import android.content.Context
import android.content.res.Configuration
import android.net.ConnectivityManager
import android.net.Network
import android.util.AtomicFile
import androidx.annotation.StringRes
import androidx.compose.runtime.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import java.io.File
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.URI
import java.util.Locale
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.*
import okhttp3.Credentials
import okhttp3.OkHttpClient
import okhttp3.Request

internal class DiguesApplication : Application(), androidx.camera.core.CameraXConfig.Provider {
    override fun getCameraXConfig() = dev.ondori.digues.media.cameraConfig(this)
    private val instance = lazy { AppStore(this) }
    val store by instance

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (instance.isInitialized()) store.onLocaleChanged()
    }
}

internal class UserError(@param:StringRes val resource: Int, val status: Int? = null) : Exception()
internal data class ErrorText(@param:StringRes val resource: Int, val status: Int? = null)

internal fun Exception.errorText(@StringRes fallback: Int = R.string.d_something_went_wrong) =
    ErrorText(userMessage(fallback), (this as? UserError)?.status)

internal fun Exception.userMessage(@StringRes fallback: Int = R.string.d_something_went_wrong): Int = when {
    this is UserError -> resource
    RecoveryKey.wrongKey(message) -> R.string.d_wrong_recovery_key_check_it_and_try_again
    this is IOException -> R.string.d_check_your_connection_and_try_again
    else -> fallback
}

internal suspend inline fun <T> optional(block: () -> T): T? = try {
    block()
} catch (e: CancellationException) {
    throw e
} catch (_: Exception) {
    null
}

internal fun Context.localized(language: String): Context {
    if (language.isBlank()) return this
    val config = Configuration(resources.configuration)
    config.setLocale(Locale.forLanguageTag(if (language == "zh-Hans") "zh-Hans-CN" else language))
    return if (this is android.app.Activity) android.view.ContextThemeWrapper(this, R.style.Theme_Digues).apply {
        applyOverrideConfiguration(config)
    } else createConfigurationContext(config)
}

internal class AppStore(val app: Application) {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val secrets = DeviceSecrets(app)
    private val voiceSettings = Mutex()
    var deviceSpeech by mutableStateOf(false)
        private set

    fun checkSpeech() {
        scope.launch {
            deviceSpeech = withContext(Dispatchers.IO) {
                optional { dev.ondori.digues.media.Transcription.deviceAvailable(this@AppStore) } == true
            }
        }
    }

    suspend fun setSpeechServer(config: SpeechConfig, enableDictation: Boolean) = voiceSettings.withLock {
        val next = requireNotNull(SpeechServer.parse(config.url))
        val old = SpeechServer.parse(options.transcriptionUrl)
        if (old?.origin != next.origin || config.apiKey != null) {
            secrets.switchServer(old?.key, next.key, config.apiKey)
        }
        update { it.applySpeech(config, enableDictation) }
    }

    val keyboardHeights = object : LinkedHashMap<androidx.compose.ui.unit.IntSize, Int>(8, .75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<androidx.compose.ui.unit.IntSize, Int>?) = size > 8
    }
    val secretClipboard = SecretClipboard(this)
    var importing by mutableStateOf<BackupImport?>(null)
    var savingBackup by mutableStateOf<Long?>(null)
    var transfer by mutableStateOf<DeviceTransfer?>(null)
    var privateSurfaces by mutableIntStateOf(0)
    val stickers = dev.ondori.digues.media.StickerLibrary(this)
    val previews = LinkPreviews(app)
    val copiedMessages = MessageClipboard(app)
    val webxdc = WebxdcStore(this)
    val mapImages = dev.ondori.digues.location.MapImages(app)
    val calls = dev.ondori.digues.calls.Calls(this)
    val live = dev.ondori.digues.location.LiveLocation(this)
    val notifications = dev.ondori.digues.notifications.MessageNotifications(this)
    val appLibrary = AppLibrary(this)
    val shortcuts = dev.ondori.digues.webxdc.AppShortcuts(this)
    private var filterLoad: Job? = null
    private lateinit var session: CoreSession
    val client: CoreClient get() = session.client
    var darkSurfaces by mutableIntStateOf(0)
    var chatBars by mutableStateOf<ChatBars?>(null)
    val events get() = session.dispatcher.events
    var historyGeneration = 0L
        private set
    var started by mutableStateOf(false)
        private set
    var failed by mutableStateOf(false)
        private set
    var options by mutableStateOf(UserOptions())
        private set
    var battery by mutableStateOf<Int?>(null)
    val power by derivedStateOf(structuralEqualityPolicy()) { options.powerAt(battery) }
    var profiles by mutableStateOf(emptyList<Profile>())
        private set
    var dialogs by mutableStateOf<Dialogs?>(null)
        private set
    val accountId get() = dialogs?.accountId
    val profile get() = profiles.firstOrNull { it.id == accountId }
    var changing by mutableStateOf(false)
        private set
    var setupProgress by mutableIntStateOf(0)
        private set
    var welcome by mutableStateOf<WelcomeSession?>(null)
    var pendingNotice by mutableStateOf<MessageRoute?>(null)
    var pendingChat by mutableStateOf<ChatKey?>(null)
    var failedInvitation by mutableStateOf<ChatInvitation?>(null)
    var inCall by mutableStateOf(false)
    var foreground by mutableStateOf(false)
    var sharingLocation by mutableStateOf(false)
    var alert by mutableStateOf<ErrorText?>(null)
    var error: Int?
        get() = alert?.resource
        set(value) { alert = value?.let { ErrorText(it) } }
    var filters by mutableStateOf(emptyList<TrackingFilter>())
        private set
    private var setupId: Long? = null
    private var attached = false
    private var boot: Job? = null
    val draftFiles = DraftFiles { app.noBackupFilesDir }
    private val optionsFile by lazy { AtomicFile(File(app.noBackupFilesDir, "preferences.json")) }
    private val wallpaperFiles by lazy { WallpaperFiles(app.noBackupFilesDir) }
    private val writes = Channel<UserOptions>(Channel.CONFLATED)
    private val reloads = Channel<Unit>(Channel.CONFLATED)
    private val inventory = Mutex()
    val folderSync = FolderSync(this)

    init {
        scope.launch(Dispatchers.IO) {
            for (value in writes) {
                try {
                    optionsFile.replace(wire.encodeToString(value).toByteArray())
                    wallpaperFiles.afterWrite(value)
                } catch (_: IOException) {
                    withContext(Dispatchers.Main) { error = R.string.d_couldn_t_save }
                }
            }
        }
        start()
    }

    fun start() {
        if (boot?.isActive == true || started) return
        failed = false
        boot = scope.launch {
            try {
                options = withContext(Dispatchers.IO) {
                    AtomicFile(File(app.filesDir, "invite.txt")).delete()
                    val bytes = optionsFile.readIfPresent()
                    val loaded = if (bytes != null) wire.decodeFromString<UserOptions>(bytes.decodeToString()) else UserOptions()
                    wallpaperFiles.afterLoad(loaded)
                    loaded
                }
                val artwork = async(Dispatchers.IO) {
                    dev.ondori.digues.ui.warmArtwork(app)
                    dev.ondori.digues.ui.TabIcon.warm(app)
                }
                session = CoreSession.open(File(app.filesDir, "accounts"))
                applyStockStrings()
                if (!attached) attach()
                inventory.withLock {
                    val available = readProfiles()
                    val selected = client.getSelectedAccountId()
                    val id = available.firstOrNull { it.id == selected }?.id ?: available.firstOrNull()?.id
                    if (id != null && id != selected) client.selectAccount(id)
                    publish(available, id, id?.let { client.loadDialogs(it) })
                    artwork.await()
                    started = true
                }
                reconcile()
                notifications.syncConnection()
                live.resume()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                failed = true
            }
        }
    }

    suspend fun awaitStarted() {
        boot?.join()
        check(started)
    }

    private fun attach() {
        attached = true
        scope.launch {
            events.collect { event ->
                if (event.overflow || event.kind in ChatController.updates) historyGeneration++
                webxdc.invalidate(event)
                calls.receive(event)
                notifications.receive(event)
                when (event.kind) {
                    "ImexProgress" -> if (event.contextId == setupId || event.contextId == savingBackup) setupProgress = event.progress ?: 0
                    "AccountsChanged", "AccountsItemChanged", "EventChannelOverflow", "IncomingMsg", "IncomingMsgBunch",
                    "MsgsNoticed", "MsgsChanged", "ChatlistChanged", "ChatlistItemChanged", "ChatModified",
                    "MsgDelivered", "MsgRead", "MsgFailed", "MsgDeleted", "ChatDeleted", "ReactionsChanged" -> refresh()
                }
            }
        }
        scope.launch {
            for (signal in reloads) {
                inventory.withLock {
                    if (started) {
                        val currentId = accountId
                        val available = optional { readProfiles() }
                        val updated = currentId?.let { optional { client.loadDialogs(it, dialogs) } }
                        if (currentId == accountId) {
                            if (updated != null) dialogs = updated
                            if (available != null) profiles = available
                        }
                    }
                }
            }
        }
        scope.launch {
            session.dispatcher.failure.filterNotNull().collect { error = R.string.d_digues_couldn_t_start }
        }
        session.dispatcher.start(scope)
        scope.launch { webxdc.watchSites() }
        app.getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(
            object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) { scope.launch { session.networkChanged(true) } }
                override fun onLost(network: Network) { scope.launch { session.networkChanged(false) } }
            }
        )
    }

    fun refresh() { reloads.trySend(Unit) }

    fun reconcile(restart: Boolean = false) {
        if (started) action { session.reconcile(!options.offline || inCall || sharingLocation, restart) }
    }

    fun update(transform: (UserOptions) -> UserOptions) {
        val previous = options
        options = transform(previous)
        writes.trySend(options)
        if (previous.offline != options.offline) reconcile()
        if (previous.background != options.background || previous.offline != options.offline) notifications.syncConnection()
        if (previous.notifications && !options.notifications || previous.notificationPreview && !options.notificationPreview)
            notifications.clear()
        if (previous.language != options.language) action { applyStockStrings() }
        if (previous.offline != options.offline || previous.linkCleaner != options.linkCleaner ||
            previous.cleanReceived != options.cleanReceived) accountId?.let(::refreshFilters)
    }

    private fun refreshFilters(id: Long) {
        filterLoad?.cancel()
        if (!options.linkCleaner && !options.cleanReceived || options.trackingLists.isEmpty()) {
            filters = emptyList()
            return
        }
        filterLoad = scope.launch {
            val urls = options.trackingLists
            val parsed = urls.mapNotNull { url -> optional { client.readTrackingFilter(app, id, url, false, options.offline) } }
            if (id == accountId && urls == options.trackingLists && isActive) filters = parsed
        }
    }

    suspend fun setFilters(id: Long, urls: List<String>) {
        filterLoad?.cancel()
        val selected = urls.map(String::trim).filter(String::isNotEmpty).distinct()
        val lists = selected.map { client.readTrackingFilter(app, id, it, true, options.offline) }
        currentCoroutineContext().ensureActive()
        if (id != accountId) return
        filters = lists
        update { it.copy(trackingLists = selected) }
    }

    fun updateProfile(id: Long, transform: (ProfileOptions) -> ProfileOptions) {
        if (profiles.none { it.id == id }) return
        update { options ->
            val current = options.profile(id)
            val edited = current.recordFolderEdit(transform(current), System.currentTimeMillis())
            options.copy(profiles = options.profiles + (id to edited))
        }
    }

    private val stockLock = Mutex()
    private var stockLocale: Locale? = null
    var stockStrings: Map<String, String> = emptyMap()
        private set
    private val downloads = mutableSetOf<MessageKey>()

    fun download(chat: ChatKey, message: ChatMessage, reload: () -> Unit) {
        if (chat.accountId != accountId || message.chatId != chat.chatId || !message.canDownload) return
        val key = MessageKey(chat.accountId, message.id)
        if (!downloads.add(key)) return
        action(R.string.d_check_your_connection_and_try_again) {
            try {
                val current = client.getMessage(key)
                if (accountId == key.accountId && current.id == key.messageId &&
                    current.chatId == chat.chatId && current.canDownload) {
                    client.downloadFullMessage(key)
                }
            } finally {
                downloads.remove(key)
                reload()
            }
        }
    }

    fun onLocaleChanged() {
        if (started && options.language.isEmpty() && app.resources.configuration.locales[0] != stockLocale)
            action { applyStockStrings() }
    }

    private suspend fun applyStockStrings() = stockLock.withLock {
        val language = options.language
        val (locale, stock) = withContext(Dispatchers.IO) {
            val resources = app.localized(language).resources
            resources.configuration.locales[0] to resources.getStringArray(R.array.core_messages)
                .associate { it.substringBefore('=') to it.substringAfter('=') }
        }
        if (options.language != language) return@withLock
        client.command("set_stock_strings", stock)
        if (options.language != language) return@withLock
        stockLocale = locale
        stockStrings = stock
        // The core updates special chat names but emits no chat-list event for a translation change.
        if (started) {
            historyGeneration++
            refresh()
        }
    }

    fun action(@StringRes fallback: Int = R.string.d_something_went_wrong, block: suspend () -> Unit): Job = scope.launch {
        try {
            block()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            alert = e.errorText(fallback)
        }
    }

    private suspend fun readProfiles() = client.profilesKeeping(profiles)

    suspend fun moveProfile(id: Long, destination: Int) = inventory.withLock {
        val current = readProfiles()
        val reordered = current.toMutableList()
        val index = reordered.indexOfFirst { it.id == id }
        if (index < 0 || destination !in reordered.indices || destination == index) return@withLock
        reordered.add(destination, reordered.removeAt(index))
        profiles = reordered
        try {
            client.command("set_accounts_order", reordered.map { it.id })
        } catch (e: Exception) {
            profiles = current
            throw e
        } finally {
            refresh()
        }
    }

    suspend fun saveProfile(draft: ProfileDraft) = inventory.withLock {
        val id = draft.original.id
        if (id != accountId) return@withLock
        val changes = draft.changes()
        if (changes.isEmpty()) return@withLock
        client.batchSetConfig(id, changes)
        optional { readProfiles() }?.let { profiles = it }
        refresh()
    }

    private suspend fun publish(
        available: List<Profile>, id: Long?, loaded: Dialogs?
    ) {
        require(loaded?.accountId == id && (id == null || available.any { it.id == id }))
        if (accountId != id) {
            copiedMessages.clear()
            importing?.takeIf { it.phase == BackupImport.Phase.Key || it.phase == BackupImport.Phase.WrongKey }?.cancel()
        }
        if (id != null) {
            val pins = options.profile(id).pins
            if (pins.any { !it.isPoll || !it.valid }) {
                val usable = shortcuts.prepare(id, pins)
                if (pins != usable && pins == options.profile(id).pins) updateProfile(id) { it.copy(pins = usable) }
            }
        }
        profiles = available
        dialogs = loaded
        stickers.select(id)
        filters = emptyList()
        if (id != null) refreshFilters(id)
        if (welcome?.account != id) welcome = null
        if (pendingChat?.accountId != id) pendingChat = null
        if (failedInvitation?.accountId != id) failedInvitation = null
        if (pendingNotice?.account != id) pendingNotice = null
        notifications.syncConnection()
        if (BuildConfig.DEBUG) {
            val setup = welcome
            withContext(Dispatchers.IO) {
                val file = AtomicFile(File(app.filesDir, "invite.txt"))
                file.delete()
                if (id != null) optional { file.replace((setup?.invite(client) ?: client.getChatSecurejoinQrCode(id)).toByteArray()) }
            }
        }
    }

    suspend fun <T> profileOperation(block: suspend () -> T): T {
        if (changing) throw UserError(R.string.d_another_profile_change_is_in_progress)
        if (inCall) throw UserError(R.string.d_finish_the_call_before_changing_profiles)
        changing = true
        setupProgress = 0
        return try {
            inventory.withLock { block() }
        } finally {
            changing = false
            setupId = null
            refresh()
        }
    }

    suspend fun switchTo(id: Long) = profileOperation {
        if (accountId == id) return@profileOperation
        val available = readProfiles()
        require(available.any { it.id == id })
        val loaded = client.loadDialogs(id)
        withContext(NonCancellable) {
            client.selectAccount(id)
            publish(available, id, loaded)
        }
    }

    suspend fun create(name: String, relay: String, photo: File? = null, code: ProfileCode? = null,
                       backup: File? = null, key: String? = null) =
        profileOperation {
            val prior = accountId
            val id = client.addAccount()
            setupId = id
            var invitation: ChatInvitation? = null
            suspend fun register(qr: String) {
                if (name.isNotBlank()) client.setConfig(id, "displayname", name.trim())
                if (photo != null) client.setConfig(id, "selfavatar", photo.path)
                client.addTransportFromQr(id, qr)
            }
            try {
                when {
                    backup != null -> {
                        val normalized = key?.takeIf(String::isNotEmpty)?.let { RecoveryKey.parse(it) ?: it }
                        client.command("import_backup", id, backup.path, normalized)
                        if (normalized != null && RecoveryKey.parse(normalized) != null) {
                            optional { secrets.backupKey(client.getContact(id, 1).address, normalized) }
                        }
                    }
                    code != null -> {
                        val qr = code.text
                        val result = code.resolve(client, id)
                        when (result.kind) {
                            "account" -> register(qr)
                            "login" -> client.addTransportFromQr(id, qr)
                            "backup2" -> client.getBackup(id, qr)
                            "askVerifyContact", "askVerifyGroup", "askJoinBroadcast", "addr", "fprOk" -> {
                                register(relayQr(relay))
                                invitation = ChatInvitation(id, result, qr)
                            }
                            else -> throw UserError(R.string.d_this_code_can_t_create_a_profile)
                        }
                    }
                    else -> {
                        require(name.isNotBlank())
                        register(relayQr(relay))
                    }
                }
                check(client.isConfigured(id))
            } catch (e: Exception) {
                withContext(NonCancellable) {
                    if (optional { client.isConfigured(id) } == false) client.removeAccount(id)
                    if (prior != null) client.selectAccount(prior)
                }
                throw e
            }
            try {
                val available = readProfiles()
                val loaded = client.loadDialogs(id)
                withContext(NonCancellable) {
                    client.selectAccount(id)
                    if (prior == null && code == null && backup == null) welcome = WelcomeSession(id)
                    publish(available, id, loaded)
                    reconcile(restart = true)
                }
            } catch (e: Exception) {
                if (prior != null && accountId == prior) withContext(NonCancellable) { client.selectAccount(prior) }
                throw e
            }
            // A failed join must not send the user back through relay registration.
            invitation?.let { openInvitation(it) }
        }

    suspend fun addRelay(id: Long, code: String) = profileOperation {
        check(accountId == id)
        require(client.listTransports(id).size < 5)
        try {
            client.addTransportFromQr(id, code)
        } finally {
            if (options.offline) reconcile(restart = true)
        }
    }

    suspend fun configureFromScan(scan: LinkScan) = profileOperation {
        check(accountId == scan.accountId)
        try {
            client.applyLinkSettings(scan)
        } finally {
            if (scan.action == LinkAction.Proxy) reconcile(restart = true)
        }
    }

    suspend fun openInvitation(invitation: ChatInvitation) {
        if (accountId != invitation.accountId) return
        val chat = optional { invitation.join(client) }
        if (accountId != invitation.accountId) return
        if (chat == null) failedInvitation = invitation
        else pendingChat = chat
    }

    fun cancelSetup() {
        setupId?.let { id -> action { client.command("stop_ongoing_process", id) } }
    }

    suspend fun removeProfile(id: Long, onRelay: Boolean) = profileOperation {
        val known = readProfiles()
        val profile = known.first { it.id == id }
        val remaining = known.filterNot { it.id == id }
        val next = remaining.firstOrNull { it.id == accountId }?.id ?: remaining.firstOrNull()?.id
        val loaded = if (next == accountId) dialogs else next?.let { client.loadDialogs(it) }
        if (onRelay) {
            client.command("stop_io", id)
            try {
                deleteRelayAccount(client, id)
            } catch (e: Exception) {
                if (!options.offline) withContext(NonCancellable) { client.command("start_io", id) }
                throw e
            }
        }
        withContext(NonCancellable) {
            client.removeAccount(id)
            live.removed(id)
            shortcuts.forget(id)
            val link = options.profile(id).folderSync
            update { it.copy(profiles = it.profiles - id) }
            folderSync.forget(link)
            notifications.clear(id)
            webxdc.forget(id)
            appLibrary.forget(id)
            previews.forget(id)
            stickers.archives.forget(id)
            dev.ondori.digues.media.MediaCache.forget(id)
            dev.ondori.digues.ui.WallpaperSamples.forget(id)
            if (next != null && next != accountId && optional { client.selectAccount(next) } == null)
                error = R.string.d_couldn_t_save
            publish(remaining, next, loaded)
            mapImages.forget(id)
            withContext(Dispatchers.IO) {
                draftFiles.lock.withLock {
                    removeProfileFiles(id, app.cacheDir, app.filesDir, app.noBackupFilesDir, options.wallpaperFiles())
                }
            }
            if (profile.address.isNotEmpty() && remaining.all { it.address.isNotEmpty() && !it.address.equals(profile.address, true) }) {
                secrets.set("backup." + profile.address.lowercase(), null)
            }
        }
    }
}

internal fun relayQr(host: String): String {
    val name = host.trim().lowercase()
    if (!Regex("([a-z0-9][a-z0-9-]*\\.)+[a-z]{2,63}").matches(name)) {
        throw UserError(R.string.d_couldn_t_reach_this_address_check_it_and_try_again)
    }
    return "DCACCOUNT:https://$name/new"
}

private suspend fun deleteRelayAccount(client: CoreClient, account: Long) = withContext(Dispatchers.IO) {
    val failure = UserError(R.string.d_couldn_t_delete_the_account_on_the_server_check_your_connection_and_tr_8659f946)
    val transports = client.rpc<List<JsonObject>>("list_transports", account).filter {
        it.getValue("addr").jsonPrimitive.content.endsWith("@chat.digues.me", ignoreCase = true)
    }
    if (transports.isEmpty()) throw failure
    val http = OkHttpClient.Builder().followRedirects(false).callTimeout(15, TimeUnit.SECONDS)
    if (client.getConfig(account, "proxy_enabled") == "1") {
        val url = URI(client.getConfig(account, "proxy_url")?.lineSequence()?.firstOrNull() ?: throw failure)
        val type = when (url.scheme) {
            "socks5" -> Proxy.Type.SOCKS
            "http" -> Proxy.Type.HTTP
            else -> throw failure
        }
        http.proxy(Proxy(type, InetSocketAddress.createUnresolved(url.host, url.port)))
    }
    val session = http.build()
    for (transport in transports) {
        val password = transport.getValue("password").jsonPrimitive.contentOrNull?.takeIf(String::isNotEmpty) ?: throw failure
        val request = Request.Builder().url("https://chat.digues.me/account").delete()
            .header("Authorization", Credentials.basic(transport.getValue("addr").jsonPrimitive.content, password)).build()
        session.newCall(request).execute().use { if (it.code != 204) throw failure }
    }
}
