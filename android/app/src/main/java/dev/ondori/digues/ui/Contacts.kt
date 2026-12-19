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
import android.util.Patterns
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextAlign
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.onStart

@Composable
internal fun matchText(value: String, query: String): AnnotatedString {
    val tint = accent
    return remember(value, query, tint) {
        buildAnnotatedString {
            append(value)
            for (hit in SearchText.ranges(value, query)) {
                addStyle(SpanStyle(color = tint, fontWeight = FontWeight.Bold), hit.first, hit.last + 1)
            }
        }
    }
}

@Composable
internal fun SearchInput(query: String, change: (String) -> Unit, autoFocus: Boolean = false, hint: Int = R.string.d_search,
                         embedded: Boolean = false) {
    val focus = remember { FocusRequester() }
    LaunchedEffect(autoFocus) { if (autoFocus) focus.requestFocus() }
    val frame = if (embedded) Modifier else Modifier.padding(horizontal = 12.dp, vertical = 8.dp)
        .clip(CircleShape).background(colors.surfaceVariant)
    Row(Modifier.fillMaxWidth().then(frame).padding(start = 14.dp).heightIn(min = if (embedded) 46.dp else 44.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Outlined.Search, null, tint = secondary, modifier = Modifier.size(21.dp))
        BasicTextField(query, change, Modifier.padding(horizontal = 10.dp).weight(1f).focusRequester(focus),
            singleLine = true, textStyle = TextStyle(color = ink, fontSize = 16.sp), cursorBrush = SolidColor(accent),
            decorationBox = { inner ->
                Box { if (query.isEmpty()) Text(s(hint), color = secondary, fontSize = 16.sp); inner() }
            })
        if (query.isNotEmpty()) Tool(Icons.Outlined.Close, R.string.d_clear_search, tint = secondary) { change("") }
    }
}

@Composable
internal fun contacts(account: Long, revision: Int = 0): List<ContactInfo>? {
    val store = LocalStore.current
    var items by remember(account) { mutableStateOf<List<ContactInfo>?>(null) }
    LaunchedEffect(account, revision) {
        store.events.filter { it.overflow || it.contextId == account && it.kind in setOf("ContactsChanged", "ChatModified") }
            .map { Unit }.onStart { emit(Unit) }
            .conflate().collect {
                val loaded = optional { store.client.rpc<List<ContactInfo>>("get_contacts", account, 0, null) }
                if (loaded != null) items = loaded.filter { it.id > 9 }.sortedBy { it.displayName.lowercase() }
                else store.error = R.string.d_couldn_t_load_items
            }
    }
    return items
}

@Composable
internal fun ContactsScreen(tab: Boolean = false, bottom: Int = 0) {
    val store = LocalStore.current
    val nav = LocalNav.current
    var query by remember { mutableStateOf("") }
    var invite by remember { mutableStateOf(false) }
    var revision by remember { mutableIntStateOf(0) }
    val users = contacts(nav.accountId, revision)
    val filtered = remember(query, users) { users?.filter { it.displayName.contains(query, true) || it.address.contains(query, true) } }
    val account = nav.accountId
    val editable = tab || !store.options.bottomBar || !store.options.contactsTab
    var editing by remember(account) { mutableStateOf(false) }
    var selection by remember(account) { mutableStateOf(emptySet<ContactKey>()) }
    var deleting by remember(account) { mutableStateOf<List<ContactInfo>>(emptyList()) }
    var working by remember(account) { mutableStateOf(false) }
    var revealed by remember(account) { mutableStateOf<ContactKey?>(null) }
    val available = remember(filtered, account) { filtered.orEmpty().mapTo(linkedSetOf()) { ContactKey(account, it.id) } }
    fun closeEdit() {
        if (working) return
        selection = emptySet()
        editing = false
    }
    fun toggle(key: ContactKey) {
        if (working || key !in available) return
        revealed = null
        editing = true
        selection = if (key in selection) selection - key else selection + key
    }
    LaunchedEffect(available, working) {
        if (working || filtered == null) return@LaunchedEffect
        selection = selection.intersect(available)
        if (deleting.any { ContactKey(account, it.id) !in available }) deleting = emptyList()
        if (available.isEmpty()) closeEdit()
    }
    BackHandler(editing) { closeEdit() }
    Column(Modifier.fillMaxSize()) {
        if (editing) {
            Header("", leading = {
                Tool(Icons.Outlined.Close, R.string.d_cancel, enabled = !working) { closeEdit() }
                SelectionCount(selection.size, Modifier.padding(start = 16.dp))
            }) {
                val all = available.isNotEmpty() && selection == available
                Tool(if (all) Icons.Outlined.Deselect else Icons.Outlined.SelectAll,
                    if (all) R.string.d_deselect_all else R.string.d_select_all, enabled = !working && available.isNotEmpty()) {
                    selection = if (all) emptySet() else available
                }
                Tool(Icons.Outlined.DeleteOutline, R.string.d_delete, tint = colors.error, enabled = !working && selection.isNotEmpty()) {
                    deleting = filtered.orEmpty().filter { ContactKey(account, it.id) in selection }
                }
            }
        } else Header(s(if (tab) R.string.d_contacts else R.string.d_new_message), if (tab) null else nav::back) {
            if (editable && available.isNotEmpty()) Tool(Icons.Outlined.Checklist, R.string.d_edit, enabled = !working) {
                revealed = null
                editing = true
            }
            Tool(Icons.Outlined.QrCode2, R.string.d_qr_code) { invite = true }
            Tool(Icons.Outlined.PersonAddAlt, R.string.d_add_contact) { nav.go(Screen.Contact) }
        }
        SearchInput(query, { if (!working) { query = it; revealed = null } })
        LazyColumn(contentPadding = PaddingValues(bottom = (bottom + 24).dp), modifier = Modifier.fillMaxSize()) {
            if (query.isEmpty() && !editing) {
                item {
                    ActionRow(s(R.string.d_new_group), Icons.Outlined.GroupAdd) { nav.go(Screen.Group) }
                    ActionRow(s(R.string.d_new_contact), Icons.Outlined.PersonAdd) { nav.go(Screen.Contact) }
                    ActionRow(s(R.string.d_new_channel), Icons.Outlined.Campaign) { nav.go(Screen.Broadcast) }
                    if (!tab) ActionRow(s(R.string.d_saved_messages), Icons.Outlined.BookmarkBorder) {
                        store.action {
                            val chat = store.client.rpc<Long>("create_chat_by_contact_id", nav.accountId, 1)
                            nav.home()
                            nav.chat(chat)
                        }
                    }
                    HorizontalDivider(color = colors.outlineVariant)
                }
            }
            if (filtered == null) item { Busy(Modifier.height(110.dp)) }
            else if (filtered.isEmpty()) item {
                EmptyLabel(s(if (query.isBlank()) R.string.d_no_contacts_yet_share_your_invite_qr_or_add_a_contact_by_link else R.string.d_no_results),
                    Modifier.heightIn(min = 140.dp))
            } else items(filtered, key = { it.id }) { person ->
                val key = ContactKey(account, person.id)
                RemovableSetting(editable && !editing && !working, revealed == key,
                    { revealed = if (it) key else null }, R.string.d_delete_contact, { deleting = listOf(person) }) {
                    ContactRow(person, query, if (!editing) null else key in selection,
                        if (editable) ({ toggle(key) }) else null, enabled = !working, status = true) {
                        if (editing) toggle(key)
                        else if (revealed != null) revealed = null
                        else store.action {
                            val chat = store.client.chatByPerson(account, person.id) ?: throw UserError(R.string.d_blocked_contact)
                            if (store.accountId != account) return@action
                            if (!tab) nav.home()
                            nav.chat(chat)
                        }
                    }
                }
            }
        }
    }
    if (invite) InviteSheet(nav.accountId) { invite = false }
    if (deleting.isNotEmpty()) {
        val targets = deleting.mapTo(linkedSetOf()) { ContactKey(account, it.id) }
        val single = deleting.singleOrNull()
        val title = if (single != null) s(R.string.d_delete_arg, single.displayName)
            else s(R.string.d_delete_count_contacts_b24c7408, targets.size)
        val button = if (single != null) s(R.string.d_delete_contact) else s(R.string.d_delete_count_contacts, targets.size)
        val detail = if (single != null) R.string.d_this_removes_the_contact_from_your_list_existing_chats_and_messages_ar_4270c619
            else R.string.d_this_removes_these_contacts_from_your_list_existing_chats_and_messages_e368e09c
        Confirm(title, button, { deleting = emptyList() }, s(detail), danger = true) {
            if (working || account != store.accountId || !available.containsAll(targets)) return@Confirm
            working = true
            store.action(R.string.d_couldn_t_delete_contact) {
                try {
                    val failure = store.client.deleteContacts(account, targets)
                    selection = failure?.remaining.orEmpty()
                    editing = failure != null
                    if (failure != null && account == store.accountId) throw failure.error
                } finally {
                    working = false
                    revision++
                }
            }
        }
    }
}

@Composable
internal fun AddContact() {
    val context = LocalContext.current
    val nav = LocalNav.current
    val store = LocalStore.current
    var name by remember { mutableStateOf("") }
    var value by remember { mutableStateOf("") }
    var prompt by remember { mutableStateOf<String?>(null) }
    var scan by remember { mutableStateOf(false) }
    var invite by remember { mutableStateOf(false) }
    val chooseQr = rememberQrPicker({ prompt = it })
    if (scan) {
        Scanner({ scan = false }) { scan = false; prompt = it }
        return
    }
    Column(Modifier.fillMaxSize().imePadding().navigationBarsPadding()) {
        Header(s(R.string.d_new_contact), nav::back) {
            Tool(Icons.Outlined.QrCode2, R.string.d_qr_code) { invite = true }
        }
        Column(Modifier.fillMaxSize().background(colors.background).verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(colors.surface)) {
                ActionRow(s(R.string.d_scan_qr_code), Icons.Outlined.QrCodeScanner) { scan = true }
                HorizontalDivider(Modifier.padding(start = 60.dp), thickness = androidx.compose.ui.unit.Dp.Hairline,
                    color = colors.outlineVariant)
                ActionRow(s(R.string.d_choose_qr_screenshot), Icons.Outlined.PhotoLibrary, onClick = chooseQr)
                HorizontalDivider(Modifier.padding(start = 60.dp), thickness = androidx.compose.ui.unit.Dp.Hairline,
                    color = colors.outlineVariant)
                ActionRow(s(R.string.d_paste_a_link), Icons.Outlined.ContentPaste) {
                    store.action(R.string.d_no_link_copied) {
                        val clip = context.getSystemService(android.content.ClipboardManager::class.java).primaryClip
                        val item = clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)
                        val link = (item?.text ?: item?.uri)?.toString()?.trim().orEmpty()
                        if (link.isEmpty()) throw UserError(R.string.d_no_link_copied)
                        if (store.accountId == nav.accountId) prompt = link
                    }
                }
            }
            InviteCodeField(value, R.string.d_invite_link) { value = it }
            val address = Patterns.EMAIL_ADDRESS.matcher(value.trim()).matches()
            if (address) OutlinedTextField(name, { name = it }, Modifier.fillMaxWidth(), singleLine = true,
                label = { Text(s(R.string.d_name)) }, shape = RoundedCornerShape(14.dp))
            Primary(s(R.string.d_continue), enabled = value.isNotBlank()) {
                if (!address) prompt = value else store.action {
                    val chat = store.client.chatByAddress(nav.accountId, value, name) ?: throw UserError(R.string.d_blocked_contact)
                    if (store.accountId != nav.accountId) return@action
                    nav.home()
                    nav.chat(chat)
                }
            }
        }
    }
    if (invite) InviteSheet(nav.accountId) { invite = false }
    prompt?.let { JoinPrompt(it) { prompt = null } }
}

