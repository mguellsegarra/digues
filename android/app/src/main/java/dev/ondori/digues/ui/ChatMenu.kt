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
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.lazy.*
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.luminance
import dev.ondori.digues.media.GalleryItem
import dev.ondori.digues.media.offerFile
import dev.ondori.digues.media.visual
import androidx.compose.ui.text.style.TextAlign

@Composable
internal fun SelectionHeader(c: ChatController) {
    val picked = c.selected
    val current = c.rows.asReversed().flatMap { it.messages }.filter { it.id in picked }
    val ids = current.map { it.id }
    val one = current.singleOrNull()
    Row(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 6.dp, vertical = 5.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        GlassPanel {
            PanelButton(Icons.Outlined.Close, R.string.d_cancel, Modifier.size(46.dp)) { c.selected = emptySet() }
        }
        GlassPanel(Modifier.weight(1f)) {
            Box(Modifier.fillMaxWidth().heightIn(min = 46.dp).padding(horizontal = 16.dp), contentAlignment = Alignment.CenterStart) {
                Text(androidx.compose.ui.res.pluralStringResource(R.plurals.d_count_selected, picked.size, picked.size),
                    fontSize = 17.5.sp, fontWeight = FontWeight.Medium, letterSpacing = 0.sp,
                    color = ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        GlassPanel {
            Row(Modifier.padding(horizontal = 4.dp)) {
                val slot = Modifier.size(37.5.dp, 46.dp)
                if (one != null && c.canCompose && one.isOutgoing && one.text.isNotBlank() && !one.isForwarded)
                    PanelButton(Icons.Outlined.Edit, R.string.d_edit, slot) {
                        c.selected = emptySet()
                        c.edit(one)
                    }
                PanelButton(Icons.Outlined.ContentCopy, R.string.d_copy, slot, enabled = current.isNotEmpty()) {
                    c.copyMessages(current)
                    c.selected = emptySet()
                }
                PanelButton(Icons.Outlined.DeleteOutline, R.string.d_delete, slot, enabled = ids.isNotEmpty()) { c.deleting = ids }
            }
        }
    }
}

@Composable
internal fun SelectionActions(c: ChatController) {
    val items = c.rows.asReversed().flatMap { it.messages }.filter { it.id in c.selected }
    val one = items.singleOrNull()
    Row(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 7.dp).padding(top = 5.dp, bottom = 9.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        @Composable fun RowScope.action(label: Int, symbol: ImageVector, enabled: Boolean, click: () -> Unit) {
            GlassPanel(Modifier.weight(1f)) {
                val tint = if (enabled) ink else secondary
                Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).clickable(enabled, role = androidx.compose.ui.semantics.Role.Button,
                    onClick = click), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally)) {
                    if (label == R.string.d_forward) Icon(messageActionPainter(label, symbol), null, Modifier.size(22.dp), tint)
                    Text(s(label), fontWeight = FontWeight.Medium, fontSize = 15.sp, maxLines = 1, color = tint,
                        overflow = TextOverflow.Ellipsis)
                    if (label == R.string.d_reply) Icon(messageActionPainter(label, symbol), null, Modifier.size(22.dp), tint)
                }
            }
        }
        action(R.string.d_reply, Icons.AutoMirrored.Outlined.Reply, one != null && c.canCompose) {
            c.selected = emptySet()
            c.quote(one)
        }
        action(R.string.d_forward, Icons.AutoMirrored.Outlined.Forward, items.isNotEmpty() && items.none { it.isInfo || it.needsDownload }) {
            c.forwarding = items.map { it.id }
        }
    }
}

@Composable
internal fun ChatOverlays(c: ChatController, reader: MessageReader) {
    c.confirmPoll?.let { id ->
        Confirm(s(R.string.d_stop_poll), s(R.string.d_stop_poll), { c.confirmPoll = null },
            c.apps[id]?.poll?.question, true) {
            c.confirmPoll = null
            c.poll(id, "close")
        }
    }
    c.inspectingSticker?.let { m ->
        if (m.viewType == "Webxdc") StickerArchiveSheet(c.account, m, { c.inspectingSticker = null }, c)
        else InspectSticker(c, m) { c.inspectingSticker = null }
    }
    val m = c.focused
    val export = rememberFileExport()
    val motion = !c.store.power.reduceMotion
    AnimatedVisibility(m != null, enter = EnterTransition.None,
        exit = if (motion) fadeOut(tween(150)) else ExitTransition.None) {
        var active by remember { mutableStateOf(m) }
        if (m != null) SideEffect { active = m }
        val value = m ?: active ?: return@AnimatedVisibility
        MenuContent(c, value, reader, motion, export)
    }
    if (c.forwarding.isNotEmpty()) {
        val ids = c.forwarding
        ChatPicker(c.account, s(R.string.d_forward_to), { c.forwarding = emptyList() }, acrossProfiles = true) { target ->
            c.store.action(R.string.d_couldn_t_send) {
                c.client.forwardFrom(c.key, ids, target)
                c.selected = emptySet()
                c.store.refresh()
            }
        }
    }
    if (c.deleting.isNotEmpty()) {
        val ids = c.deleting
        val mine = c.rows.flatMap { it.messages }.filter { it.id in ids }.let { selected ->
            selected.size == ids.size && selected.all { it.isOutgoing && !it.isInfo }
        }
        fun delete(everyone: Boolean) {
            c.deleting = emptyList()
            c.store.action {
                if (everyone) c.client.deleteMessagesForAll(c.account, ids) else c.client.deleteMessages(c.account, ids)
                c.selected = emptySet()
                c.reload()
            }
        }
        Sheet({ c.deleting = emptyList() }) {
            Text(s(R.string.d_delete_message), Modifier.padding(18.dp), fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
            if (mine && c.info?.isSelfTalk == false)
                ActionRow(s(R.string.d_delete_for_everyone), Icons.Outlined.DeleteForever, danger = true) { delete(true) }
            ActionRow(s(R.string.d_delete_for_me), Icons.Outlined.DeleteOutline, danger = true) { delete(false) }
            ActionRow(s(R.string.d_cancel), Icons.Outlined.Close) { c.deleting = emptyList() }
        }
    }
    c.details?.let { request -> MessageInspection(c, request) { c.details = null } }
}

@Composable
private fun MenuContent(
    c: ChatController, m: ChatMessage, reader: MessageReader, motion: Boolean, export: (GalleryItem) -> Unit
) {
    var expanded by remember { mutableStateOf(false) }
    val owned = m.reactions?.reactions?.firstOrNull { it.isFromSelf }?.emoji
    val options = c.store.options.profile(c.account)
    val emoji = remember(options.emojiUsage, owned) { Reactions.ranked(options, owned) }
    val canSend = c.canCompose && !m.isInfo
    BackHandler { if (expanded) expanded = false else c.focused = null }
    val miniApps = LocalMiniApps.current
    val formatted = c.bodies[m.id]?.formatted
    val spoken = remember(formatted) { formatted?.spoken().orEmpty() }
    val nav = LocalNav.current
    val type = c.info?.chatType ?: c.summary?.chatType.orEmpty()
    val self = c.info?.isSelfTalk
    var read by remember(c, m.id, m.state, type) { mutableStateOf<ReceiptSummary?>(null) }
    LaunchedEffect(c, m.id, m.state, type) {
        if (type.isNotEmpty() && !m.isInfo) read = c.client.readSummary(c.key, type, m)
    }
    val status = DeliveryLine.forMessage(m, type, read)
    val statusText = status?.localized()
    val optionsList = buildList {
        fun item(label: Int, icon: ImageVector, action: () -> Unit) {
            add(MessageAction(label, icon, action))
        }
        val statusIcon = when (status?.kind) {
            DeliveryKind.Sending -> Icons.Outlined.Schedule
            DeliveryKind.Failed -> Icons.Outlined.ErrorOutline
            DeliveryKind.Sent -> Icons.Outlined.Done
            DeliveryKind.Read -> Icons.Outlined.DoneAll
            DeliveryKind.Received -> Icons.Outlined.AccessTime
            null -> Icons.Outlined.Info
        }
        add(MessageAction(R.string.d_message_info, statusIcon, { c.details = Inspection(m) }, statusText))
        val app = c.apps[m.id]
        val poll = app?.poll
        if (m.viewType == "Webxdc" && !m.needsDownload && m.file != null) {
            item(R.string.d_open_as_app, Icons.Outlined.Widgets) {
                if (app != null) miniApps.open(m, app) else miniApps.openArchive(nav, c, m)
            }
        }
        if (c.canReact && app != null && poll != null) {
            if (poll.canRetract(app.voter)) item(R.string.d_retract_vote, Icons.Outlined.RemoveCircleOutline) {
                c.poll(m.id, "retract")
            }
            if (poll.canClose(app.info.selfAddr, app.info.isAppSender))
                item(R.string.d_stop_poll, Icons.Outlined.StopCircle) { c.confirmPoll = m.id }
        }
        if (m.state == 24) item(R.string.d_resend, Icons.Outlined.Refresh) {
            c.resend(m)
        }
        if (m.viewType == "Sticker" && m.file != null && !m.needsDownload) item(R.string.d_add_to_stickers, Icons.AutoMirrored.Outlined.StickyNote2) {
            c.inspectingSticker = m
        }
        if (canSend) item(R.string.d_reply, Icons.AutoMirrored.Outlined.Reply) { c.quote(m) }
        if (m.canReplyPrivately(type)) item(R.string.d_reply_privately, Icons.Outlined.PersonOutline) {
            nav.openSender(c, m, reply = true)
        }
        if (self == true && m.originalMsgId != null) item(R.string.d_show_in_chat, Icons.AutoMirrored.Outlined.ExitToApp) {
            nav.followQuote(c, m.originalMsgId)
        }
        if (m.text.isNotBlank()) item(R.string.d_copy, Icons.Outlined.ContentCopy) {
            c.copyMessages(listOf(m))
        }
        if (!m.isInfo && !m.needsDownload) item(R.string.d_forward, Icons.AutoMirrored.Outlined.Forward) { c.forwarding = listOf(m.id) }
        if (!m.isInfo) item(if (m.isPinned) R.string.d_unpin else R.string.d_pin, Icons.Outlined.PushPin) {
            c.store.action {
                c.client.command("set_pinned_message_state", c.account, m.id, !m.isPinned)
                c.reload()
            }
        }
        if (!m.isInfo && self == false && m.id > 0) {
            val saved = m.savedMessageId != null
            item(if (saved) R.string.d_unsave else R.string.d_message_save,
                if (saved) Icons.Outlined.BookmarkRemove else Icons.Outlined.BookmarkBorder) {
                c.store.action {
                    c.client.changeBookmark(c.key, m)
                    c.reload()
                    c.store.refresh()
                }
            }
        }
        if (canSend && m.isOutgoing && m.text.isNotBlank() && !m.isForwarded)
            item(R.string.d_edit, Icons.Outlined.Edit) { c.edit(m) }
        if (!m.needsDownload && m.viewType in listOf("File", "Voice", "Audio")) c.media[m.id]?.let { file ->
            val attachment = GalleryItem(m, file)
            item(R.string.d_save_as, Icons.Outlined.FileDownload) { export(attachment) }
            item(R.string.d_share, Icons.Outlined.Share) { c.store.action { c.store.offerFile(attachment) } }
        }
        if (reader.current?.id == m.id) item(R.string.d_stop_speaking, Icons.AutoMirrored.Outlined.VolumeOff) {
            reader.stop()
        } else if (c.canPlay && spoken.isNotBlank()) item(R.string.d_read_aloud, Icons.AutoMirrored.Outlined.VolumeUp) {
            reader.speak(m.copy(text = spoken))
        }
        if (m.text.isNotBlank()) item(R.string.d_original_message, Icons.Outlined.Description) {
            c.details = Inspection(m, InspectionKind.Original)
        }
        if (!m.isInfo && m.fromId > 9) item(R.string.d_report, Icons.Outlined.Flag) {
            c.details = Inspection(m, InspectionKind.Report)
        }
        item(R.string.d_select, Icons.Outlined.CheckCircleOutline) { c.toggle(m.id) }
        item(R.string.d_delete, Icons.Outlined.DeleteOutline) { c.deleting = listOf(m.id) }
    }
    MessagePopup(c.message(m.id), optionsList, if (c.canReact && !m.isInfo) emoji else emptyList(), owned, expanded, motion,
        toggle = { expanded = !expanded }, react = { c.react(m, it) }, close = { c.focused = null })
}

@Composable
internal fun ChatPicker(
    account: Long, title: String, close: () -> Unit, acrossProfiles: Boolean = false, select: (ChatKey) -> Unit
) {
    val store = LocalStore.current
    var target by remember(account) { mutableLongStateOf(account) }
    var query by remember(target) { mutableStateOf("") }
    var chats by remember(target, query) { mutableStateOf<List<ChatListItem>?>(null) }
    var failed by remember(target, query) { mutableStateOf(false) }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(target, query, retry) {
        val requested = target
        val term = query
        if (term.isNotBlank()) delay(120)
        val rows = optional { store.client.shareDestinations(requested, term) }
        ensureActive()
        if (store.accountId != account || target != requested || query != term) return@LaunchedEffect
        failed = rows == null
        chats = rows
    }
    Sheet(close) {
        Row(Modifier.fillMaxWidth().padding(start = 18.dp, end = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(title, Modifier.weight(1f), fontSize = 19.sp, lineHeight = 24.sp, fontWeight = FontWeight.SemiBold)
            Tool(Icons.Outlined.Close, R.string.d_close, onClick = close)
        }
        if (acrossProfiles && store.profiles.size > 1) Box(Modifier.padding(horizontal = 10.dp)) {
            ProfileChooser(store.profiles, target, true) { target = it }
        }
        SearchInput(query, { query = it })
        val current = chats
        val height = minOf(viewportSize().height * .53f, 470.dp)
        Box(Modifier.fillMaxWidth().height(height), contentAlignment = Alignment.Center) {
            when {
                failed -> TextButton(onClick = { failed = false; retry++ }) { Text(s(R.string.d_retry)) }
                current == null -> CircularProgressIndicator(Modifier.size(28.dp))
                current.isEmpty() -> Hint(s(R.string.d_no_results))
                else -> LazyColumn(Modifier.fillMaxSize()) {
                    items(current, key = { "$target:${it.id}" }) { row ->
                        val destination = ChatKey(target, row.id)
                        DialogRow(row, query) {
                            if (chats === current && store.accountId == account && destination.accountId == target) {
                                select(destination)
                                close()
                            }
                        }
                    }
                }
            }
        }
    }
}
