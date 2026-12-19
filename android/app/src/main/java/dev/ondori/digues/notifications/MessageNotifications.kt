package dev.ondori.digues.notifications

import android.Manifest.permission.POST_NOTIFICATIONS
import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationCompat.MessagingStyle
import androidx.core.app.Person
import androidx.core.app.RemoteInput
import androidx.core.graphics.drawable.IconCompat
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import dev.ondori.digues.media.MediaCache
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel

internal fun Context.canNotify(): Boolean =
    (Build.VERSION.SDK_INT < 33 || checkSelfPermission(POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) &&
        getSystemService(NotificationManager::class.java)?.areNotificationsEnabled() == true

internal class MessageNotifications(private val store: AppStore) {
    private val context get() = store.app
    private val manager get() = requireNotNull(context.getSystemService(NotificationManager::class.java))
    private val client get() = store.client
    private val waiting = linkedMapOf<MessageKey, CoreEvent>()
    private val wake = Channel<Unit>(Channel.CONFLATED)
    private var working: Job? = null
    private var active: ChatKey? = null
    private var lastSound: Long? = null
    private var connectionRequested = false

    init {
        store.scope.launch {
            for (signal in wake) {
                while (waiting.isNotEmpty()) {
                    val (key, event) = waiting.entries.first()
                    waiting.remove(key)
                    active = ChatKey(key.accountId, event.chatId ?: continue)
                    working = launch { optional { show(event, key) } }
                    working?.join()
                    working = null
                    active = null
                }
            }
        }
    }

    private val enabled get() = !store.foreground && store.options.notifications && context.canNotify()

    fun receive(event: CoreEvent) {
        if (event.overflow) {
            clear()
            return
        }
        val chat = ChatKey(event.contextId, event.chatId ?: return)
        when (event.kind) {
            "IncomingMsg", "IncomingWebxdcNotify" -> {
                if (!enabled) return
                val key = MessageKey(chat.accountId, event.msgId ?: return)
                if (waiting.size >= 128 && !waiting.containsKey(key)) waiting.remove(waiting.keys.first())
                waiting[key] = event
                wake.trySend(Unit)
            }
            "MsgsNoticed" -> store.action {
                if (optional { client.getFreshMsgCnt(chat) } == 0) dismiss(chat)
            }
            "ChatDeleted" -> dismiss(chat)
            "MsgDeleted" -> event.msgId?.let { deleted ->
                waiting.remove(MessageKey(event.contextId, deleted))
                dismissIfCurrent(MessageRoute(chat, deleted))
            }
        }
    }

    fun dismiss(chat: ChatKey) {
        waiting.entries.removeAll { (key, event) -> key.accountId == chat.accountId && event.chatId == chat.chatId }
        if (active == chat) working?.cancel()
        manager.cancel("chat/${chat.accountId}/${chat.chatId}", NOTIFICATION)
    }

    fun dismissIfCurrent(route: MessageRoute) {
        val existing = manager.activeNotifications.firstOrNull { it.id == NOTIFICATION && it.tag == route.tag }
        if (existing?.notification?.extras?.getLong(LAST) == route.messageId) manager.cancel(route.tag, NOTIFICATION)
    }

    fun clear(account: Long? = null) {
        waiting.keys.removeAll { account == null || it.accountId == account }
        if (account == null || active?.accountId == account) working?.cancel()
        for (notice in manager.activeNotifications) {
            if (notice.id == NOTIFICATION && (account == null || notice.tag?.startsWith("chat/$account/") == true)) {
                manager.cancel(notice.tag, notice.id)
            }
        }
    }

    fun syncConnection() {
        val wanted = store.started && store.accountId != null && store.options.background && !store.options.offline
        if (!wanted && connectionRequested) {
            connectionRequested = false
            context.stopService(Intent(context, MessageService::class.java))
        } else if (wanted && !connectionRequested && store.foreground) {
            try {
                context.startForegroundService(Intent(context, MessageService::class.java))
                connectionRequested = true
            } catch (_: RuntimeException) {
                store.error = R.string.d_something_went_wrong
            }
        }
    }

    fun serviceStopped() { connectionRequested = false }

    private suspend fun sender(key: MessageKey, event: CoreEvent, message: ChatMessage, chat: ChatInfo): Person {
        val from = event.contactId
        val contact = if (from != null && from != message.fromId) client.getContact(key.accountId, from) else message.sender
        val name = if (contact == message.sender) message.senderName else contact.displayName
        val result = Person.Builder().setName(name.ifBlank { chat.name }).setKey("${key.accountId}/${contact.id}")
        contact.profileImage?.let { path ->
            optional {
                val file = MediaCache.describe(key.accountId, path, "Image") ?: return@optional
                MediaCache.thumbnail(file, 96)?.let { result.setIcon(IconCompat.createWithAdaptiveBitmap(it)) }
            }
        }
        return result.build()
    }

    @SuppressLint("MissingPermission")
    private suspend fun show(event: CoreEvent, key: MessageKey) {
        if (!enabled) return
        val profile = store.profiles.firstOrNull { it.id == key.accountId } ?: return
        val chatKey = ChatKey(key.accountId, event.chatId ?: return)
        val chat = client.getFullChatById(chatKey)
        val m = client.getMessage(key)
        val appAlert = event.kind == "IncomingWebxdcNotify"
        if (!appAlert && (m.isOutgoing || m.state != 10 || m.viewType == "Call")) return
        val app = if (appAlert && m.viewType == "Webxdc") m.id else m.appParent
        val route = MessageRoute(chatKey, key.messageId, app, event.href ?: m.webxdcHref)
        if (!client.shouldNotify(route, chat, m)) return
        val opts = store.options
        val strings = context.localized(opts.language)
        val hidden = strings.getString(R.string.d_new_message_78f5975a)
        val sound = opts.notificationSound && chat.id !in opts.profile(route.account).silentChats
        val channel = channel(strings, sound, opts.notificationBadge)
        val open = Intent(context, OpenNotificationActivity::class.java).setData(Uri.parse(route.uri))
            .putExtra("app", route.webxdc ?: 0L).putExtra("href", route.href)
        val public = NotificationCompat.Builder(context, channel.id).setSmallIcon(R.drawable.ic_message)
            .setContentTitle(strings.getString(R.string.d_digues)).setContentText(hidden).build()
        val notice = NotificationCompat.Builder(context, channel.id).setSmallIcon(R.drawable.ic_message)
            .setContentIntent(PendingIntent.getActivity(context, 0, open, IMMUTABLE))
            .addExtras(android.os.Bundle().apply { putLong(LAST, route.messageId) })
            .setAutoCancel(true).setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE).setPublicVersion(public)
            .setWhen(System.currentTimeMillis()).setShowWhen(true)
        val count = client.getFreshMsgCnt(chatKey)
        if (!appAlert && count < 1) return
        if (opts.notificationPreview) {
            val info = client.rpc<NotificationInfo>("get_message_notification_info", route.account, key.messageId)
            if (info.id != m.id || info.chatId != chat.id || info.accountId != route.account) return
            val preview = withContext(Dispatchers.Default) {
                notificationExcerpt(event.text ?: info.summaryText).ifBlank { hidden }
            }
            val self = Person.Builder().setName(profile.name.ifBlank { strings.getString(R.string.d_you) }).build()
            val person = sender(key, event, m, chat)
            val group = chat.group || chat.channel
            val style = MessagingStyle(self).setGroupConversation(group)
            if (group) style.conversationTitle = chat.name
            val previous = manager.activeNotifications.firstOrNull { it.id == NOTIFICATION && it.tag == route.tag }
                ?.notification?.let { MessagingStyle.extractMessagingStyleFromNotification(it) }
            previous?.messages?.takeLast((count - 1).coerceIn(0, 6))?.forEach { style.addMessage(it) }
            style.addMessage(preview, System.currentTimeMillis(), person)
            notice.setContentTitle(chat.name).setContentText(preview).setStyle(style)
            if (store.profiles.size > 1) notice.setSubText(profile.name)
            if (chat.allowsReply) {
                val label = strings.getString(R.string.d_reply)
                notice.addAction(NotificationCompat.Action.Builder(0, label, action(route, REPLY))
                    .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY)
                    .addRemoteInput(RemoteInput.Builder(INPUT).setLabel(label).build())
                    .setAuthenticationRequired(true).build())
            }
        } else {
            notice.setContentTitle(strings.getString(R.string.d_digues)).setContentText(hidden)
        }
        if (!appAlert) notice.addAction(NotificationCompat.Action.Builder(0, strings.getString(R.string.d_mark_as_read),
            action(route, READ)).setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_MARK_AS_READ)
            .setAuthenticationRequired(true).build())
        if (!appAlert && client.getMessage(key).state != 10) return
        currentCoroutineContext().ensureActive()
        if (!enabled || store.profiles.none { it.id == route.account } || opts.notificationPreview != store.options.notificationPreview)
            return
        val now = SystemClock.elapsedRealtime()
        if (!sound || lastSound?.let { now - it < 10_000L } == true) notice.setSilent(true)
        else lastSound = now
        manager.notify(route.tag, NOTIFICATION, notice.setNumber(count.coerceAtLeast(1)).build())
    }

    suspend fun replyFailed(route: MessageRoute, text: String): Boolean {
        val saved = store.started && optional {
            client.saveFailedReply(route, text, store.draftFiles) {
                !store.changing && store.profiles.any { it.id == route.account } &&
                    (!store.foreground || route.account != store.accountId)
            }
        } == true
        if (saved) store.refresh()
        optional { showFailure(route, text, saved) }
        return saved
    }

    @SuppressLint("MissingPermission")
    private fun showFailure(route: MessageRoute, text: String, saved: Boolean) {
        if (!context.canNotify() || !store.options.notifications) return
        val current = manager.activeNotifications.firstOrNull { it.id == NOTIFICATION && it.tag == route.tag } ?: return
        if (current.notification.extras.getLong(LAST) != route.messageId) return
        val strings = context.localized(store.options.language)
        val label = strings.getString(R.string.d_reply)
        val failed = strings.getString(R.string.d_reply_not_sent)
        val showText = !saved && store.options.notificationPreview
        val body = when {
            saved -> strings.getString(R.string.d_your_reply_was_saved_as_a_draft)
            showText -> text
            else -> failed
        }
        val builder = NotificationCompat.Builder(context, current.notification.channelId)
            .addExtras(android.os.Bundle().apply { putLong(LAST, route.messageId) })
            .setSmallIcon(R.drawable.ic_message).setContentTitle(if (showText || saved) failed else strings.getString(R.string.d_digues))
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE).setPublicVersion(current.notification.publicVersion)
            .setContentText(body).setContentIntent(current.notification.contentIntent)
            .setAutoCancel(true).setLocalOnly(true).setSilent(true)
        if (showText) builder.setStyle(NotificationCompat.BigTextStyle().bigText(body)).addAction(
            NotificationCompat.Action.Builder(0, label, action(route, REPLY))
                .addRemoteInput(RemoteInput.Builder(INPUT).setLabel(label).build()).setAuthenticationRequired(true).build())
        manager.notify(route.tag, NOTIFICATION, builder.build())
    }

    private fun channel(strings: Context, sound: Boolean, badge: Boolean): NotificationChannel {
        val id = "messages-${if (sound) "alert" else "silent"}-${if (badge) "badge" else "plain"}"
        val title = strings.getString(R.string.d_messages) + " · " +
            strings.getString(if (sound) R.string.d_sound else R.string.d_silent)
        return NotificationChannel(id, title, if (sound) NotificationManager.IMPORTANCE_HIGH else NotificationManager.IMPORTANCE_LOW)
            .apply {
                setShowBadge(badge)
                if (!sound) setSound(null, null)
                manager.createNotificationChannel(this)
            }
    }

    private fun action(route: MessageRoute, type: String): PendingIntent {
        val intent = Intent(context, MessageReceiver::class.java).setAction(type).setData(Uri.parse(route.uri))
        val flags = if (type == REPLY) PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT else IMMUTABLE
        return PendingIntent.getBroadcast(context, 0, intent, flags)
    }

    companion object {
        const val NOTIFICATION = 510
        const val REPLY = "dev.ondori.digues.REPLY"
        const val READ = "dev.ondori.digues.READ"
        const val INPUT = "text"
        private const val LAST = "dev.ondori.digues.messageId"
        private const val IMMUTABLE = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    }
}
