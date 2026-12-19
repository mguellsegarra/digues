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
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import dev.ondori.digues.AppStore
import dev.ondori.digues.R
import dev.ondori.digues.core.ChatKey
import dev.ondori.digues.domain.*
import kotlin.math.*

internal fun savePinChanges(store: AppStore, accountId: Long, operation: DialogOperation, ids: List<Long>) {
    val profile = store.options.profile(accountId)
    val updated = profile.afterPinAction(operation, ids)
    if (updated != profile) store.updateProfile(accountId) { updated }
}

@Stable
internal class DialogSelection(private val store: AppStore, val accountId: Long) {
    var active by mutableStateOf(false)
        private set
    var keys by mutableStateOf(emptySet<ChatKey>())
        private set
    var pending by mutableStateOf<DialogBatch?>(null)
        private set
    var busy by mutableStateOf(false)
        private set

    fun start() { active = true }

    fun close() {
        if (busy) return
        pending = null
        keys = emptySet()
        active = false
    }

    fun toggle(key: ChatKey) {
        if (busy || key.accountId != accountId) return
        active = true
        keys = if (key in keys) keys - key else keys + key
    }

    fun update(current: Set<ChatKey>) {
        if (busy || current.any { it.accountId != accountId }) return
        pending = null
        keys = current
    }

    fun request(batch: DialogBatch?) {
        if (batch == null || busy || store.accountId != accountId || batch.accountId != accountId) return
        if (batch.operation == DialogOperation.Delete) pending = batch else run(batch)
    }

    fun dismiss() { pending = null }

    fun run(batch: DialogBatch) {
        if (!active || busy || store.accountId != accountId || batch.accountId != accountId) return
        busy = true
        store.action {
            try {
                val failure = store.client.perform(batch)
                keys = failure?.remaining.orEmpty()
                savePinChanges(store, accountId, batch.operation, (batch.chats - keys).map { it.chatId })
                if (failure == null) active = false
                else if (store.accountId == accountId) throw failure.error
            } finally {
                busy = false
                store.refresh()
            }
        }
    }
}

private data class DialogTool(val icon: ImageVector, val label: Int, val action: DialogOperation, val enabled: Boolean = true)

@Composable
internal fun DialogSelectionHeader(selection: DialogSelection, page: FolderPage, archived: Boolean) {
    val account = selection.accountId
    val rows = remember(page, selection.keys) { page.rows.filter { ChatKey(account, it.id) in selection.keys } }
    val count = rows.size
    val idle = !selection.busy
    val hasRows = page.rows.isNotEmpty()
    val readable = rows.any { it.freshMessageCounter > 0 }
    val pinned = rows.all { it.isPinned }
    val muted = rows.all { it.isMuted }
    val inArchive = rows.all { it.isArchived }
    val tools = listOf(
        if (pinned) DialogTool(Icons.Outlined.PushPin, R.string.d_unpin, DialogOperation.Unpin)
        else DialogTool(Icons.Outlined.PushPin, R.string.d_pin, DialogOperation.Pin),
        if (muted) DialogTool(Icons.Outlined.NotificationsActive, R.string.d_unmute, DialogOperation.Unmute)
        else DialogTool(Icons.Outlined.NotificationsOff, R.string.d_mute, DialogOperation.Mute),
        if (inArchive) DialogTool(Icons.Outlined.Unarchive, R.string.d_unarchive, DialogOperation.Unarchive)
        else DialogTool(Icons.Outlined.Archive, R.string.d_archive, DialogOperation.Archive),
        DialogTool(Icons.Outlined.DeleteOutline, R.string.d_delete, DialogOperation.Delete),
        DialogTool(Icons.Outlined.MarkEmailRead, R.string.d_mark_as_read, DialogOperation.Read, readable)
    )
    fun perform(tool: DialogTool) = selection.request(DialogBatch.forRows(account, tool.action, rows))
    fun selectAll() = selection.update(page.rows.mapTo(linkedSetOf()) { ChatKey(account, it.id) })
    BackHandler { selection.close() }
    LaunchedEffect(rows, idle) {
        if (idle && count != selection.keys.size) {
            if (rows.isEmpty()) selection.close()
            else selection.update(rows.mapTo(linkedSetOf()) { ChatKey(account, it.id) })
        }
    }
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val compact = maxWidth < 360.dp
        Header("", leading = {
            Tool(Icons.Outlined.Close, R.string.d_cancel, enabled = idle) { selection.close() }
            if (count > 0) SelectionCount(count, Modifier.padding(start = 16.dp))
        }) {
            if (!idle) {
                CircularProgressIndicator(Modifier.padding(end = 16.dp).size(22.dp), strokeWidth = 2.dp)
            } else if (count == 0) {
                Tool(Icons.Outlined.SelectAll, R.string.d_select_all, enabled = hasRows) { selectAll() }
                Tool(Icons.Outlined.MarkEmailRead, R.string.d_read_all,
                    enabled = !archived && page.folder == null || page.rows.any { it.freshMessageCounter > 0 }) {
                    selection.request(DialogBatch.readAll(account, page, archived))
                }
            } else {
                val direct = if (compact) 2 else 4
                for (tool in tools.take(direct)) {
                    Tool(tool.icon, tool.label) { perform(tool) }
                }
                var menu by remember { mutableStateOf(false) }
                Box {
                    Tool(Icons.Outlined.MoreVert, R.string.d_more) { menu = true }
                    DropdownMenu(menu, { menu = false }, shape = RoundedCornerShape(18.dp),
                        containerColor = colors.surface, shadowElevation = 8.dp) {
                        for (tool in tools.drop(direct)) DropdownMenuItem(
                            text = { Text(s(tool.label)) }, leadingIcon = { Icon(tool.icon, null) },
                            enabled = tool.enabled, onClick = { menu = false; perform(tool) }
                        )
                        val all = count == page.rows.size
                        DropdownMenuItem(text = { Text(s(if (all) R.string.d_deselect_all else R.string.d_select_all)) },
                            leadingIcon = { Icon(if (all) Icons.Outlined.Deselect else Icons.Outlined.SelectAll, null) },
                            onClick = { menu = false; if (all) selection.update(emptySet()) else selectAll() })
                    }
                }
            }
        }
    }
    selection.pending?.takeIf { it.chats.size == count }?.let { batch ->
        val title = pluralStringResource(R.plurals.d_delete_count_chats_7a57ab50, count, count)
        val detail = if (count == 1) R.string.d_the_chat_and_its_messages_will_be_deleted_from_this_device_your_other
            else R.string.d_these_chats_and_their_messages_will_be_deleted_from_this_device_your_o_cba9724f
        Confirm(title, s(R.string.d_delete), selection::dismiss, s(detail), danger = true) { selection.run(batch) }
    }
}

private val digitEase = Easing { (cos((it + 1) * PI) * .5 + .5).toFloat() }

@Composable
internal fun SelectionCount(count: Int, modifier: Modifier) {
    val description = pluralStringResource(R.plurals.d_count_selected, count, count)
    val motion = !LocalStore.current.power.reduceMotion
    val ms = if (motion) 150 else 0
    Row(modifier.clearAndSetSemantics { contentDescription = description; liveRegion = LiveRegionMode.Polite },
        verticalAlignment = Alignment.CenterVertically) {
        for (index in count.toString().indices) {
            AnimatedContent(count, contentKey = { it.toString().getOrNull(index) }, transitionSpec = {
                val direction = if (targetState > initialState) 1 else -1
                val enter = fadeIn(tween(ms, easing = digitEase)) +
                    slideInVertically(tween(ms, easing = digitEase)) { -it * direction }
                val exit = fadeOut(tween(ms, easing = digitEase)) +
                    slideOutVertically(tween(ms, easing = digitEase)) { it * direction }
                (enter togetherWith exit).using(null)
            }, label = "chat count") { number ->
                Text(number.toString().getOrNull(index)?.toString().orEmpty(), fontSize = 18.sp,
                    fontWeight = FontWeight.Medium, color = ink, maxLines = 1)
            }
        }
    }
}
