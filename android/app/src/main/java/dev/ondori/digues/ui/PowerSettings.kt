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
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.style.TextAlign
import androidx.core.content.ContextCompat
import kotlin.math.roundToInt

@Composable
internal fun ObserveBattery() {
    val store = LocalStore.current
    if (store.options.powerThreshold !in 1..99) return
    DisposableEffect(store) {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action != Intent.ACTION_BATTERY_CHANGED) return
                store.battery = PowerSaving.percent(intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1),
                    intent.getIntExtra(BatteryManager.EXTRA_SCALE, 0))
            }
        }
        val value = ContextCompat.registerReceiver(store.app, receiver, IntentFilter(Intent.ACTION_BATTERY_CHANGED),
            ContextCompat.RECEIVER_NOT_EXPORTED)
        if (value != null) receiver.onReceive(store.app, value)
        onDispose { store.app.unregisterReceiver(receiver) }
    }
}

@Composable
internal fun PowerSettings() {
    val store = LocalStore.current
    val opts = store.options
    val threshold = opts.powerThreshold
    val power = store.power
    val enabled = !power.active
    val title = s(R.string.d_power_saving_mode)
    val below = when (threshold) {
        0 -> s(R.string.d_never)
        100 -> s(R.string.d_always)
        else -> s(R.string.d_when_below_count, threshold)
    }
    val help = when (threshold) {
        0 -> s(R.string.d_power_saving_never_turns_on_by_itself)
        100 -> s(R.string.d_the_features_below_are_always_off)
        else -> s(R.string.d_turns_off_the_features_below_when_your_battery_is_under_count, threshold)
    }
    SettingsPage(s(R.string.d_power_saving)) {
        Section {
            Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp).padding(top = 14.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = accent)
                    Text(s(if (power.active) R.string.d_on else R.string.d_off),
                        Modifier.background(accent.copy(.15f), RoundedCornerShape(4.dp)).padding(horizontal = 6.dp, vertical = 2.dp),
                        fontSize = 12.sp, lineHeight = 14.sp, color = accent, fontWeight = FontWeight.Medium)
                }
                Row(Modifier.fillMaxWidth().padding(top = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(s(R.string.d_never), Modifier.weight(1f), fontSize = 13.sp, color = secondary)
                    Text(below, color = ink, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                    if (threshold in 1..99) Icon(Icons.Outlined.Battery2Bar, null, Modifier.size(19.dp), tint = colors.error)
                    Text(s(R.string.d_always), Modifier.weight(1f), textAlign = TextAlign.End, fontSize = 13.sp, color = secondary)
                }
                SliderTrack(title, threshold.toFloat(), 0f..100f, 19) { value ->
                    val level = (value / 5).roundToInt() * 5
                    if (level != store.options.powerThreshold) store.update { it.copy(powerThreshold = level) }
                }
            }
        }
        Box {
            Text(s(R.string.d_turns_off_the_features_below_when_your_battery_is_under_count, 95),
                Modifier.alpha(0f).clearAndSetSemantics {}.padding(horizontal = 18.dp, vertical = 8.dp),
                fontSize = 14.sp, lineHeight = 19.sp)
            Hint(help)
        }
        Section(s(R.string.d_battery_heavy_features)) {
            Column(Modifier.alpha(if (enabled) 1f else .60f)) {
                ToggleRow(s(R.string.d_autoplay_videos), power.videos, Icons.Outlined.Videocam,
                    s(R.string.d_play_a_video_as_soon_as_you_open_it), enabled) { value -> store.update { it.copy(autoPlayVideos = value) } }
                ToggleRow(s(R.string.d_autoplay_gifs), power.gifs, Icons.Outlined.GifBox,
                    s(R.string.d_play_gifs_in_chats_and_in_gif_search), enabled) { value -> store.update { it.copy(autoPlay = value) } }
                ToggleRow(s(R.string.d_sticker_animations), power.stickers, Icons.Outlined.Mood,
                    s(R.string.d_play_animated_stickers_in_chats), enabled) { value -> store.update { it.copy(animateStickers = value) } }
                ToggleRow(s(R.string.d_interface_effects), !power.reduceMotion, Icons.Outlined.AutoAwesome,
                    s(R.string.d_spoilers_message_menus_and_the_composer), enabled) { value -> store.update { it.copy(reduceMotion = !value) } }
                ToggleRow(s(R.string.d_preload_media), power.preload, Icons.Outlined.Image,
                    s(R.string.d_link_previews_and_nearby_videos), enabled) { value -> store.update { it.copy(preloadMedia = value) } }
            }
        }
    }
}
