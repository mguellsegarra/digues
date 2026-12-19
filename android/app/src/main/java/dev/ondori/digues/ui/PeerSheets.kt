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
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.automirrored.outlined.ExitToApp
import androidx.compose.material.icons.automirrored.outlined.VolumeOff
import androidx.compose.ui.text.font.FontFamily
import dev.ondori.digues.media.avatarFile

@Composable
internal fun PeerSheets(p: PeerController, info: ChatInfo, action: PeerAction?, selected: ContactInfo?,
                        set: (PeerAction?) -> Unit) {
    val nav = LocalNav.current
    val context = LocalContext.current
    val store = LocalStore.current
    val peer = p.person
    val close = { set(null) }
    val photo = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri != null && store.accountId == p.account) p.change {
            val file = context.avatarFile(p.account, uri)
            try { command("set_chat_profile_image", p.account, p.chatId, file.path) }
            finally { withContext(NonCancellable + Dispatchers.IO) { file.delete() } }
        }
    }

    when (action) {
        null -> Unit
        PeerAction.Edit -> if (peer != null || info.canRename) PeerEditor(p, info, peer, close)
        PeerAction.ChangePhoto -> LaunchedEffect(action) { close(); photo.launch("image/*") }
        PeerAction.Mute -> Sheet(close) {
            ActionRow(s(if (p.silent) R.string.d_turn_sound_on else R.string.d_mute_sound), Icons.AutoMirrored.Outlined.VolumeOff) {
                close()
                p.notifications(true, !p.silent)
            }
            listOf(R.string.d_mute_for_1_hour to 3600L, R.string.d_mute_for_8_hours to 28800L,
                R.string.d_mute_for_2_days to 172800L, R.string.d_mute_forever to null).forEach { (title, duration) ->
                ActionRow(s(title), Icons.Outlined.NotificationsOff, danger = duration == null) {
                    close()
                    p.change { mute(p.key, duration) }
                }
            }
        }
        PeerAction.Notifications -> Sheet(close) {
            val modes = listOf(R.string.d_default to R.string.d_lock_screen_with_sound,
                R.string.d_silent to R.string.d_lock_screen_without_sound,
                R.string.d_muted to R.string.d_no_notifications)
            val chosen = if (info.isMuted) 2 else if (p.silent) 1 else 0
            modes.forEachIndexed { index, (title, detail) ->
                ActionRow(s(title), detail = s(detail), trailing = {
                    if (index == chosen) Icon(Icons.Outlined.Check, null, tint = accent)
                }) {
                    close()
                    if (index != chosen) p.notifications(index != 2, index == 1)
                }
            }
            Hint(s(R.string.d_silent_notifications_apply_on_this_device_only_incoming_calls_still_ri_d80fe94b))
        }
        PeerAction.Timer -> TimerSheet(info.ephemeralTimer, close) { value ->
            p.change { command("set_chat_ephemeral_timer", p.account, p.chatId, value) }
        }
        PeerAction.Invite -> InviteSheet(p.account, p.chatId, close)
        PeerAction.Report -> EncryptionSheet(p, close)
        PeerAction.Keys -> {
            var loading by remember { mutableStateOf(true) }
            var keys by remember { mutableStateOf<MessageKeyComparison.Result?>(null) }
            LaunchedEffect(p) {
                keys = optional { MessageKeyComparison.load(store.client, p.key) }
                loading = false
            }
            if (!loading) KeyComparison(keys, close)
        }
        PeerAction.More -> Sheet(close) {
            if (!info.isDeviceChat) {
                ActionRow(s(R.string.d_chat_theme), Icons.Outlined.Palette) {
                    close()
                    nav.go(Screen.Appearance, p.chatId)
                }
                ActionRow(s(R.string.d_chat_wallpaper), Icons.Outlined.Wallpaper) {
                    close()
                    nav.go(Screen.Wallpaper, p.chatId)
                }
            }
            if (info.group && p.members != null) ActionRow(s(R.string.d_duplicate_group), Icons.Outlined.ContentCopy) {
                close()
                nav.go(Screen.Group, p.chatId)
            }
            ActionRow(s(R.string.d_clear_messages), Icons.Outlined.DeleteSweep, danger = true) { set(PeerAction.Clear) }
            if (info.group && info.selfInGroup == true) {
                ActionRow(s(R.string.d_leave_group), Icons.AutoMirrored.Outlined.ExitToApp, danger = true) { set(PeerAction.Leave) }
            } else if (peer != null) {
                if (peer.isBlocked) ActionRow(s(R.string.d_unblock_user), Icons.Outlined.PersonAdd) {
                    close()
                    p.change { command("unblock_contact", p.account, peer.id) }
                } else ActionRow(s(R.string.d_block_user), Icons.Outlined.Block, danger = true) { set(PeerAction.Block) }
            }
        }
        PeerAction.Clear -> Confirm(s(R.string.d_delete_all_messages_in_this_chat), s(R.string.d_clear_messages),
            close, danger = true) {
            p.change {
                val messages = getMessageIds(p.key)
                if (messages.isNotEmpty()) deleteMessages(p.account, messages)
            }
        }
        PeerAction.Leave -> Confirm(s(R.string.d_leave_this_group), s(R.string.d_leave_group), close, danger = true) {
            p.change { command("leave_group", p.account, p.chatId) }
        }
        PeerAction.Block -> if (peer != null) Confirm(s(R.string.d_block_arg, peer.displayName), s(R.string.d_block_user),
            close, danger = true) {
            p.change { command("block_contact", p.account, peer.id) }
        }
        PeerAction.Add -> AddPeople(p, close)
        PeerAction.Member -> if (selected != null) Sheet(close) {
            ContactRow(selected) {
                close()
                store.action {
                    val id = store.client.rpc<Long>("create_chat_by_contact_id", p.account, selected.id)
                    if (store.accountId == p.account && nav.current.chatId == p.chatId) nav.peer(ChatKey(p.account, id))
                }
            }
            ActionRow(s(R.string.d_send_message), Icons.Outlined.ChatBubbleOutline) {
                close()
                store.action {
                    val id = store.client.rpc<Long>("create_chat_by_contact_id", p.account, selected.id)
                    if (store.accountId == p.account && nav.current.chatId == p.chatId) nav.chat(id)
                }
            }
            if (info.editGroup) {
                if (p.members.orEmpty().any { it.id == selected.id }) {
                    ActionRow(s(R.string.d_remove_from_group), Icons.Outlined.PersonRemove, danger = true) { set(PeerAction.Remove) }
                } else ActionRow(s(R.string.d_add_back_to_group), Icons.Outlined.PersonAdd) {
                    close()
                    p.change { command("add_contact_to_chat", p.account, p.chatId, selected.id) }
                }
            }
        }
        PeerAction.Remove -> if (selected != null) Confirm(s(R.string.d_remove_arg_from_this_group, selected.displayName),
            s(R.string.d_remove), close, danger = true) {
            p.change { command("remove_contact_from_chat", p.account, p.chatId, selected.id) }
        }
    }
}

@Composable
internal fun TimerSheet(current: Long?, close: () -> Unit, save: (Long) -> Unit) {
    Sheet(close) {
        Column(Modifier.verticalScroll(rememberScrollState())) {
            Section(s(R.string.d_disappearing_messages)) {
                if (current == null) Busy(Modifier.height(48.dp)) else {
                    val choices = (disappearingDurations + current).distinct().sorted()
                    choices.forEach { seconds ->
                        ActionRow(durationLabel(seconds), trailing = {
                            if (seconds == current) Icon(Icons.Outlined.Check, null, tint = accent)
                        }) {
                            close()
                            if (seconds != current) save(seconds)
                        }
                    }
                }
            }
            Hint(s(R.string.d_new_messages_disappear_for_everyone_in_this_chat_after_the_chosen_time_1a09f84e))
        }
    }
}

@Composable
private fun EncryptionSheet(p: PeerController, close: () -> Unit) {
    var report by remember(p) { mutableStateOf(p.report) }
    var finished by remember(p) { mutableStateOf(false) }
    LaunchedEffect(p) {
        if (report == null) report = optional { p.encryptionInfo() }
        finished = true
    }
    val context = LocalContext.current
    Sheet(close) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(s(R.string.d_encryption), Modifier.weight(1f), fontSize = 20.sp, fontWeight = FontWeight.Medium)
            report?.let { value -> Tool(Icons.Outlined.ContentCopy, R.string.d_copy) { context.copyText(value) } }
        }
        if (report != null) SelectionContainer {
            Text(report.orEmpty(), Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
                fontSize = 14.sp, color = ink, fontFamily = FontFamily.Monospace)
        } else if (finished) Hint(s(R.string.d_encryption_keys_are_unavailable_for_this_chat))
        else Busy(Modifier.height(78.dp))
    }
}

@Composable
private fun AddPeople(p: PeerController, close: () -> Unit) {
    val all = contacts(p.account)
    val existing = p.members?.mapTo(mutableSetOf()) { it.id }
    var choices by remember { mutableStateOf(emptyList<ContactInfo>()) }
    var saving by remember { mutableStateOf(false) }
    var invite by remember { mutableStateOf(false) }
    val rows = if (existing == null) null else all?.filter { it.id !in existing }
    if (invite) {
        InviteSheet(p.account, p.chatId) { invite = false }
        return
    }
    Sheet({ if (!saving) close() }) {
        MemberPicker(rows, choices, { choices = it }, Modifier.heightIn(min = 164.dp, max = 450.dp), !saving, { invite = true })
        Primary(s(R.string.d_add), Modifier.padding(16.dp), existing != null && choices.isNotEmpty(), saving) {
            saving = true
            p.store.action {
                try {
                    val current = p.store.client.rpc<List<Long>>("get_chat_contacts", p.account, p.chatId).toSet()
                    for (person in choices) {
                        check(p.store.accountId == p.account)
                        if (person.id !in current) p.store.client.command("add_contact_to_chat", p.account, p.chatId, person.id)
                        choices = choices.filterNot { it.id == person.id }
                    }
                    close()
                } finally {
                    saving = false
                    p.reload()
                }
            }
        }
    }
}
