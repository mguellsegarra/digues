package dev.ondori.digues.location

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.os.Looper
import androidx.core.location.LocationListenerCompat
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.*

internal val locationPermissions get() = arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
internal fun Context.hasLocations() = locationPermissions.any { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }
internal fun locationNow() = System.currentTimeMillis() / 1000

@SuppressLint("MissingPermission")
internal fun Context.locationUpdates(): Flow<LocationFix> = callbackFlow {
    if (!hasLocations()) throw UserError(R.string.d_location_access_is_off)
    val service = requireNotNull(getSystemService(LocationManager::class.java))
    val providers = service.getProviders(true).filter {
        it == LocationManager.GPS_PROVIDER || it == LocationManager.NETWORK_PROVIDER || it == "fused"
    }
    val observer = object : LocationListenerCompat {
        override fun onLocationChanged(location: Location) {
            val point = Geo(location.latitude, location.longitude)
            val clock = location.time / 1000
            if (point.valid && location.hasAccuracy() && clock in (locationNow() - 120)..(locationNow() + 5))
                trySend(LocationFix(point, clock, location.accuracy.toDouble()))
        }
    }
    var running = false
    try {
        for (provider in providers) {
            val accepted = optional {
                service.requestLocationUpdates(provider, 5000L, 0f, observer, Looper.getMainLooper())
                true
            }
            if (accepted == true) {
                running = true
                optional { service.getLastKnownLocation(provider) }?.let(observer::onLocationChanged)
            }
        }
        if (!running) throw UserError(R.string.d_location_unavailable)
        awaitClose()
    } finally { service.removeUpdates(observer) }
}.conflate().flowOn(Dispatchers.IO)

internal class LiveLocation(private val store: AppStore) {
    private val lock = Mutex()
    private var running = false
    private var last: LocationFix? = null
    private var expiry: Job? = null
    private val app get() = store.app

    fun active(): Map<ChatKey, Long> = buildMap {
        val now = locationNow()
        for (profile in store.profiles) {
            for ((chat, until) in store.options.profile(profile.id).liveUntil)
                if (until > now) put(ChatKey(profile.id, chat), until)
        }
    }

    private fun save(key: ChatKey, end: Long?) {
        store.updateProfile(key.accountId) { profile ->
            profile.copy(liveUntil = if (end == null) profile.liveUntil - key.chatId else profile.liveUntil + (key.chatId to end))
        }
    }

    suspend fun start(key: ChatKey, seconds: Int) = lock.withLock {
        require(seconds in listOf(900, 3600, 28800))
        require(store.accountId == key.accountId && store.foreground)
        if (!app.hasLocations()) throw UserError(R.string.d_location_access_is_off)
        val enabled = withContext(Dispatchers.IO) {
            val manager = requireNotNull(app.getSystemService(LocationManager::class.java))
            manager.getProviders(true).any { it in setOf("gps", "network", "fused") }
        }
        if (!enabled) throw UserError(R.string.d_location_unavailable)
        check(store.accountId == key.accountId && store.foreground)
        store.client.sendLocationsToChat(key, seconds)
        save(key, locationNow() + seconds)
        last = null
        try {
            updateService()
            store.refresh()
        } catch (e: Exception) {
            save(key, null)
            withContext(NonCancellable) { optional { store.client.sendLocationsToChat(key, 0) } }
            throw e
        }
    }

    suspend fun stop(key: ChatKey) = lock.withLock {
        store.client.sendLocationsToChat(key, 0)
        save(key, null)
        updateService()
        store.refresh()
    }

    fun resume() {
        if (!store.started || !store.foreground || running) return
        if (store.profiles.none { store.options.profile(it.id).liveUntil.isNotEmpty() }) return
        store.action(R.string.d_couldn_t_share_location) {
            lock.withLock {
                if (running) return@withLock
                for (key in active().keys) {
                    if (optional { store.client.isSendingLocationsToChat(key) } == false) save(key, null)
                }
                if (store.foreground && app.hasLocations()) updateService()
            }
        }
    }

    private fun updateService() {
        val now = locationNow()
        for (profile in store.profiles) {
            val data = store.options.profile(profile.id)
            if (data.liveUntil.values.any { it <= now }) {
                store.updateProfile(profile.id) { it.copy(liveUntil = it.liveUntil.filterValues { end -> end > now }) }
            }
        }
        val end = active().values.minOrNull()
        expiry?.cancel()
        expiry = null
        val intent = Intent(app, LiveLocationService::class.java)
        if (end != null) {
            if (!running) {
                check(store.foreground)
                app.startForegroundService(intent)
                running = true
            } else app.startService(intent)
            expiry = store.scope.launch {
                delay(((end - now) * 1000).coerceAtLeast(100))
                store.action { lock.withLock { updateService() } }
            }
        } else {
            if (running) app.stopService(intent)
            running = false
            last = null
        }
        if (store.sharingLocation != running) {
            store.sharingLocation = running
            store.reconcile()
        }
    }

    fun removed(account: Long) {
        if (!running || store.options.profile(account).liveUntil.isEmpty()) return
        store.updateProfile(account) { it.copy(liveUntil = emptyMap()) }
        updateService()
    }

    suspend fun fix(value: LocationFix) = lock.withLock {
        if (!running || !value.useful(last)) return@withLock
        if (active().isEmpty()) { updateService(); return@withLock }
        val active = store.client.setLocation(value.point.latitude, value.point.longitude, value.accuracy)
        last = value
        if (!active) {
            for (key in active().keys) save(key, null)
            updateService()
        }
    }

    fun unavailable() {
        running = false
        store.sharingLocation = false
        expiry?.cancel()
        store.reconcile()
        store.error = R.string.d_location_unavailable
    }
}
