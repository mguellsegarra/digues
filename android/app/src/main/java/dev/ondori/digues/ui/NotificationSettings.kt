package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import dev.ondori.digues.R
import android.Manifest.permission.POST_NOTIFICATIONS
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import android.content.Intent
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import dev.ondori.digues.notifications.canNotify

@Composable
internal fun RequestNotifications() {
    val store = LocalStore.current
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        if (allowed) store.notifications.syncConnection()
    }
    LaunchedEffect(store.options.notifications) {
        if (Build.VERSION.SDK_INT >= 33 && store.options.notifications && !store.options.notificationPrompted) {
            store.update { it.copy(notificationPrompted = true) }
            if (!store.app.canNotify()) launcher.launch(POST_NOTIFICATIONS)
        }
    }
}

@Composable
internal fun NotificationSettings() {
    val store = LocalStore.current
    val context = LocalContext.current
    val settings = store.options
    var granted by remember { mutableStateOf(context.canNotify()) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { granted = context.canNotify() }
    fun system() {
        store.action {
            context.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName))
        }
    }
    SettingsPage(s(R.string.d_notifications)) {
        if (!granted) Section {
            ActionRow(s(R.string.d_notifications_are_off), Icons.Outlined.NotificationsOff,
                s(R.string.d_notifications_are_turned_off_in_system_settings), danger = true, onClick = ::system)
        }
        Section {
            ToggleRow(s(R.string.d_show_notifications), settings.notifications, Icons.Outlined.Notifications) { v ->
                store.update { it.copy(notifications = v) }
                if (v && !granted) system()
            }
        }
        if (settings.notifications) Section(s(R.string.d_messages)) {
            ToggleRow(s(R.string.d_show_preview), settings.notificationPreview, detail = s(R.string.d_sender_and_message_text)) { v ->
                store.update { it.copy(notificationPreview = v) }
            }
            ToggleRow(s(R.string.d_sound), settings.notificationSound) { v -> store.update { it.copy(notificationSound = v) } }
            ToggleRow(s(R.string.d_badge), settings.notificationBadge, detail = s(R.string.d_unread_count_on_the_app_icon)) { v ->
                store.update { it.copy(notificationBadge = v) }
            }
        }
        SettingsContent(load = { id -> config(id, "who_can_call_me", "ui.mute_mentions_if_muted") }) { profile ->
            if (settings.notifications) Section(s(R.string.d_groups)) {
                profile.Toggle("ui.mute_mentions_if_muted", s(R.string.d_replies_in_muted_groups),
                    detail = s(R.string.d_notify_when_someone_replies_to_you), inverted = true)
            }
            Section(s(R.string.d_calls)) {
                SelectRow(s(R.string.d_who_can_call_me), profile["who_can_call_me"] ?: "1",
                    mapOf("0" to s(R.string.d_everybody), "1" to s(R.string.d_my_contacts), "2" to s(R.string.d_nobody))) {
                    profile.set("who_can_call_me", it)
                }
            }
            Hint(s(R.string.d_everybody_includes_people_whose_chat_you_haven_t_accepted_yet))
        }
        Section {
            ActionRow(s(R.string.d_system_settings), Icons.Outlined.Settings, trailing = {
                Icon(Icons.AutoMirrored.Outlined.OpenInNew, null, tint = secondary, modifier = Modifier.size(19.dp))
            }, onClick = ::system)
            ToggleRow(s(R.string.d_background_updates), settings.background, Icons.Outlined.Sync,
                s(R.string.android_background_connection)) { v -> store.update { it.copy(background = v) } }
        }
        SettingsContent(load = { id -> client.listTransports(id).map { it.addr.substringAfterLast('@') }.distinct() }) { relays ->
            Section(s(R.string.d_active_relays)) {
                for (address in relays) ActionRow(address, Icons.Outlined.Dns)
            }
            Hint(s(R.string.android_relay_delivery))
        }
    }
}
