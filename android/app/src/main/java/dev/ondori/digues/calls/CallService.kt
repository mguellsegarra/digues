package dev.ondori.digues.calls

import android.Manifest.permission.*
import android.app.*
import android.content.*
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import dev.ondori.digues.*
import dev.ondori.digues.R

internal class CallService : Service() {
    private val calls get() = (application as DiguesApplication).store.calls
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val call = calls.current
        if (call == null || call.waiting) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        try {
            var types = 0
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                types = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                if (intent?.getBooleanExtra(CAMERA, false) == true && granted(CAMERA))
                    types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
            }
            ServiceCompat.startForeground(this, ONGOING, notification(this, call, false), types)
            calls.serviceReady(call)
        } catch (_: RuntimeException) {
            calls.failed(call)
            stopSelf(startId)
        }
        return START_NOT_STICKY
    }

    companion object {
        const val ANSWER = "dev.ondori.digues.ANSWER"
        const val OPEN = "dev.ondori.digues.CALL"
        private const val END = "dev.ondori.digues.HANG_UP"
        private const val RING = 408
        private const val ONGOING = 409

        fun start(context: Context, camera: Boolean) {
            val service = Intent(context, CallService::class.java).putExtra(CAMERA, camera)
            ContextCompat.startForegroundService(context, service)
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, CallService::class.java))
        }

        fun alert(context: Context, call: ActiveCall): Boolean {
            val manager = requireNotNull(context.getSystemService(NotificationManager::class.java))
            if (Build.VERSION.SDK_INT >= 33 && context.checkSelfPermission(POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)
                return false
            if (!manager.areNotificationsEnabled()) return false
            val note = notification(context, call, true)
            if (manager.getNotificationChannel(note.channelId).importance == NotificationManager.IMPORTANCE_NONE) return false
            note.flags = note.flags or Notification.FLAG_INSISTENT
            manager.notify(RING, note)
            return true
        }

        fun cancelAlert(context: Context) = context.getSystemService(NotificationManager::class.java)?.cancel(RING)

        private fun notification(context: Context, call: ActiveCall, incoming: Boolean): Notification {
            val store = (context.applicationContext as DiguesApplication).store
            val strings = context.localized(store.options.language)
            val manager = requireNotNull(context.getSystemService(NotificationManager::class.java))
            val channel = if (incoming) NotificationChannel("incoming-calls", strings.getString(R.string.d_incoming_call),
                NotificationManager.IMPORTANCE_HIGH).apply {
                setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE),
                    AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).build())
                enableVibration(true)
            } else NotificationChannel("calls", strings.getString(R.string.d_calls), NotificationManager.IMPORTANCE_LOW)
            manager.createNotificationChannel(channel)
            val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            fun activity(action: String): PendingIntent {
                val intent = Intent(context, MainActivity::class.java).setData(call.uri).setAction(action)
                    .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                return PendingIntent.getActivity(context, 0, intent, flags)
            }
            val stop = Intent(context, EndCallReceiver::class.java).setData(call.uri).setAction(END)
            val end = PendingIntent.getBroadcast(context, 0, stop, flags)
            val person = Person.Builder().setName(call.chat.name).setImportant(true).build()
            val style = if (incoming) NotificationCompat.CallStyle.forIncomingCall(person, end, activity(ANSWER))
                else NotificationCompat.CallStyle.forOngoingCall(person, end)
            return NotificationCompat.Builder(context, channel.id).setSmallIcon(R.drawable.ic_call)
                .setStyle(style.setIsVideo(call.hasVideo)).setOngoing(true)
                .setCategory(NotificationCompat.CATEGORY_CALL).setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setContentIntent(activity(OPEN)).setOnlyAlertOnce(true).build()
        }
    }
}

internal fun Context.granted(permission: String) = checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

internal class EndCallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val calls = (context.applicationContext as DiguesApplication).store.calls
        calls.current?.takeIf { it.uri == intent.data }?.let(calls::end)
    }
}
