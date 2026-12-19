// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.tween
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Label
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import dev.ondori.digues.R
import dev.ondori.digues.domain.*

private val FolderPreset.labels get() = when (this) {
    FolderPreset.Unread -> R.string.d_unread to R.string.d_new_messages_from_all_chats
    FolderPreset.Personal -> R.string.d_personal to R.string.d_only_messages_from_personal_chats
    FolderPreset.Active -> R.string.d_unmuted to R.string.d_only_messages_from_unmuted_chats
    FolderPreset.Muted -> R.string.d_muted to R.string.d_only_messages_from_muted_chats
}

@Composable
internal fun FoldersScreen() {
    val nav = LocalNav.current
    val store = LocalStore.current
    val account = nav.accountId
    val profile = store.options.profile(account)
    val folders = profile.folders
    val requested = nav.current.argument
    val list = rememberLazyListState()
    var selected by remember(account, requested) { mutableStateOf(folders.find { it.id == requested }) }
    var deleting by remember(account) { mutableStateOf<Folder?>(null) }
    selected?.let { original ->
        FolderEditor(original, { selected = null }) { draft ->
            val latest = store.options.profile(account).folders.find { it.id == draft.id }
            if (account != store.accountId || latest != original.takeIf { it.title.isNotEmpty() }) {
                store.error = R.string.d_couldn_t_save
                return@FolderEditor
            }
            store.updateProfile(account) { current ->
                val updated = if (latest != null) {
                    current.folders.map { if (it.id == draft.id) draft else it }
                } else current.folders + draft
                current.copy(folders = updated)
            }
            selected = null
        }
        return
    }

    var pickFor by rememberSaveable { mutableStateOf<Long?>(null) }
    val directory = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        val id = pickFor
        pickFor = null
        if (id != null && id == account && uri != null) store.folderSync.select(id, uri)
    }
    val tabs = remember(folders, profile.allChatsPosition) { profile.folderOrder.associateBy { it?.id ?: "main" } }
    val ids = remember(tabs, profile.allChatsPosition, folders) { tabs.keys.toList() }
    val haptic = LocalHapticFeedback.current
    val drag = remember(account, list, ids, haptic) {
        RowOrder(account, list, ids, 1, { haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove) }) { after ->
            val current = store.options.profile(account)
            val changed = current.reorderFolders(ids, after)
            if (account != store.accountId || changed == current) false
            else {
                store.updateProfile(account) { changed }
                true
            }
        }
    }
    LaunchedEffect(drag, drag.moving) { if (drag.moving != null) drag.autoScroll() }
    val presets = remember(folders) { FolderPreset.entries.filter { option -> folders.none { it.preset == option.key } } }
    val motion = !store.power.reduceMotion
    Column(Modifier.fillMaxSize().navigationBarsPadding().background(colors.background)) {
        Header(s(R.string.d_chat_folders), nav::back)
        LazyColumn(Modifier.fillMaxSize(), state = list, contentPadding = PaddingValues(bottom = 24.dp)) {
            item("create") {
                if (folders.isEmpty()) Hint(s(R.string.d_create_folders_for_different_groups_of_chats_and_quickly_switch_betwee_4722131f))
                Column(Modifier.fillMaxWidth().background(colors.surface)) {
                    SectionTitle(s(R.string.d_folders))
                    FolderAddButton(R.string.d_create_a_folder, Icons.Outlined.CreateNewFolder) { selected = Folder("") }
                }
            }
            if (folders.isNotEmpty()) items(drag.preview ?: ids, key = { it }) { id ->
                val modifier = when {
                    drag.moving?.id == id -> Modifier.draggedRow(drag, id)
                    !motion -> Modifier
                    else -> Modifier.animateItem(placementSpec = tween(180, easing = EaseOut))
                }
                FolderLine(tabs.getValue(id), id, drag, modifier, edit = { selected = it }, delete = { deleting = it })
            }
            item("tags") {
                Section {
                    ToggleRow(s(R.string.d_show_folder_tags), profile.showTags, Icons.AutoMirrored.Outlined.Label) { v ->
                        store.updateProfile(account) { it.copy(showTags = v) }
                    }
                }
                Hint(s(R.string.d_display_folder_names_for_each_chat_in_the_chat_list))
            }
            if (presets.isNotEmpty()) item("presets") {
                Column(Modifier.fillMaxWidth().background(colors.surface)) {
                    SectionTitle(s(R.string.d_recommended_folders))
                    for (preset in presets) {
                        val (name, subtitle) = preset.labels
                        val label = s(name)
                        ActionRow(label, Icons.Outlined.FolderOpen, s(subtitle), trailing = {
                            Icon(Icons.Outlined.Add, s(R.string.d_add), tint = accent)
                        }) { store.updateProfile(account) { preset.addTo(it, label) } }
                    }
                }
            }
            item("sync") {
                FolderSyncRow(account, profile.folderSync != null) { enabled ->
                    if (enabled) store.action(R.string.android_folder_sync_failed) {
                        pickFor = account
                        directory.launch(null)
                    } else store.folderSync.select(account, null)
                }
            }
        }
    }
    deleting?.let { folder ->
        Confirm(s(R.string.d_delete_folder), s(R.string.d_delete), { deleting = null }, folder.title, danger = true) {
            store.updateProfile(account) { if (folder in it.folders) it.withoutFolder(folder.id) else it }
            deleting = null
        }
    }
}

@Composable
private fun FolderLine(
    folder: Folder?, id: String, drag: RowOrder<String>, modifier: Modifier,
    edit: (Folder) -> Unit, delete: (Folder) -> Unit
) {
    var menu by remember { mutableStateOf(false) }
    val ordinal = drag.initial.indexOf(id)
    Column(modifier.fillMaxWidth().background(colors.surface).moveRow(drag, id, leading = true)) {
        HorizontalDivider(Modifier.padding(start = 64.dp), thickness = Dp.Hairline, color = colors.outlineVariant)
        Row(Modifier.fillMaxWidth().heightIn(min = 52.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.padding(start = 7.dp, end = 9.dp).size(48.dp), contentAlignment = Alignment.Center) {
                Icon(painterResource(R.drawable.list_reorder), s(R.string.d_reorder), modifier = Modifier.size(23.dp), tint = secondary)
            }
            val tap = if (folder == null) Modifier else Modifier.clickable { edit(folder) }
            Row(Modifier.weight(1f).then(tap).heightIn(min = 52.dp).padding(vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                val swatch = FolderTint.entries.find { it.day.toInt() == folder?.color }
                if (swatch != null) Spacer(Modifier.size(12.dp).background(swatch.color(dark), CircleShape))
                Text(folder?.title ?: s(R.string.d_all_chats), color = ink, fontSize = 16.sp, lineHeight = 21.sp,
                    maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
            Box(Modifier.padding(end = 4.dp)) {
                Tool(Icons.Outlined.MoreVert, R.string.d_more, tint = secondary) { menu = true }
                DropdownMenu(menu, { menu = false }, shape = RoundedCornerShape(18.dp), containerColor = colors.surface) {
                    if (folder != null) DropdownMenuItem(text = { Text(s(R.string.d_edit_folder)) },
                        leadingIcon = { Icon(Icons.Outlined.Edit, null) }, onClick = { menu = false; edit(folder) })
                    if (ordinal > 0) DropdownMenuItem(text = { Text(s(R.string.d_move_up)) },
                        leadingIcon = { Icon(Icons.Outlined.ArrowUpward, null) }, onClick = { menu = false; drag.step(ordinal, -1) })
                    if (ordinal < drag.initial.lastIndex) DropdownMenuItem(text = { Text(s(R.string.d_move_down)) },
                        leadingIcon = { Icon(Icons.Outlined.ArrowDownward, null) }, onClick = { menu = false; drag.step(ordinal, 1) })
                    if (folder != null) DropdownMenuItem(text = { Text(s(R.string.d_delete_folder), color = colors.error) },
                        leadingIcon = { Icon(Icons.Outlined.DeleteOutline, null, tint = colors.error) },
                        onClick = { menu = false; delete(folder) })
                }
            }
        }
    }
}

@Composable
internal fun FolderAddButton(label: Int, image: androidx.compose.ui.graphics.vector.ImageVector, action: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = action).heightIn(min = 52.dp).padding(horizontal = 19.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(21.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(image, null, Modifier.size(24.dp), tint = accent)
        Text(s(label), color = accent, fontSize = 16.sp, lineHeight = 21.sp)
    }
}

@Composable
private fun FolderSyncRow(account: Long, enabled: Boolean, change: (Boolean) -> Unit) {
    val store = LocalStore.current
    val offline = store.options.offline
    val status = store.folderSync.status?.takeIf { it.accountId == account }
    Section {
        ToggleRow(s(R.string.android_folder_sync), enabled, Icons.Outlined.CloudSync, toggle = change)
        if (enabled) {
            val label = when {
                offline -> s(R.string.d_offline)
                status?.failed == true -> s(R.string.d_retry)
                else -> s(R.string.android_folder_sync_now)
            }
            val locale = appLocale()
            val detail = status?.syncedAt?.takeUnless { offline }?.let { time ->
                val stamp = remember(time, locale) {
                    DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT).withLocale(locale)
                        .withZone(ZoneId.systemDefault()).format(Instant.ofEpochMilli(time))
                }
                s(R.string.android_folder_synced, stamp)
            }
            HorizontalDivider(Modifier.padding(start = 60.dp), thickness = Dp.Hairline, color = colors.outlineVariant)
            ActionRow(label, Icons.Outlined.Refresh, detail, trailing = {
                if (!offline && status?.syncedAt == null && status?.failed != true)
                    CircularProgressIndicator(Modifier.size(20.dp), color = accent, strokeWidth = 2.dp)
            }, onClick = if (offline) null else ({ store.folderSync.retry(account) }))
        }
    }
    Hint(s(if (enabled && status?.failed == true) R.string.android_folder_sync_failed else R.string.android_folder_sync_info))
}

