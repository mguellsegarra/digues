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
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.text.selection.SelectionContainer
import dev.ondori.digues.domain.LinkAction.*

@Composable
internal fun ChatLinkPrompt(key: ChatKey, close: () -> Unit) {
    val nav = LocalNav.current
    val store = LocalStore.current
    val current = nav.accountId
    var chat by remember(current, key) { mutableStateOf<ChatInfo?>(null) }
    LaunchedEffect(current, key) {
        val existing = optional { store.client.existingChat(key) }
        ensureActive()
        if (store.accountId != current) return@LaunchedEffect
        if (existing == null) {
            close()
            store.error = R.string.d_can_t_open_link
        } else chat = existing
    }
    val info = chat ?: return
    val same = key.accountId == current
    val owner = store.profiles.singleOrNull { it.id == key.accountId }
    val detail = when {
        same -> info.name
        owner != null -> s(R.string.d_arg_is_in_arg, info.name, owner.name)
        else -> s(R.string.d_this_link_opens_a_chat_in_a_different_profile)
    }
    Confirm(s(if (same) R.string.d_open_chat else R.string.d_open_chat_in_another_profile),
        s(if (same) R.string.d_open_chat else R.string.d_switch_profile), close, detail) {
        store.action(R.string.d_can_t_open_link) {
            val existing = store.client.existingChat(key)
            if (store.accountId != current || store.changing) return@action
            check(existing != null)
            if (!same) store.switchTo(key.accountId)
            if (store.accountId == key.accountId) store.pendingChat = key
        }
    }
}

private data class Prompt(val title: String, val detail: String? = null, val button: Int? = null)

@Composable
private fun LinkScan.prompt() = when (action) {
    Contact -> Prompt(s(R.string.d_chat_with_arg, label), button = R.string.d_start_chat)
    Group -> Prompt(s(R.string.d_join_group), s(R.string.d_join_the_group_arg, label), R.string.d_join)
    Broadcast -> Prompt(s(R.string.d_join_channel), s(R.string.d_join_the_channel_arg, label), R.string.d_join)
    Mismatch -> Prompt(s(R.string.d_invite_doesn_t_match), s(R.string.d_this_doesn_t_match_the_person_digues_knows_ask_for_a_new_invite))
    MissingAddress -> Prompt(s(R.string.d_incomplete_invite), s(R.string.d_ask_them_to_send_a_new_invite_link))
    Relay -> Prompt(s(R.string.d_add_relay),
        s(R.string.d_contacts_will_reach_you_through_arg_which_can_see_when_you_send_and_re_f37e7c41, label), R.string.d_add_relay)
    Backup -> Prompt(s(R.string.d_second_device),
        s(R.string.d_both_devices_stay_connected_to_the_same_profile_keep_the_other_device), R.string.d_add_profile)
    BackupTooNew -> Prompt(s(R.string.d_second_device), s(R.string.d_the_other_device_uses_a_newer_version_update_digues_first))
    Withdraw -> Prompt(s(R.string.d_turn_off_invite_link),
        s(R.string.d_this_is_your_own_invite_link_once_it_s_off_nobody_can_use_it_to_reach), R.string.d_turn_off)
    Revive -> Prompt(s(R.string.d_turn_on_invite_link), button = R.string.d_turn_on)
    Proxy -> Prompt(s(R.string.d_use_proxy), s(R.string.d_connect_through_the_proxy_arg_arg, label, result.port.toString()),
        R.string.d_use_proxy)
    Web -> Prompt(s(R.string.d_open_link), label, R.string.d_open)
    LinkAction.Text -> Prompt(s(R.string.d_scanned_text), label, R.string.d_copy)
    Unsupported -> Prompt(s(R.string.d_can_t_open_link), s(R.string.d_this_link_doesn_t_work_in_digues))
}

@Composable
internal fun JoinPrompt(input: String, close: () -> Unit) {
    val nav = LocalNav.current
    val id = nav.accountId
    val store = LocalStore.current
    val context = LocalContext.current
    val activity = LocalActivity.current
    var result by remember(input, id) { mutableStateOf<LinkScan?>(null) }
    var running by remember(input, id) { mutableStateOf(false) }
    LaunchedEffect(input, id) {
        val scan = optional { store.client.inspectLink(id, input) }
        ensureActive()
        if (store.accountId != id) return@LaunchedEffect
        if (scan == null) {
            close()
            store.error = R.string.d_this_link_doesn_t_work
        } else result = scan
    }
    val scan = result ?: return
    val prompt = scan.prompt()
    fun accept() {
        if (running || store.changing || store.accountId != id) return
        if (scan.action != Backup) close()
        when (scan.action) {
            Web -> openExternal(store, activity, scan.label)
            LinkAction.Text -> context.copyText(scan.label)
            Contact, Group, Broadcast -> store.action(R.string.d_can_t_open_link) {
                val chat = ChatInvitation(id, scan.result, scan.code).join(store.client)
                if (store.accountId == id) {
                    nav.home()
                    nav.chat(chat.chatId)
                }
            }
            Relay -> store.action { store.addRelay(id, scan.code) }
            Backup -> {
                running = true
                store.action {
                    try {
                        store.create("", "nine.testrun.org", code = ProfileCode.link(scan.code))
                        close()
                    } finally { running = false }
                }
            }
            Proxy, Revive, Withdraw -> store.action { store.configureFromScan(scan) }
            Mismatch, MissingAddress, BackupTooNew, Unsupported -> Unit
        }
    }
    val dismiss: () -> Unit = { if (running) store.cancelSetup() else close() }
    AlertDialog(
        onDismissRequest = dismiss, containerColor = colors.surface,
        title = { Text(prompt.title, fontSize = 20.sp, fontWeight = FontWeight.SemiBold, maxLines = 4, overflow = TextOverflow.Ellipsis) },
        text = prompt.detail?.let { detail -> {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                SelectionContainer { Text(detail) }
                if (running) {
                    Spacer(Modifier.height(16.dp))
                    if (store.setupProgress in 1..999) LinearProgressIndicator({ store.setupProgress / 1000f }, Modifier.fillMaxWidth())
                    else LinearProgressIndicator(Modifier.fillMaxWidth())
                }
            }
        } },
        dismissButton = prompt.button?.let { {
            TextButton(onClick = dismiss) { Text(s(R.string.d_cancel)) }
            if (scan.action == Web) TextButton(onClick = { close(); context.copyText(scan.label) }) { Text(s(R.string.d_copy)) }
        } },
        confirmButton = {
            if (!running) TextButton(onClick = ::accept, enabled = !store.changing) {
                Text(s(prompt.button ?: R.string.d_ok), color = if (scan.action == Withdraw) colors.error else accent)
            }
        }
    )
}
