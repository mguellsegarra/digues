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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.text.input.KeyboardType
import kotlinx.coroutines.flow.*

@Composable
internal fun PrivacySettings() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val options = store.options
    var choosing by remember { mutableStateOf(false) }
    var selected by remember { mutableStateOf<Pair<ChatKey, Long>?>(null) }
    var editing by remember { mutableStateOf(false) }
    SettingsPage(s(R.string.d_privacy_and_security)) {
        Section {
            ActionRow(s(R.string.d_blocked_contacts), Icons.Outlined.Block) { nav.go(Screen.Blocked) }
            SettingsContent(load = { id -> config(id, "mdns_enabled") }) {
                it.Toggle("mdns_enabled", s(R.string.d_read_receipts), Icons.Outlined.DoneAll,
                    s(R.string.d_show_others_when_you_read_messages_and_see_when_they_read_yours))
            }
            ActionRow(s(R.string.d_disappearing_messages), Icons.Outlined.Timer) { choosing = true }
        }
        Section {
            ToggleRow(s(R.string.android_hide_recents), options.hideInRecents, Icons.Outlined.VisibilityOff,
                s(R.string.android_block_captures)) { v -> store.update { it.copy(hideInRecents = v) } }
            ToggleRow(s(R.string.d_always_relay_calls), options.relayCalls, Icons.Outlined.Call,
                s(R.string.d_the_other_person_won_t_see_your_ip_address_calls_may_sound_worse)) { v ->
                store.update { it.copy(relayCalls = v) }
            }
            ToggleRow(s(R.string.android_photo_metadata), options.stripMetadata, Icons.Outlined.HideImage,
                s(R.string.android_photo_metadata_detail)) { v -> store.update { it.copy(stripMetadata = v) } }
        }
        Section(s(R.string.d_link_previews)) {
            ToggleRow(s(R.string.d_send_link_previews), options.sendPreviews, detail = s(R.string.d_attach_a_preview_to_links_you_send)) { v ->
                store.update { it.copy(sendPreviews = v) }
            }
            ToggleRow(s(R.string.d_load_missing_previews), options.loadPreviews, detail = s(R.string.d_for_links_that_arrive_without_one)) { v ->
                store.update { it.copy(loadPreviews = v) }
            }
        }
        Hint(s(R.string.d_both_settings_load_the_page_from_its_website_which_can_see_your_ip_add_d59ec7aa))
        Section(s(R.string.d_remove_tracking)) {
            ToggleRow(s(R.string.d_pasted_links), options.linkCleaner, detail = s(R.string.d_cleans_links_when_you_paste_them)) { v ->
                store.update { it.copy(linkCleaner = v) }
            }
            ToggleRow(s(R.string.d_received_links), options.cleanReceived, detail = s(R.string.d_cleans_links_in_messages_you_receive)) { v ->
                store.update { it.copy(cleanReceived = v) }
            }
            if (options.linkCleaner || options.cleanReceived) ActionRow(s(R.string.d_filter_list), trailing = {
                Text(s(if (options.trackingLists.isEmpty()) R.string.d_built_in else R.string.d_custom), color = accent)
            }) { editing = true }
        }
        Hint(s(R.string.d_received_messages_are_cleaned_on_this_device_only_the_original_stays_i_d8068e33))
        Section(s(R.string.d_opening_links)) {
            ToggleRow(s(R.string.d_in_app_browser), options.inAppBrowser, detail = s(R.string.d_turn_off_to_use_your_default_browser)) { v ->
                store.update { it.copy(inAppBrowser = v) }
            }
            if (options.inAppBrowser) ToggleRow(s(R.string.d_open_in_apps), options.appLinks, detail = s(R.string.d_use_the_site_s_app)) { v ->
                store.update { it.copy(appLinks = v) }
            }
        }
        Section(s(R.string.d_gif_search)) {
            SecretSetting("klipy", s(R.string.d_klipy_api_key))
            SecretSetting("giphy", s(R.string.d_giphy_api_key))
        }
        Hint(s(R.string.d_type_gif_or_pic_and_a_search_in_a_chat_gif_searches_go_from_this_devic_3d2c4920))
    }
    if (editing) TrackingLists { editing = false }
    if (choosing) ChatPicker(nav.accountId, s(R.string.d_disappearing_messages), { choosing = false }) { key ->
        store.action {
            val chat = store.client.getFullChatById(key)
            require(chat.canSend == true && !chat.isDeviceChat)
            val timer = chat.ephemeralTimer ?: store.client.rpc<Long>("get_chat_ephemeral_timer", key.accountId, key.chatId)
            if (store.accountId == key.accountId && nav.current.screen == Screen.Privacy) selected = key to timer
        }
    }
    selected?.let { (chat, current) ->
        TimerSheet(current, { selected = null }) { value ->
            store.action { store.client.command("set_chat_ephemeral_timer", chat.accountId, chat.chatId, value) }
        }
    }
}

@Composable
private fun TrackingLists(close: () -> Unit) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val scope = rememberCoroutineScope()
    var text by remember { mutableStateOf(store.options.trackingLists.joinToString("\n")) }
    var pending by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Int?>(null) }
    AlertDialog(onDismissRequest = close, containerColor = colors.surface,
        title = { Text(s(R.string.d_custom_filter_list), fontSize = 20.sp, fontWeight = FontWeight.SemiBold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(s(R.string.d_enter_a_removeparam_list_url_or_clear_it_to_use_the_built_in_rules))
                OutlinedTextField(text, { text = it; error = null }, enabled = !pending, maxLines = 6,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri), label = { Text(s(R.string.d_url)) })
                if (pending) LinearProgressIndicator(Modifier.fillMaxWidth())
                error?.let { Text(s(it), color = colors.error) }
            }
        },
        confirmButton = { TextButton(enabled = !pending, onClick = {
            pending = true
            scope.launch {
                try {
                    store.setFilters(nav.accountId, text.lines())
                    close()
                } catch (e: CancellationException) { throw e }
                catch (e: Exception) { error = e.userMessage(R.string.d_couldn_t_load_items) }
                finally { pending = false }
            }
        }) { Text(s(R.string.d_apply)) } },
        dismissButton = { TextButton(onClick = close) { Text(s(R.string.d_cancel)) } })
}

@Composable
internal fun BlockedContacts() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val id = nav.accountId
    var people by remember(id) { mutableStateOf<List<ContactInfo>?>(null) }
    var failed by remember(id) { mutableStateOf(false) }
    var selected by remember { mutableStateOf<ContactInfo?>(null) }
    var deleting by remember { mutableStateOf<ContactInfo?>(null) }
    var revision by remember { mutableIntStateOf(0) }
    var working by remember { mutableStateOf(false) }
    LaunchedEffect(id, revision) {
        store.events.filter { e -> e.overflow || e.kind == "ContactsChanged" && e.contextId == id }.map { Unit }
            .onStart { emit(Unit) }.conflate().collect {
                val list = optional { store.client.rpc<List<ContactInfo>>("get_blocked_contacts", id) }
                ensureActive()
                if (id == store.accountId) {
                    if (list != null) people = list
                    failed = list == null
                }
            }
    }
    fun change(contact: ContactInfo, delete: Boolean) {
        if (working) return
        working = true
        store.action {
            try {
                if (delete) store.client.deleteContact(ContactKey(id, contact.id))
                else store.client.command("unblock_contact", id, contact.id)
                val updated = store.client.rpc<List<ContactInfo>>("get_blocked_contacts", id)
                if (store.accountId != id) return@action
                if (delete && updated.any { it.id == contact.id }) store.error = R.string.d_this_contact_still_has_chats_and_stays_blocked
                people = updated
            } finally { working = false; revision++ }
        }
    }
    Column(Modifier.fillMaxSize().background(colors.background)) {
        Header(s(R.string.d_blocked_contacts), nav::back)
        if (working) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (failed) ActionRow(s(R.string.d_retry), Icons.Outlined.Refresh, s(R.string.d_couldn_t_load_items)) { revision++ }
        val list = people
        if (list == null && !failed) Busy() else LazyColumn(Modifier.fillMaxWidth().weight(1f).navigationBarsPadding(),
            contentPadding = PaddingValues(vertical = 10.dp)) {
            if (list?.isEmpty() == true) item { Section { ActionRow(s(R.string.d_no_blocked_contacts)) } }
            items(list.orEmpty(), key = { it.id }) { contact ->
                Box(Modifier.background(colors.surface)) { ContactRow(contact) { selected = contact } }
            }
            item { Hint(s(R.string.d_blocked_contacts_can_t_message_or_call_you_and_they_aren_t_notified)) }
        }
    }
    selected?.let { contact ->
        Sheet({ selected = null }) {
            Text(contact.displayName, Modifier.padding(18.dp), fontSize = 19.sp, fontWeight = FontWeight.SemiBold)
            ActionRow(s(R.string.d_unblock), Icons.Outlined.LockOpen) { selected = null; change(contact, false) }
            if (contact.id > 9) ActionRow(s(R.string.d_delete_contact), Icons.Outlined.PersonRemove, danger = true) {
                selected = null; deleting = contact
            }
        }
    }
    deleting?.let { contact ->
        Confirm(s(R.string.d_delete_contact), s(R.string.d_delete), { deleting = null }, contact.displayName, true) {
            change(contact, true)
        }
    }
}
