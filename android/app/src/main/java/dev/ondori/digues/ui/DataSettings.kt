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
import android.text.format.Formatter
import androidx.compose.runtime.saveable.rememberSaveable

@Composable
internal fun displayBytes(size: Long): String {
    val context = LocalContext.current
    val locale = appLocale()
    return remember(size, locale) { Formatter.formatShortFileSize(context, size) }
}

@Composable
internal fun DataSettings() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val id = nav.accountId
    var total by rememberSaveable(id) { mutableStateOf<Long?>(null) }
    LaunchedEffect(id) {
        val bytes = optional { store.client.rpc<Long>("get_account_file_size", id) + store.cacheSize() }
        if (isActive && id == store.accountId && bytes != null) total = bytes
    }
    SettingsPage(s(R.string.d_data_and_storage)) {
        Section {
            ActionRow(s(R.string.d_storage), Icons.Outlined.Storage, trailing = {
                total?.let { Text(displayBytes(it), color = accent, fontSize = 15.sp) }
            }) { nav.go(Screen.Storage) }
        }
        SettingsContent(load = { account ->
            config(account, "download_limit", "media_quality").also { result ->
                require((result["download_limit"] ?: "0").toLong() >= 0L)
                require((result["media_quality"] ?: "0") in setOf("0", "1"))
            }
        }) { cfg ->
            val limit = (cfg["download_limit"] ?: "0").toLong()
            val choices = (listOf(0L, 160L shl 10, 640L shl 10, 5L shl 20, 25L shl 20) + limit).distinct().sorted()
            val labels = linkedMapOf<Long, String>()
            for (bytes in choices) {
                val label = when {
                    bytes == 0L -> s(R.string.d_any_size)
                    else -> s(R.string.d_up_to_arg, binarySize(bytes))
                }
                labels[bytes] = label
            }
            Section(s(R.string.d_downloads)) {
                SelectRow(s(R.string.d_auto_download), limit, labels, Icons.Outlined.Download) {
                    cfg.set("download_limit", it.toString())
                }
            }
            Hint(s(R.string.d_messages_over_the_limit_show_a_download_button))
            Section(s(R.string.d_sending)) {
                SelectRow(s(R.string.d_media_quality), cfg["media_quality"] ?: "0",
                    mapOf("0" to s(R.string.d_balanced), "1" to s(R.string.d_save_data)), Icons.Outlined.Photo) {
                    cfg.set("media_quality", it)
                }
                SelectRow(s(R.string.d_video_quality), store.options.compression,
                    mapOf("standard" to s(R.string.d_standard), "high" to s(R.string.d_high),
                        "original" to s(R.string.d_original)), Icons.Outlined.Videocam) { choice ->
                    store.update { it.copy(compression = choice) }
                }
            }
            Hint(s(R.string.d_save_data_sends_smaller_photos_to_use_less_data_videos_and_voice_messa_a35f6c64))
        }
    }
}

@Composable
private fun binarySize(bytes: Long): String {
    val locale = appLocale()
    return remember(bytes, locale) {
        val unit = when {
            bytes >= (1L shl 20) -> android.icu.util.MeasureUnit.MEGABYTE to 1L.shl(20)
            bytes >= (1L shl 10) -> android.icu.util.MeasureUnit.KILOBYTE to 1024L
            else -> android.icu.util.MeasureUnit.BYTE to 1L
        }
        android.icu.text.MeasureFormat.getInstance(locale, android.icu.text.MeasureFormat.FormatWidth.SHORT)
            .format(android.icu.util.Measure(bytes.toDouble() / unit.second, unit.first))
    }
}

@Composable
internal fun RetentionSettings() {
    val store = LocalStore.current
    val account = LocalNav.current.accountId
    SettingsContent(load = { id ->
        config(id, "delete_device_after").also { require((it["delete_device_after"] ?: "0").toLong() >= 0) }
    }) { config ->
        val current = (config["delete_device_after"] ?: "0").toLong()
        val ages = linkedMapOf(0L to s(R.string.d_never), 3600L to s(R.string.d_after_1_hour),
            86400L to s(R.string.d_after_1_day), 604800L to s(R.string.d_after_1_week),
            3024000L to s(R.string.d_after_5_weeks), 31536000L to s(R.string.d_after_1_year))
        if (current !in ages) ages[current] = durationLabel(current)
        var pending by remember(account, current) { mutableStateOf<Long?>(null) }
        Section {
            SelectRow(s(R.string.d_delete_old_messages), current, ages, Icons.Outlined.AutoDelete) { value ->
                if (warnBeforeDelete(current, value)) pending = value
                else config.set("delete_device_after", value.toString())
            }
        }
        Hint(s(R.string.android_retention))
        pending?.let { seconds ->
            var ready by remember(seconds) { mutableStateOf(false) }
            var count by remember(seconds) { mutableStateOf<Long?>(null) }
            LaunchedEffect(seconds) {
                count = optional { store.client.rpc("estimate_auto_deletion_count", account, false, seconds) }
                ensureActive()
                ready = true
            }
            if (ready) {
                val warning = listOfNotNull(ages[seconds], s(R.string.android_retention),
                    count?.let { s(R.string.d_messages_deleted_now_count, it) }).joinToString("\n\n")
                Confirm(s(R.string.d_delete_old_messages_c1964331), s(R.string.d_delete), { pending = null }, warning, true) {
                    config.set("delete_device_after", seconds.toString())
                }
            } else LinearProgressIndicator(Modifier.fillMaxWidth())
        }
    }
}
