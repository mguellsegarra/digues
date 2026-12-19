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
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.res.pluralStringResource
import dev.ondori.digues.media.*

private val StorageKind.label get() = when (this) {
    StorageKind.Media -> R.string.d_photos_and_videos
    StorageKind.Audio -> R.string.d_audio
    StorageKind.Files -> R.string.d_files
    StorageKind.Apps -> R.string.d_apps
    StorageKind.Messages -> R.string.d_messages
    StorageKind.Cache -> R.string.d_cache
}

private val StorageKind.tint get() = when (this) {
    StorageKind.Media -> Color(0xFF58A8ED)
    StorageKind.Audio -> Color(0xFF9F79E8)
    StorageKind.Files -> Color(0xFF61C752)
    StorageKind.Apps -> Color(0xFFE05356)
    StorageKind.Messages -> Color(0xFF327FE5)
    StorageKind.Cache -> Color(0xFFEBA52D)
}

@Composable
internal fun StorageScreen() {
    val nav = LocalNav.current
    val store = LocalStore.current
    val account = nav.accountId
    val model = remember(account) { StorageController(store, account) }
    var page by rememberSaveable(account) { mutableStateOf<String?>(null) }
    LaunchedEffect(model) { model.observe() }
    BackHandler(page != null) { page = null }
    AnimatedContent(page, label = "storage") { detail ->
        when {
            detail != null -> StorageItems(model, detail) { page = null }
            else -> StorageOverview(model) { page = it }
        }
    }
}

@Composable
private fun StorageOverview(model: StorageController, open: (String) -> Unit) {
    val nav = LocalNav.current
    val usage = model.usage
    Column(Modifier.fillMaxSize().background(colors.background)) {
        Header(s(R.string.d_storage), nav::back, LocalStore.current.profile?.name)
        LazyColumn(Modifier.fillMaxSize().navigationBarsPadding(), contentPadding = PaddingValues(bottom = 26.dp)) {
            item("chart") { StorageChart(usage) }
            if (model.failed) item("error") {
                ActionRow(s(R.string.d_couldn_t_check_storage_for_this_profile), Icons.Outlined.Refresh, s(R.string.d_retry),
                    onClick = model::refresh)
            }
            item("breakdown") {
                Section {
                    for (kind in StorageKind.entries) {
                        val bytes = usage?.sizes?.get(kind)
                        val canOpen = kind != StorageKind.Cache && kind != StorageKind.Messages && (bytes ?: 0L) > 0
                        Row(Modifier.fillMaxWidth().clickable(enabled = canOpen) { open(kind.name) }
                            .heightIn(min = 48.dp).padding(horizontal = 18.dp, vertical = 7.dp),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                            Box(Modifier.size(12.dp).background(kind.tint, CircleShape))
                            Text(s(kind.label), Modifier.weight(1f), color = ink, fontSize = 16.sp)
                            if (bytes != null) Text(displayBytes(bytes), fontSize = 15.sp, color = if (canOpen) accent else secondary)
                        }
                    }
                    val canClear = (usage?.sizes?.get(StorageKind.Cache) ?: 0) > 0 && !model.busy
                    TextButton(onClick = model::clear, enabled = canClear, modifier = Modifier.fillMaxWidth()) {
                        Text(s(R.string.d_clear_cache), fontSize = 16.sp)
                    }
                }
                Hint(s(R.string.d_link_previews_and_other_temporary_files_for_all_profiles_your_messages_aecc1a54))
                RetentionSettings()
            }
            if (usage?.chats?.isNotEmpty() == true) {
                item("chats") { Section(s(R.string.d_chats)) {} }
                items(usage.chats, key = { it.first.id }) { (chat, size) ->
                    val canOpen = !chat.isDeviceTalk && !chat.isSelfTalk
                    Row(Modifier.fillMaxWidth().background(colors.surface)
                        .clickable { if (canOpen) open(chat.id.toString()) else nav.chat(chat.id) }
                        .padding(horizontal = 16.dp, vertical = 7.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Avatar(chat.name, chat.color, chat.avatarPath, 44.dp)
                        Text(chat.name, Modifier.weight(1f), fontSize = 16.sp, color = ink, maxLines = 2,
                            overflow = TextOverflow.Ellipsis)
                        Text(displayBytes(size), fontSize = 15.sp, color = secondary)
                    }
                }
            }
        }
    }
}

@Composable
private fun StorageChart(usage: StorageUsage?) {
    val total = usage?.total ?: 0
    val reduced = LocalStore.current.power.reduceMotion
    val progress = remember { Animatable(if (reduced) 1f else 0f) }
    LaunchedEffect(usage != null) { if (usage != null) progress.animateTo(1f, tween(650, easing = EaseOut)) }
    val tracks = usage?.sizes.orEmpty().filterValues { it > 0 }
    val track = colors.outlineVariant
    Box(Modifier.fillMaxWidth().background(colors.surface).height(200.dp), contentAlignment = Alignment.Center) {
        Canvas(Modifier.size(172.dp)) {
            val width = 38.dp.toPx()
            val origin = Offset(width / 2, width / 2)
            val bounds = Size(size.width - width, size.height - width)
            drawCircle(track, bounds.width / 2, style = Stroke(width))
            var start = -90f
            for ((kind, bytes) in tracks) {
                val angle = progress.value * 360f * bytes / total
                val gap = if (tracks.size == 1) 0f else minOf(1.75f, angle * .35f)
                drawArc(kind.tint, start + gap / 2f, angle - gap, false, origin, bounds, style = Stroke(width))
                start += angle
            }
        }
        if (usage != null) {
            val value = displayBytes(total)
            Column(Modifier.widthIn(max = 78.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(value, fontSize = 26.sp, color = ink, maxLines = 1, fontWeight = FontWeight.SemiBold,
                    autoSize = TextAutoSize.StepBased(10.sp, 26.sp))
                Text(s(R.string.d_total), fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, color = secondary)
            }
        } else Busy(Modifier.size(34.dp))
    }
}

@Composable
private fun StorageItems(model: StorageController, page: String, back: () -> Unit) {
    val nav = LocalNav.current
    val usage = model.usage
    val chatId = page.toLongOrNull()
    val kind = StorageKind.entries.firstOrNull { it.name == page }
    val chat = usage?.chats?.firstOrNull { it.first.id == chatId }?.first
    val items = remember(usage, page) { usage?.review(kind, chatId).orEmpty() }
    var selected by remember(page) { mutableStateOf(emptySet<MessageKey>()) }
    var confirming by remember { mutableStateOf<List<StorageItem>?>(null) }
    val choosing = selected.isNotEmpty()
    val picked = remember(selected, items) { items.filter { it.file.key in selected } }
    val cancel = { selected = emptySet<MessageKey>() }
    val returnAction = if (choosing) cancel else back
    LaunchedEffect(items) { selected = selected.intersect(items.map { it.file.key }.toSet()) }
    BackHandler(choosing) { cancel() }
    Column(Modifier.fillMaxSize()) {
        Header(if (choosing) picked.size.toString() else chat?.name ?: s(kind?.label ?: R.string.d_storage), returnAction) {
            if (choosing) {
                val all = picked.size == items.size
                Tool(Icons.Outlined.SelectAll, if (all) R.string.d_deselect_all else R.string.d_select_all) {
                    selected = if (all) emptySet() else items.map { it.file.key }.toSet()
                }
            } else if (items.isNotEmpty()) TextButton(onClick = { selected = items.map { it.file.key }.toSet() }) {
                Text(s(R.string.d_select_all))
            }
        }
        if (model.failed) ActionRow(s(R.string.d_couldn_t_load_items), Icons.Outlined.Refresh, s(R.string.d_retry),
            onClick = model::refresh)
        when {
            usage == null && !model.failed -> Busy()
            items.isEmpty() -> EmptyLabel(s(R.string.d_nothing_to_delete) + "\n" +
                s(R.string.d_saved_messages_and_stickers_aren_t_listed))
            else -> LazyColumn(Modifier.weight(1f), contentPadding = WindowInsets.navigationBars.asPaddingValues()) {
                items(items, key = { it.file.key.messageId }) { item ->
                    val file = item.file
                    val checked = file.key in selected
                    val toggle = { selected = if (checked) selected - file.key else selected + file.key }
                    Row(Modifier.fillMaxWidth().background(if (checked) accent.copy(.1f) else colors.surface)
                        .combinedClickable(enabled = !model.busy, onLongClick = toggle, onClick = {
                            if (choosing) toggle() else nav.chat(item.chat.id, file.key.messageId)
                        }).padding(horizontal = 16.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        StorageThumbnail(file)
                        Column(Modifier.weight(1f)) {
                            Text(file.name ?: s(file.kind.label), maxLines = 1, overflow = TextOverflow.Ellipsis,
                                fontSize = 16.sp, fontWeight = FontWeight.Medium, color = ink)
                            Text(item.chat.name, maxLines = 1, overflow = TextOverflow.Ellipsis, fontSize = 14.sp, color = secondary)
                        }
                        Text(displayBytes(file.bytes), fontSize = 14.sp, color = secondary)
                        Checkbox(checked, onCheckedChange = { toggle() }, enabled = !model.busy)
                    }
                }
            }
        }
        if (picked.isNotEmpty()) {
            val label = pluralStringResource(R.plurals.d_delete_count_items, picked.size, picked.size)
            TextButton(onClick = { confirming = picked }, enabled = !model.busy,
                modifier = Modifier.fillMaxWidth().navigationBarsPadding().heightIn(min = 52.dp)) {
                Text(label + " · " + displayBytes(picked.sumOf { it.file.bytes }), fontSize = 16.sp, color = colors.error)
            }
        }
    }
    confirming?.let { confirmed ->
        val count = confirmed.size
        val title = pluralStringResource(R.plurals.d_delete_count_items_f1f353bf, count, count)
        val warning = s(R.string.android_confirm_delete_attachments) + "\n\n" +
            s(R.string.d_messages_deleted_now_count, confirmed.sumOf { it.messages.size })
        Confirm(title, s(R.string.d_delete), { confirming = null }, warning, true) {
            model.delete(confirmed, chatId)
        }
    }
}

@Composable
private fun StorageThumbnail(file: StoredAttachment) {
    val preview by produceState<MediaFile?>(null, file.key) {
        if (file.kind == StorageKind.Media)
            value = optional { MediaCache.describe(file.key.accountId, file.path, file.type) }
    }
    Box(Modifier.size(48.dp).clip(RoundedCornerShape(8.dp)).background(file.kind.tint.copy(.16f)),
        contentAlignment = Alignment.Center) {
        when (val image = preview) {
            null -> Icon(when (file.kind) {
                StorageKind.Media -> Icons.Outlined.Photo
                StorageKind.Audio -> Icons.Outlined.AudioFile
                StorageKind.Apps -> Icons.Outlined.Widgets
                else -> Icons.Outlined.Description
            }, null, tint = file.kind.tint)
            else -> MediaImage(image, Modifier.fillMaxSize(), max = 160, animate = false)
        }
    }
}

