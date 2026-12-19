package dev.ondori.digues.notifications

import android.app.*
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import dev.ondori.digues.*
import dev.ondori.digues.R
import kotlinx.coroutines.*

internal class MessageService : Service() {
    private val store get() = (application as DiguesApplication).store
    private var connection: Job? = null
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val strings = localized(store.options.language)
        val channel = NotificationChannel("connection", strings.getString(R.string.d_background_updates),
            NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) }
        getSystemService(NotificationManager::class.java)?.createNotificationChannel(channel)
        val open = PendingIntent.getActivity(this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val note = NotificationCompat.Builder(this, channel.id).setSmallIcon(R.drawable.ic_message)
            .setContentTitle(strings.getString(R.string.d_digues)).setContentText(strings.getString(R.string.d_background_updates))
            .setContentIntent(open).setOngoing(true).setOnlyAlertOnce(true).setSilent(true).build()
        try {
            ServiceCompat.startForeground(this, 511, note, if (Build.VERSION.SDK_INT >= 34)
                ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING else 0)
        } catch (_: RuntimeException) {
            store.error = R.string.d_something_went_wrong
            stopSelf(startId)
            return START_NOT_STICKY
        }
        connection?.cancel()
        connection = store.scope.launch {
            if (optional { store.awaitStarted() } == null || !store.options.background || store.options.offline ||
                store.accountId == null) stopSelf(startId)
            else store.reconcile()
        }
        return START_STICKY
    }

    override fun onDestroy() {
        connection?.cancel()
        store.notifications.serviceStopped()
        super.onDestroy()
    }
}
