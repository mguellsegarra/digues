// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.tween
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import dev.ondori.digues.R
import dev.ondori.digues.core.ChatListItem
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*

internal enum class FolderCategory(val code: String, val label: Int, val glyph: ImageVector, val color: Long) {
    People("contacts", R.string.d_contacts, Icons.Outlined.Person, 0xFF0A84FF),
    Requests("nonContacts", R.string.d_non_contacts, Icons.Outlined.PersonAdd, 0xFFFF9F0A),
    Groups("groups", R.string.d_groups, Icons.Outlined.Group, 0xFF34C759),
    Channels("channels", R.string.d_channels, Icons.Outlined.Campaign, 0xFFFF453A),
    Unmuted("unmuted", R.string.d_unmuted, Icons.Outlined.Notifications, 0xFF00A69E),
    Muted("muted", R.string.d_muted, Icons.Outlined.NotificationsOff, 0xFF8E8E93),
    Read("read", R.string.d_read, Icons.Outlined.DoneAll, 0xFF0A84FF),
    Archived("archived", R.string.d_archived, Icons.Outlined.Archive, 0xFF8E8E93);

    companion object {
        val included = listOf(People, Requests, Groups, Channels, Unmuted, Muted)
        val excluded = listOf(Muted, Read, Archived)
        fun list(positive: Boolean) = if (positive) included else excluded
    }
}

internal sealed interface FolderChoice {
    data class Category(val type: FolderCategory) : FolderChoice
    data class Chat(val item: ChatListItem) : FolderChoice
    data class Unmatched(val key: String) : FolderChoice
    data class Missing(val chatId: Long) : FolderChoice

    val id: String get() = when (this) {
        is Category -> type.code
        is Chat -> "chat-" + item.id
        is Unmatched -> "key-" + key
        is Missing -> "missing-" + chatId
    }

    @Composable fun title(): String = when (this) {
        is Category -> s(type.label)
        is Chat -> item.name
        is Missing -> s(R.string.d_unknown)
        is Unmatched -> when (key) {
            "self" -> s(R.string.d_saved_messages)
            "device" -> s(R.string.d_device_messages)
            else -> key.substringAfter(':').ifBlank { s(R.string.d_unknown) }
        }
    }

    fun toggle(draft: Folder, positive: Boolean) = when (this) {
        is Category -> draft.toggleType(type.code, positive)
        is Chat -> draft.forgetPending(item.folderSyncKey).toggleEntry(item.id, positive)
        is Missing -> draft.toggleEntry(chatId, positive)
        is Unmatched -> draft.forgetPending(key)
    }
}

internal fun folderChoices(draft: Folder, positive: Boolean, chats: List<ChatListItem>): List<FolderChoice> = buildList {
    val types = if (positive) draft.include else draft.exclude
    val selected = if (positive) draft.included else draft.excluded
    for (type in FolderCategory.list(positive)) if (type.code in types) add(FolderChoice.Category(type))
    if (selected.isNotEmpty()) {
        val missing = selected.toMutableSet()
        for (chat in chats) if (missing.remove(chat.id)) add(FolderChoice.Chat(chat))
        for (id in missing) add(FolderChoice.Missing(id))
    }
    for (key in if (positive) draft.pendingIncluded else draft.pendingExcluded) add(FolderChoice.Unmatched(key))
}

@Composable
internal fun ChoiceAvatar(entry: FolderChoice, size: Dp) {
    when (entry) {
        is FolderChoice.Category -> Box(Modifier.size(size).background(Color(entry.type.color), CircleShape),
            contentAlignment = Alignment.Center) {
            Icon(entry.type.glyph, null, Modifier.size(size * .58f), tint = Color.White)
        }
        is FolderChoice.Missing, is FolderChoice.Unmatched -> Box(Modifier.size(size).background(
            secondary.copy(.16f), CircleShape), contentAlignment = Alignment.Center) {
            Icon(Icons.Outlined.PersonSearch, s(R.string.d_unknown), Modifier.size(size * .58f), tint = secondary)
        }
        is FolderChoice.Chat -> with(entry.item) {
            Avatar(name, color, avatarPath, size, Modifier.clearAndSetSemantics { },
                icon = when {
                    isSelfTalk -> Icons.Outlined.BookmarkBorder
                    isDeviceTalk -> Icons.Outlined.Devices
                    else -> null
                })
        }
    }
}

@Composable
internal fun FolderChoices(
    original: Folder, positive: Boolean, chats: List<ChatListItem>?, cancel: () -> Unit, done: (Folder) -> Unit
) {
    var draft by remember { mutableStateOf(original) }
    var query by remember { mutableStateOf("") }
    val term = query.trim()
    val list = rememberLazyListState()
    val haptic = LocalHapticFeedback.current
    val chosen = remember(draft, chats) { folderChoices(draft, positive, chats.orEmpty()) }
    val selected = remember(chosen) { chosen.mapTo(mutableSetOf()) { it.id } }
    val data = chats.orEmpty()
    val filtered = if (term.isEmpty()) data else if (data.size < 100) {
        remember(data, term) { data.forFolderPicker(term) }
    } else key(data, term) {
        produceState<List<ChatListItem>?>(null) {
            value = withContext(Dispatchers.Default) { data.forFolderPicker(term) }
        }.value
    }
    LaunchedEffect(term) { list.scrollToItem(0) }
    fun toggle(entry: FolderChoice) {
        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
        draft = entry.toggle(draft, positive)
    }
    BackHandler(onBack = cancel)
    Column(Modifier.fillMaxSize().background(colors.surface).navigationBarsPadding().imePadding()) {
        Header(s(if (positive) R.string.d_add_chats else R.string.d_add_chats_to_exclude), cancel) {
            TextButton(onClick = { done(draft) }) { Text(s(R.string.d_done), color = accent) }
        }
        if (chosen.isNotEmpty()) FolderChips(chosen, ::toggle)
        SearchInput(query, { query = it })
        LazyColumn(Modifier.weight(1f), state = list) {
            if (term.isEmpty()) {
                item("category") { SectionTitle(s(R.string.d_chat_types)) }
                items(FolderCategory.list(positive), key = { it.code }) { type ->
                    val entry = FolderChoice.Category(type)
                    ChoiceRow(entry, entry.id in selected, "") { toggle(entry) }
                }
                item("heading") { SectionTitle(s(R.string.d_chats)) }
            }
            if (chats == null) item { Hint(s(R.string.d_couldn_t_load_chats)) }
            else if (filtered?.isEmpty() == true) item {
                Hint(if (term.isBlank()) s(R.string.d_no_chats_yet) else s(R.string.d_no_results_for_arg, term))
            }
            items(filtered.orEmpty(), key = { it.id }) { row ->
                val entry = FolderChoice.Chat(row)
                ChoiceRow(entry, entry.id in selected, term) { toggle(entry) }
            }
        }
    }
}

@Composable
private fun ChoiceRow(entry: FolderChoice, checked: Boolean, term: String, change: () -> Unit) {
    val category = entry is FolderChoice.Category
    val diameter = if (category) 38.dp else 46.dp
    val offset = if (category) 19.dp else 27.dp
    val divider = colors.outlineVariant
    Row(Modifier.fillMaxWidth().toggleable(checked, role = Role.Checkbox) { change() }
        .drawWithContent {
            drawContent()
            val bottom = size.height - .5f
            drawLine(divider, Offset(72.dp.toPx(), bottom),
                Offset(size.width, bottom), 1f)
        }.heightIn(min = diameter + 12.dp).padding(start = 13.dp, end = 16.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.width(59.dp)) {
            ChoiceAvatar(entry, diameter)
            DialogCheck(checked, Modifier.offset(offset, offset))
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(matchText(entry.title(), term), fontSize = 16.sp, lineHeight = 20.sp,
                fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis, color = ink)
            if (entry is FolderChoice.Chat) with(entry.item) {
                val detail = when {
                    isSelfTalk || isDeviceTalk -> null
                    isContactRequest -> R.string.d_contact_request
                    chatType == "Group" -> R.string.android_group
                    chatType == "Single" -> R.string.d_contact
                    chatType == "InBroadcast" || chatType == "OutBroadcast" -> R.string.android_channel
                    else -> R.string.d_chat
                }
                if (detail != null) Text(s(detail), color = secondary, fontSize = 14.sp,
                    lineHeight = 18.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
private fun FolderChips(choices: List<FolderChoice>, remove: (FolderChoice) -> Unit) {
    val list = rememberLazyListState()
    val motion = !LocalStore.current.power.reduceMotion
    var ids by remember { mutableStateOf(choices.map { it.id }.toSet()) }
    LaunchedEffect(choices) {
        val added = choices.indexOfFirst { it.id !in ids }
        ids = choices.map { it.id }.toSet()
        if (added >= 0) {
            if (motion) list.animateScrollToItem(added) else list.scrollToItem(added)
        }
    }
    LazyRow(Modifier.fillMaxWidth(), state = list, horizontalArrangement = Arrangement.spacedBy(9.dp),
        contentPadding = PaddingValues(horizontal = 13.dp, vertical = 6.dp)) {
        items(choices, key = { it.id }) { choice ->
            val title = choice.title()
            val label = s(R.string.d_remove_arg, title)
            val moving = if (motion) Modifier.animateItem(placementSpec = tween(150, easing = ViewerEase)) else Modifier
            Row(moving.clip(CircleShape).background(ink.copy(.07f)).heightIn(min = 32.dp)
                .clickable(onClickLabel = label) { remove(choice) }, verticalAlignment = Alignment.CenterVertically) {
                ChoiceAvatar(choice, 32.dp)
                Text(title, Modifier.padding(start = 9.dp, end = 6.dp).widthIn(max = 132.dp), color = ink,
                    fontSize = 14.sp, lineHeight = 18.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Icon(Icons.Outlined.Close, null, Modifier.padding(end = 9.dp).size(16.dp), tint = secondary)
            }
        }
    }
}
