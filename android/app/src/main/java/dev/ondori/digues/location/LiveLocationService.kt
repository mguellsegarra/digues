package dev.ondori.digues.location

import android.app.*
import android.content.Intent
import android.net.Uri
import android.os.IBinder
import androidx.core.app.NotificationCompat
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.core.ChatKey
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*

internal class LiveLocationService : Service() {
    private val store get() = (application as DiguesApplication).store
    private var updates: Job? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val active = store.live.active()
        val key = active.minByOrNull { it.value }?.key
        if (!store.started || key == null) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        if (intent?.action == STOP) {
            val selected = ChatKey(intent.getLongExtra("account", 0), intent.getLongExtra("chat", 0))
            if (selected in active) store.action(R.string.d_couldn_t_share_location) { store.live.stop(selected) }
            return START_NOT_STICKY
        }
        try {
            startForeground(407, notification(key, active.size))
        } catch (_: RuntimeException) {
            store.live.unavailable()
            stopSelf(startId)
            return START_NOT_STICKY
        }
        if (updates?.isActive != true) updates = store.scope.launch {
            try {
                locationUpdates().retryWhen { cause, attempt ->
                    if (cause is SecurityException || cause is UserError || attempt >= 4) false
                    else { delay(5000); true }
                }.collect { point ->
                    try {
                        store.live.fix(point)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Exception) {
                        // A transient core error leaves the previous fix in place. The next update retries.
                        store.error = R.string.d_couldn_t_share_location
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                store.live.unavailable()
                stopSelf()
            }
        }
        return START_NOT_STICKY
    }

    private fun notification(key: ChatKey, count: Int): Notification {
        val context = localized(store.options.language)
        val title = context.getString(R.string.d_live_location)
        val manager = requireNotNull(getSystemService(NotificationManager::class.java))
        manager.createNotificationChannel(NotificationChannel(CHANNEL, title, NotificationManager.IMPORTANCE_LOW))
        val root = Uri.parse("digues://chat?accountId=${key.accountId}&chatId=${key.chatId}")
        val open = Intent(this, MainActivity::class.java).setAction(Intent.ACTION_VIEW).setData(root)
        val stop = Intent(this, LiveLocationService::class.java).setAction(STOP).setData(root)
            .putExtra("account", key.accountId).putExtra("chat", key.chatId)
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val name = store.dialogs?.takeIf { it.accountId == key.accountId }?.byId?.get(key.chatId)?.name
            ?: store.profiles.firstOrNull { it.id == key.accountId }?.name
        val label = if (name != null && count == 1) name else context.getString(R.string.d_updated_in_real_time_as_you_move)
        return NotificationCompat.Builder(this, CHANNEL).setSmallIcon(R.drawable.ic_location)
            .setContentTitle(title).setContentText(label).setOngoing(true).setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE).setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setContentIntent(PendingIntent.getActivity(this, 0, open, flags))
            .addAction(0, context.getString(R.string.d_stop_sharing_location), PendingIntent.getService(this, 0, stop, flags))
            .build()
    }

    override fun onDestroy() {
        updates?.cancel()
        super.onDestroy()
    }

    private companion object {
        const val CHANNEL = "live-location"
        const val STOP = "dev.ondori.digues.STOP_LOCATION"
    }
}
