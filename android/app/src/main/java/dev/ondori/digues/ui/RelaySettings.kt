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
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.ui.res.pluralStringResource
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.*

private class RelayModel(val store: AppStore, val account: Long) {
    var inventory by mutableStateOf<RelayInventory?>(null)
    var error by mutableStateOf(false)
    var proposed by mutableStateOf<RelayProposal?>(null)
    var subjects by mutableStateOf<List<Pair<String, Int>>?>(null)
    var scanning by mutableStateOf(false)
    var busy by mutableStateOf(false)
    var added by mutableStateOf<String?>(null)
    private val lock = Mutex()

    suspend fun observe() {
        store.events.filter { e -> e.overflow || e.contextId == account &&
            e.kind in setOf("ConnectivityChanged", "AccountsItemChanged", "ConfigSynced", "ImapConnected", "SmtpConnected") }
            .map { Unit }.onStart { emit(Unit) }.conflate().collect { load() }
    }

    suspend fun load() = lock.withLock {
        val next = optional { store.client.readRelays(account, inventory) }
        currentCoroutineContext().ensureActive()
        if (store.accountId != account) return@withLock
        if (next != null) inventory = next
        error = next == null
    }

    fun discover() {
        if (scanning) return
        scanning = true
        store.action {
            try {
                val found = store.client.discoverRelays()
                if (store.accountId == account) subjects = found
            } finally { scanning = false }
        }
    }

    fun inspect(value: String, fromScanner: Boolean = false) {
        if (busy) return
        busy = true
        store.action {
            try {
                val proposal = store.client.inspectRelay(account, value, fromScanner)
                if (store.accountId == account) proposed = proposal
            } finally { busy = false }
        }
    }

    fun change(add: RelayProposal? = null, remove: String? = null) {
        if (busy || store.accountId != account || store.changing) return
        added = null
        busy = true
        store.action {
            try {
                if (add != null) {
                    store.addRelay(account, add.qr)
                    added = add.label.orEmpty()
                } else store.profileOperation {
                    check(store.accountId == account)
                    store.client.removeRelay(account, requireNotNull(remove))
                }
            } finally {
                try { load() } finally { busy = false }
            }
        }
    }
}

@Composable
internal fun RelaySettings() {
    val nav = LocalNav.current
    val store = LocalStore.current
    val model = remember(nav.accountId) { RelayModel(store, nav.accountId) }
    val context = LocalContext.current
    val inventory = model.inventory
    var expanded by remember(model) { mutableStateOf<String?>(null) }
    var scanner by remember(model) { mutableStateOf(false) }
    var paste by remember(model) { mutableStateOf(false) }
    var custom by remember(model) { mutableStateOf(false) }
    var target by remember(model) { mutableStateOf<String?>(null) }
    var removing by remember(model) { mutableStateOf<String?>(null) }
    LaunchedEffect(model) { model.observe() }
    if (scanner) {
        BackHandler { scanner = false }
        Scanner({ scanner = false }) { scanner = false; model.inspect(it, true) }
        return
    }
    SettingsPage(s(R.string.d_relays), loading = model.busy) {
        if (model.error) Section {
            ActionRow(s(R.string.d_retry), Icons.Outlined.Refresh, s(R.string.d_couldn_t_load_items)) { store.action { model.load() } }
        }
        if (inventory == null) {
            if (!model.error) Box(Modifier.fillMaxWidth().height(116.dp)) { Busy() }
            return@SettingsPage
        }
        Section(s(R.string.d_your_relays)) {
            for (address in inventory.addresses) key(model, address) {
                RemovableSetting(inventory.canRemove && !model.busy, expanded == address,
                    { expanded = if (it) address else null }, R.string.d_remove_relay, { removing = address }) {
                    RelayRow(address, inventory.statuses[address], !model.busy) {
                        if (expanded != address) target = address
                        expanded = null
                    }
                }
            }
        }
        Hint(s(if (inventory.canRemove) R.string.d_messages_reach_you_on_each_of_these_addresses_swipe_left_to_remove_one_4232d3b5
            else R.string.d_messages_reach_you_on_each_of_these_addresses))
        Section(s(R.string.d_connection)) {
            ActionRow(s(R.string.d_proxy), Icons.Outlined.Shield) { nav.go(Screen.Proxy) }
        }
        if (inventory.canAdd) {
            Section(s(R.string.d_add_relay)) {
                if (model.added != null) ActionRow(s(R.string.d_relay_added), Icons.Outlined.CheckCircle, model.added)
                ActionRow(s(R.string.d_scan_qr_code), Icons.Outlined.QrCodeScanner) { scanner = true }
                ActionRow(s(R.string.d_paste_a_link), Icons.Outlined.Link) { paste = true }
                ActionRow(s(R.string.d_custom_server_name), Icons.Outlined.Dns) { custom = true }
                val results = model.subjects?.filterNot { it.first in inventory.domains }
                val discovery = when {
                    model.scanning -> s(R.string.d_scanning)
                    results == null -> s(R.string.d_discover_from_contacts)
                    results.isEmpty() -> s(R.string.d_no_new_relays)
                    else -> pluralStringResource(R.plurals.d_found_count_new_relay_inflect_true, results.size, results.size)
                }
                ActionRow(discovery, Icons.Outlined.TravelExplore, s(R.string.d_finds_the_relays_your_contacts_use_on_all_your_profiles),
                    onClick = model::discover)
            }
            Section(s(R.string.d_public_relays)) {
                for ((host, count) in model.subjects.orEmpty()) if (host !in inventory.domains) {
                    CandidateRow(host, pluralStringResource(R.plurals.d_count_contact_inflect_true, count, count), model)
                }
                for ((host, location) in relayLocations) if (host !in inventory.domains) CandidateRow(host, s(location), model)
            }
        }
    }
    if (custom) StringPrompt(s(R.string.d_add_relay), "", { custom = false }, s(R.string.d_custom_server_name)) {
        custom = false
        model.inspect(it)
    }
    if (paste) {
        StringPrompt(s(R.string.d_add_relay), "", { paste = false }, s(R.string.d_paste_a_link), secret = true) {
            paste = false
            model.inspect(it, true)
        }
    }
    model.proposed?.let { addition ->
        val label = addition.label ?: s(R.string.d_relay)
        val profile = store.profile?.name
        val message = if (profile.isNullOrEmpty())
            s(R.string.d_add_arg_as_a_relay_for_this_profile_contacts_will_reach_you_through_it_71e9b0e7, label)
            else s(R.string.d_add_arg_as_a_relay_for_arg_contacts_will_reach_you_through_it_too, label, profile)
        Confirm(s(R.string.d_add_relay), s(R.string.d_add), { model.proposed = null }, message) { model.change(add = addition) }
    }
    target?.let { address -> Sheet({ target = null }) {
        SelectionContainer { Text(address, Modifier.padding(18.dp), fontSize = 17.sp, fontWeight = FontWeight.SemiBold) }
        ActionRow(s(R.string.d_copy_address), Icons.Outlined.ContentCopy) { context.copyText(address); target = null }
        if (inventory?.canRemove == true) ActionRow(s(R.string.d_remove_relay), Icons.Outlined.DeleteOutline, danger = true) {
            target = null; removing = address
        }
    } }
    removing?.let { address ->
        Confirm(s(R.string.d_remove_relay), s(R.string.d_remove), { removing = null },
            s(R.string.d_remove_arg_this_profile_will_no_longer_receive_messages_on_this_addres_8980c7fe, address) + "\n\n" +
                s(R.string.d_messages_that_haven_t_been_downloaded_from_this_relay_may_be_lost), true) {
            model.change(remove = address)
        }
    }
}

@Composable
private fun CandidateRow(domain: String, location: String, model: RelayModel) {
    ActionRow(domain, detail = location, trailing = {
        Icon(Icons.Outlined.AddCircleOutline, s(R.string.d_add_relay), tint = accent, modifier = Modifier.size(23.dp))
    }) { model.inspect(domain) }
}

@Composable
private fun RelayRow(address: String, status: RelayStatus?, enabled: Boolean, click: () -> Unit) {
    val tint = when (status?.connection) {
        RelayLevel.OK -> Color(0xFF31B86F)
        RelayLevel.Warning -> Color(0xFFEEA229)
        RelayLevel.Error -> colors.error
        null -> secondary.copy(.45f)
    }
    Row(Modifier.fillMaxWidth().clickable(enabled = enabled, onClick = click)
        .heightIn(min = 64.dp).padding(horizontal = 18.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(10.dp).background(tint, CircleShape))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(address, fontSize = 16.sp, fontWeight = FontWeight.Medium, color = ink)
            status?.detail?.let { Text(it, fontSize = 14.sp, color = secondary) }
        }
        Box(Modifier.size(28.dp), contentAlignment = Alignment.Center) {
            if (status?.percent != null) {
                val color = when (status.quotaLevel) {
                    RelayLevel.Warning -> Color(0xFFE6A331)
                    RelayLevel.Error -> colors.error
                    else -> ink
                }
                CircularProgressIndicator({ status.percent.coerceIn(0, 100) / 100f }, Modifier.fillMaxSize(),
                    color = color, trackColor = secondary.copy(.32f), strokeWidth = 4.dp, gapSize = 0.dp)
            } else Icon(Icons.Outlined.MoreVert, s(R.string.d_more), tint = secondary, modifier = Modifier.size(22.dp))
        }
    }
}
