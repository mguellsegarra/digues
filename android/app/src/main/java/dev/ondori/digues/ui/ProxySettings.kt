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

@Composable
internal fun AdvancedSettings() {
    val nav = LocalNav.current
    SettingsPage(s(R.string.d_advanced)) {
        SettingsContent(load = { id -> config(id, "bcc_self") }) { profile ->
            Section(s(R.string.d_devices)) {
                profile.Toggle("bcc_self", s(R.string.d_send_copies_to_my_devices), Icons.Outlined.Devices,
                    s(R.string.d_keeps_this_profile_in_sync_on_your_other_devices))
            }
            Hint(s(R.string.d_digues_turns_this_on_when_you_link_a_device))
        }
        Section(s(R.string.d_connection)) {
            ActionRow(s(R.string.d_proxy), Icons.Outlined.Shield) { nav.go(Screen.Proxy) }
        }
    }
}

@Composable
internal fun ProxySettings() {
    val store = LocalStore.current
    val id = LocalNav.current.accountId
    var list by remember(id) { mutableStateOf<ProxyList?>(null) }
    var failed by remember(id) { mutableStateOf(false) }
    var busy by remember(id) { mutableStateOf(false) }
    var adding by remember(id) { mutableStateOf(false) }
    var expanded by remember(id) { mutableStateOf<String?>(null) }
    var proposal by remember(id) { mutableStateOf<LinkScan?>(null) }
    var scan by remember(id) { mutableStateOf(false) }
    var options by remember(id) { mutableStateOf<String?>(null) }
    var deleting by remember(id) { mutableStateOf<String?>(null) }
    var showing by remember(id) { mutableStateOf<String?>(null) }
    val context = LocalContext.current
    suspend fun reload() {
        val records = optional { store.client.proxyList(id) }
        currentCoroutineContext().ensureActive()
        if (id != store.accountId) return
        failed = records == null
        if (records != null) list = records
    }
    fun change(action: suspend CoreClient.() -> Unit) {
        if (busy || id != store.accountId || store.changing) return
        expanded = null
        busy = true
        store.action {
            try {
                store.client.action()
            } finally {
                store.reconcile(restart = true)
                try { reload() } finally { busy = false }
            }
        }
    }
    LaunchedEffect(id) { reload() }
    if (scan) {
        BackHandler { scan = false }
        Scanner({ scan = false }) { url ->
            scan = false
            if (busy || id != store.accountId || store.changing) return@Scanner
            busy = true
            store.action {
                try {
                    val candidate = store.client.inspectProxy(id, url)
                    if (store.accountId == id && !store.changing) proposal = candidate
                } finally { busy = false }
            }
        }
        return
    }
    SettingsPage(s(R.string.d_proxy), loading = busy) {
        val current = list
        if (failed) Section {
            ActionRow(s(R.string.d_retry), Icons.Outlined.Refresh, s(R.string.d_couldn_t_load_items)) { store.action { reload() } }
        }
        if (current == null) {
            if (!failed) Box(Modifier.fillMaxWidth().height(116.dp)) { Busy() }
            return@SettingsPage
        }
        Section {
            ToggleRow(s(R.string.d_use_proxy), current.enabled, enabled = !busy) { on ->
                if (on && current.urls.isEmpty()) adding = true
                else change { setConfig(id, "proxy_enabled", if (on) "1" else "0") }
            }
        }
        Hint(s(R.string.d_a_proxy_helps_when_your_network_blocks_your_relay_it_sees_which_relay))
        if (current.urls.isNotEmpty()) Section(s(R.string.d_proxies)) {
            for (url in current.urls) key(id, url) {
                val host = ProxyList.host(url) ?: s(R.string.d_proxy)
                val open = expanded == url
                fun more() { expanded = null; options = url }
                RemovableSetting(!busy, open, { expanded = if (it) url else null }, R.string.d_delete,
                    remove = { deleting = url }, share = { showing = url }) {
                    ActionRow(host, detail = ProxyList.type(url), trailing = {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            if (current.active == url) Icon(Icons.Outlined.Check, s(R.string.d_in_use), tint = accent)
                            Tool(Icons.Outlined.MoreVert, R.string.d_more, tint = secondary) { if (!busy) more() }
                        }
                    }, modifier = Modifier.combinedClickable(enabled = !busy, onLongClick = ::more) {
                        expanded = null
                        if (!open && url != current.active) change { setProxy(id, url) }
                    })
                }
            }
        }
        Section {
            ActionRow(s(R.string.d_add_proxy), Icons.Outlined.Add) { if (!busy) adding = true }
            ActionRow(s(R.string.d_scan_qr_code), Icons.Outlined.QrCodeScanner) { if (!busy) scan = true }
        }
    }
    proposal?.let { selected ->
        Confirm(s(R.string.d_use_proxy), s(R.string.d_use_proxy), { proposal = null },
            s(R.string.d_connect_through_the_proxy_arg_arg, selected.label, selected.result.port.toString())) {
            change { applyLinkSettings(selected) }
        }
    }
    if (adding) {
        StringPrompt(s(R.string.d_add_proxy), "", { adding = false }, s(R.string.d_proxy_link), secret = true) { url ->
            adding = false
            change { setProxy(id, url) }
        }
    }
    options?.let { url ->
        Sheet({ options = null }) {
            ActionRow(s(R.string.d_share), Icons.Outlined.Share) { options = null; showing = url }
            ActionRow(s(R.string.d_delete), Icons.Outlined.DeleteOutline, danger = true) { options = null; deleting = url }
        }
    }
    showing?.let { url ->
        SecureSurface()
        Sheet({ showing = null }) {
            Column(Modifier.fillMaxWidth().padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Text(ProxyList.host(url) ?: s(R.string.d_proxy), fontSize = 21.sp, fontWeight = FontWeight.SemiBold)
                QrImage(url, Modifier.width(240.dp))
                Text(s(R.string.d_scan_this_code_on_another_device_to_use_the_same_proxy),
                    color = secondary, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                Primary(s(R.string.d_share_link)) { store.action { context.shareText(url) } }
            }
        }
    }
    deleting?.let { url ->
        Confirm(s(R.string.d_delete_proxy), s(R.string.d_delete), { deleting = null }, ProxyList.host(url), true) {
            change { deleteProxy(id, url) }
        }
    }
}
