// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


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
import androidx.compose.animation.*
import androidx.compose.animation.core.tween
import androidx.compose.ui.platform.LocalAccessibilityManager
import androidx.compose.ui.semantics.*
import androidx.compose.ui.state.ToggleableState

internal sealed interface ArchiveNotice {
    data class Chat(val key: ChatKey, val name: String, val pinned: Boolean) : ArchiveNotice
    data class Position(val hidden: Boolean) : ArchiveNotice
}

@Composable
internal fun ArchiveUndo(notice: ArchiveNotice?, modifier: Modifier, close: () -> Unit) {
    val store = LocalStore.current
    val timeout = LocalAccessibilityManager.current?.calculateRecommendedTimeoutMillis(
        5_000L, containsIcons = true, containsText = true, containsControls = true) ?: 5_000L
    val motion = !store.power.reduceMotion
    LaunchedEffect(notice, timeout) {
        if (notice != null) {
            delay(timeout)
            close()
        }
    }
    AnimatedVisibility(notice != null, modifier, enter = if (motion)
        slideInVertically(tween(250, easing = EaseOut)) { it } + fadeIn(tween(180)) else EnterTransition.None,
        exit = if (motion) slideOutVertically(tween(180)) { it } + fadeOut(tween(180)) else ExitTransition.None) {
        var previous by remember { mutableStateOf(notice) }
        if (notice != null) SideEffect { previous = notice }
        val value = notice ?: previous ?: return@AnimatedVisibility
        Surface(Modifier.padding(8.dp).widthIn(max = 480.dp).fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite },
            color = colors.inverseSurface, shape = RoundedCornerShape(14.dp), shadowElevation = 4.dp) {
            Row(Modifier.padding(start = 16.dp, end = 6.dp).heightIn(min = 52.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                if (value is ArchiveNotice.Position) {
                    Icon(if (value.hidden) Icons.Outlined.Archive else Icons.Outlined.Info,
                        null, tint = colors.inverseOnSurface)
                    Column(Modifier.weight(1f).padding(end = 10.dp, top = 10.dp, bottom = 10.dp)) {
                        Text(s(if (value.hidden) R.string.d_archive_hidden else R.string.d_archive_pinned),
                            fontWeight = FontWeight.Medium, fontSize = 15.sp, color = colors.inverseOnSurface)
                        Text(s(if (value.hidden) R.string.d_pull_down_to_see_the_archive else R.string.d_swipe_left_on_the_archive_to_hide_it),
                            fontSize = 14.sp, lineHeight = 18.sp, color = colors.inverseOnSurface)
                    }
                } else if (value is ArchiveNotice.Chat) {
                    Icon(Icons.Outlined.Archive, null, tint = colors.inverseOnSurface)
                    Text(s(R.string.d_archived) + " · " + value.name, Modifier.weight(1f), color = colors.inverseOnSurface,
                        fontSize = 15.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    TextButton(onClick = {
                        if (notice == null) return@TextButton
                        close()
                        store.action {
                            val chat = store.client.getBasicChatInfo(value.key)
                            if (chat.archived && chat.id == value.key.chatId && store.accountId == value.key.accountId) {
                                store.client.command("set_chat_visibility", value.key.accountId, value.key.chatId,
                                    if (value.pinned) "Pinned" else "Normal")
                                store.refresh()
                            }
                        }
                    }) {
                        Text(s(R.string.d_undo), fontSize = 14.sp, color = Color(store.options.resolve(!dark).accent ?: diguesAccent(!dark)), fontWeight = FontWeight.Bold)
                    }
                }
            }
        }
    }
}

@Composable
internal fun ArchiveRow(
    data: Dialogs, pull: ArchivePull, hidden: Boolean, visible: State<Float>, enabled: Boolean, folders: Boolean, expanded: Boolean,
    reveal: (Boolean) -> Unit, open: () -> Unit, menu: () -> Unit, change: (Boolean) -> Unit
) {
    val interactive = enabled && (!hidden || pull.revealed)
    val action = if (hidden) SwipeAction(R.string.d_pin_in_chat_list, Icons.Outlined.PushPin, Color(0xFF50AB88))
        else SwipeAction(R.string.d_hide_from_chat_list, Icons.Outlined.VisibilityOff, Color(0xFF5289B4))
    val semantics = if (interactive) Modifier else Modifier.clearAndSetSemantics { }
    Box(Modifier.fillMaxWidth().archiveHeight(pull, hidden, visible).then(semantics)) {
        SwipeRow(null, listOf(action), folders, expanded, reveal, { change(!hidden) },
            enabled = interactive && data.main.isNotEmpty()) {
            val tap = if (interactive) Modifier.combinedClickable(onClick = open, onLongClick = menu) else Modifier
            Row(Modifier.fillMaxWidth().background(colors.surface).then(tap)
                .heightIn(min = 70.dp).padding(start = 11.dp, end = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                Avatar("", "#8495A5", null, 52.dp, icon = Icons.Outlined.Archive)
                Column(Modifier.weight(1f).padding(horizontal = 13.dp, vertical = 6.dp),
                    verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    Text(s(R.string.d_archived_chats), fontSize = 16.sp, lineHeight = 20.sp, fontWeight = FontWeight.Medium)
                    Text(data.archive.take(6).joinToString(", ") { it.name }, fontSize = 15.sp, lineHeight = 20.sp,
                        color = secondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                Counter(data.archiveUnread, muted = true)
            }
        }
    }
}

@Composable
internal fun ArchiveMenu(data: Dialogs, hidden: Boolean, close: () -> Unit, setHidden: (Boolean) -> Unit) {
    val store = LocalStore.current
    val nav = LocalNav.current
    Sheet(close) {
        Column(Modifier.heightIn(max = viewportSize().height * .72f).verticalScroll(rememberScrollState())) {
            SectionTitle(s(R.string.d_archived_chats))
            for (chat in data.archive.take(3)) DialogRow(chat) {
                close()
                nav.chat(chat.id)
            }
            ActionRow(s(R.string.d_mark_all_as_read), Icons.Outlined.DoneAll, onClick =
                if (data.archive.none { it.freshMessageCounter > 0 }) null else ({
                    close()
                    store.action {
                        for (id in store.client.getChatlistEntries(data.accountId, 1)) store.client.marknoticedChat(ChatKey(data.accountId, id))
                        store.refresh()
                    }
                }))
            if (data.main.isNotEmpty()) {
                ActionRow(s(if (hidden) R.string.d_pin_in_chat_list else R.string.d_hide_from_chat_list),
                    if (hidden) Icons.Outlined.PushPin else Icons.Outlined.VisibilityOff) {
                    close()
                    setHidden(!hidden)
                }
                Hint(s(if (hidden) R.string.d_pull_down_to_see_the_archive else R.string.d_swipe_left_on_the_archive_to_hide_it))
            }
        }
    }
}

@Composable
internal fun FolderPicker(account: Long, chat: ChatListItem, close: () -> Unit) {
    val store = LocalStore.current
    val folders = store.options.profile(account).folders
    Sheet(close) {
        Column(Modifier.heightIn(max = viewportSize().height * .72f).verticalScroll(rememberScrollState())) {
            SectionTitle(s(R.string.d_add_to_folder))
            for (folder in folders) {
                val checked = folder.matches(chat)
                ActionRow(folder.title, Icons.Outlined.FolderOpen, trailing = { Checkbox(checked, null) },
                    modifier = Modifier.semantics { role = Role.Checkbox; toggleableState = ToggleableState(checked) }) {
                    store.updateProfile(account) { it.toggleChatInFolder(chat, folder.id) }
                    close()
                }
            }
        }
    }
}
