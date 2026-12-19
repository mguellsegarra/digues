package dev.ondori.digues.location

import androidx.compose.runtime.*
import dev.ondori.digues.ChatController
import dev.ondori.digues.R
import dev.ondori.digues.optional
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.*

internal data class MapFocus(val message: ChatMessage?)

internal class ChatLocations(private val c: ChatController) {
    var focus by mutableStateOf<MapFocus?>(null)
    var history by mutableStateOf(LocationHistory(c.key))
        private set
    var time by mutableLongStateOf(locationNow())
        private set
    private val loads = Mutex()
    val until get() = c.store.options.profile(c.account).liveUntil[c.chat]?.takeIf { it > time }
    val others get() = history.live(false, time)
    val contacts get() = buildMap {
        for (row in c.rows) for (msg in row.messages) put(msg.fromId, msg.sender)
        for (person in c.members.orEmpty()) put(person.id, person)
        get(1L)?.let { put(1L, sender(it)) }
    }

    fun sender(contact: ContactInfo): ContactInfo {
        val own = c.store.profiles.firstOrNull { it.id == c.account && contact.id == 1L } ?: return contact
        return contact.copy(displayName = own.name, color = own.color ?: contact.color, profileImage = own.photo)
    }

    suspend fun observe() = coroutineScope {
        launch {
            while (isActive) {
                time = locationNow()
                delay(15_000)
            }
        }
        c.store.events.filter { e -> e.overflow || e.kind == "LocationChanged" && e.contextId == c.account }
            .map { Unit }.onStart { emit(Unit) }.conflate().collect {
                val now = locationNow()
                val update = optional { c.client.getLocations(c.account, c.chat, from = now - LocationHistory.DAY) }
                if (update != null && c.store.accountId == c.account) history = history.merge(update, now)
            }
    }

    suspend fun load(message: ChatMessage) = loads.withLock {
        if (message.id in history.places || message.chatId != c.chat || message.liveStart) return@withLock
        val point = optional {
            c.client.getLocations(c.account, c.chat, message.fromId,
                (message.timestamp - LocationHistory.DAY).coerceAtLeast(0), message.timestamp + LocationHistory.DAY)
                .firstOrNull { it.chatId == c.chat && it.msgId == message.id && it.geo.valid }
        }
        if (point != null && c.store.accountId == c.account)
            history = history.copy(places = history.places + (message.id to point))
    }

    fun stop() {
        c.store.action(R.string.d_couldn_t_share_location) {
            c.store.live.stop(c.key)
            c.reload()
        }
    }
}
