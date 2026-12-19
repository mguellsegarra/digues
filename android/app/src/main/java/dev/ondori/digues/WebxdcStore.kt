package dev.ondori.digues

import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import dev.ondori.digues.webxdc.AppSites
import dev.ondori.digues.webxdc.clearSite
import kotlinx.coroutines.channels.Channel
import java.io.File
import java.util.UUID
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.*

internal class WebxdcStore(private val store: AppStore) {
    private val locks = Array(8) { Mutex() }
    private fun lock(key: MessageKey) = locks[key.hashCode().and(7)]

    private val cache = WebxdcCache { key, info, state ->
        check(store.profiles.any { it.id == key.accountId })
        if (state?.anonymous == true) {
            store.options.profile(key.accountId).anonymousPolls[key.messageId] ?: ("a:" + UUID.randomUUID().toString()).also { value ->
                store.updateProfile(key.accountId) { it.copy(anonymousPolls = it.anonymousPolls + (key.messageId to value)) }
            }
        } else info.selfAddr
    }

    private val open = mutableMapOf<MessageKey, Int>()
    private val sweeps = Channel<Unit>(Channel.CONFLATED)
    private val sites = AppSites({ File(store.app.noBackupFilesDir, "webxdc") }) { site ->
        clearSite(store.app, site)
    }

    suspend fun rememberSite(key: MessageKey) = sites.remember(key)
    fun opened(key: MessageKey) { open[key] = (open[key] ?: 0) + 1 }
    fun closed(key: MessageKey) {
        val remaining = (open[key] ?: return) - 1
        if (remaining > 0) open[key] = remaining else {
            open.remove(key)
            sweeps.trySend(Unit)
        }
    }

    suspend fun watchSites() {
        sweeps.trySend(Unit)
        for (signal in sweeps) {
            try {
                sites.sweep(store.client) { it in open }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Keep the marker and retry on the next deletion, close, or launch.
                continue
            }
        }
    }

    fun invalidate(event: CoreEvent) {
        cache.invalidate(event)
        if (event.overflow || event.kind == "WebxdcInstanceDeleted" || event.kind == "MsgDeleted" ||
            event.kind == "ChatDeleted" || event.kind == "AccountsChanged") sweeps.trySend(Unit)
    }

    fun forget(account: Long) {
        cache.forget(account)
        sweeps.trySend(Unit)
    }

    suspend fun load(key: MessageKey) = lock(key).withLock { cache.load(store.client, key, refresh = false) }
    private suspend fun read(key: MessageKey) = cache.load(store.client, key, refresh = true)

    suspend fun preparePoll(): File = withContext(Dispatchers.IO) {
        val target = File(store.app.cacheDir, PollDraft.FILE)
        val bytes = store.app.assets.open(PollDraft.FILE).use { it.bounded(2 shl 20) }
        android.util.AtomicFile(target).replace(bytes)
        target
    }

    suspend fun createPoll(c: ChatController, draft: PollDraft): MessageKey {
        check(draft.canSend)
        val file = preparePoll()
        val key = c.message(c.sendContent(MessageData(viewtype = "Webxdc", file = file.path, filename = PollDraft.FILE)))
        store.updateProfile(key.accountId) { it.copy(pendingPolls = it.pendingPolls + (key.messageId to draft)) }
        return key
    }

    suspend fun initialize(key: MessageKey): WebxdcContent = lock(key).withLock {
        val prior = read(key)
        require(prior.info.isAppSender && prior.info.isPoll && store.accountId == key.accountId)
        if (prior.poll == null) {
            val draft = requireNotNull(store.options.profile(key.accountId).pendingPolls[key.messageId])
            val update = draft.creation(prior.info.selfAddr)
            store.client.webxdcUpdate(key, update.envelope(requireNotNull(PollState.create(update))))
        }
        val result = read(key)
        check(result.poll != null)
        store.updateProfile(key.accountId) { it.copy(pendingPolls = it.pendingPolls - key.messageId) }
        result
    }

    suspend fun submit(key: MessageKey, action: String, ids: List<String> = emptyList()): WebxdcContent = lock(key).withLock {
        val current = read(key)
        val state = requireNotNull(current.poll)
        val self = current.info.selfAddr
        val voter = current.voter
        check(key.accountId == store.accountId)
        val update = when (action) {
            "vote" -> state.vote(voter, self, store.profile?.name.orEmpty(), ids)
            "retract" -> PollUpdate(1, action, voter = voter)
            "close" -> {
                check(state.canClose(self, current.info.isAppSender))
                PollUpdate(1, action, by = self)
            }
            else -> error("Invalid poll operation")
        }
        val changed = state.apply(update)
        if (changed == state) return@withLock current
        store.client.webxdcUpdate(key, update.envelope(changed))
        read(key)
    }
}
