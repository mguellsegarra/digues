package dev.ondori.digues.notifications

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.core.app.RemoteInput
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*

internal class MessageReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val route = MessageRoute.parse(intent.dataString) ?: return
        val reply = when (intent.action) {
            MessageNotifications.REPLY -> RemoteInput.getResultsFromIntent(intent)
                ?.getCharSequence(MessageNotifications.INPUT)?.toString()?.takeIf(String::isNotBlank) ?: return
            MessageNotifications.READ -> null
            else -> return
        }
        val result = goAsync()
        val store = (context.applicationContext as DiguesApplication).store
        val handling = store.scope.launch {
            var sent = false
            try {
                store.awaitStarted()
                if (store.profiles.none { it.id == route.account }) return@launch
                if (reply != null) {
                    store.client.sendReply(route, reply)
                    sent = true
                }
                store.client.markThrough(route)
                store.notifications.dismissIfCurrent(route)
                store.refresh()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (reply == null || sent) store.error = e.userMessage()
                else {
                    val saved = store.notifications.replyFailed(route, reply)
                    store.error = if (saved) R.string.d_your_reply_was_saved_as_a_draft else R.string.d_reply_not_sent
                }
            } finally {
                if (sent) awaitBackgroundDelivery({ !store.foreground && !store.options.offline }) {
                    optional { store.client.isSendingFinished() }
                }
            }
        }
        // End the broadcast on time even on a cold start. Never cancel a reply already submitted to core.
        store.scope.launch(Dispatchers.Default) {
            try {
                withTimeoutOrNull(8_000L) { handling.join() }
            } finally {
                result.finish()
            }
        }
    }
}

// Only an immutable app-issued PendingIntent can select another profile without confirmation.
internal class OpenNotificationActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val route = MessageRoute.parse(intent.dataString)?.copy(
            webxdc = intent.getLongExtra("app", 0).takeIf { it > 9 }, href = intent.getStringExtra("href")
        ) ?: return finish()
        val store = (application as DiguesApplication).store
        store.action {
            try {
                store.awaitStarted()
                val message = store.client.getMessage(route.message)
                require(message.chatId == route.chat.chatId)
                if (store.accountId != route.account) store.switchTo(route.account)
                store.pendingNotice = route
            } finally {
                if (!isFinishing && !isDestroyed) {
                    startActivity(Intent(this@OpenNotificationActivity, MainActivity::class.java)
                        .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP))
                    finish()
                }
            }
        }
    }
}
