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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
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
import android.net.Uri
import androidx.compose.runtime.saveable.rememberSaveable
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import android.text.format.Formatter
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.lazy.*
import dev.ondori.digues.media.AttachmentDraft

@Composable
internal fun CatalogList(account: Long, base: String, busy: Boolean,
                         destination: String?, useDefault: () -> Unit,
                         pickFile: (Uri) -> Unit, pickRecent: ((ChatMessage, WebxdcContent) -> Unit)?,
                         pick: (CatalogApp) -> Unit) {
    val store = LocalStore.current
    val lib = store.appLibrary
    var items by remember(account, base) { mutableStateOf(lib.cached(account, base)) }
    var recents by remember(account) { mutableStateOf<List<ChatMessage>?>(null) }
    val offline = store.options.offline
    var reload by remember(account, base) { mutableIntStateOf(0) }
    var failed by remember(account, base, reload, offline) { mutableStateOf(false) }
    val missingIcons = remember(account, base, reload, offline) { mutableSetOf<String>() }
    var filter by remember(account) { mutableIntStateOf(0) }
    var query by remember(account) { mutableStateOf("") }
    val target = "$account/$destination/$base"
    var choosing by rememberSaveable { mutableStateOf<String?>(null) }
    val chosen = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        val owner = choosing
        choosing = null
        if (uri != null && target == owner && account == store.accountId && !store.changing && !busy) pickFile(uri)
    }
    LaunchedEffect(account, base, reload, offline) {
        if (items == null) items = lib.saved(account, base)
        if (!offline || items == null) {
            val data = optional { lib.fetch(account, base, force = reload > 0) }
            ensureActive()
            if (data != null) items = data else failed = items == null
        }
    }
    val recent = pickRecent != null
    LaunchedEffect(account, recent) {
        if (recent) recents = optional { lib.recent(account) }
    }
    val matching = remember(items, query, filter) { items?.filter { it.matches(query) &&
        (filter == 0 || (it.category == "game") == (filter == 2)) }.orEmpty() }
    val list = rememberLazyListState()
    LaunchedEffect(account, base, query, filter) { list.scrollToItem(0) }
    val alreadyPinned = if (recent) emptyList() else store.options.profile(account).pins
    val pollName = s(R.string.d_poll)
    Column(Modifier.fillMaxSize()) {
        SearchInput(query, { query = it }, hint = R.string.d_search_apps)
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp).horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
            listOf(R.string.d_all, R.string.d_tools, R.string.d_games).forEachIndexed { index, label ->
                val selected = filter == index
                Text(s(label), Modifier.clip(CircleShape).background(if (selected) accent else secondary.copy(.1f))
                    .clickable { filter = index }.padding(horizontal = 15.dp, vertical = 7.dp),
                    fontWeight = FontWeight.Medium, fontSize = 14.sp, color = if (selected) onAccentText else ink)
            }
            Tool(Icons.Outlined.FolderOpen, R.string.d_select_from_files, tint = accent, enabled = !busy && choosing == null) {
                choosing = target
                try {
                    chosen.launch(arrayOf("*/*"))
                } catch (_: android.content.ActivityNotFoundException) {
                    choosing = null
                    store.error = R.string.d_couldn_t_add_app
                }
            }
        }
        LazyColumn(Modifier.fillMaxSize(), state = list) {
            if (filter == 0 && query.isBlank() && !recents.isNullOrEmpty()) {
                item("recent-$account") {
                    Text(s(R.string.d_recent), Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                        fontWeight = FontWeight.Medium, color = accent, fontSize = 14.sp)
                    LazyRow(contentPadding = PaddingValues(horizontal = 8.dp)) {
                        items(recents.orEmpty(), key = { it.id }) { row ->
                            val key = MessageKey(account, row.id)
                            val app by produceState<WebxdcContent?>(null, key) { value = optional { store.webxdc.load(key) } }
                            val loaded = app
                            Column(Modifier.width(90.dp).clip(RoundedCornerShape(14.dp))
                                .clickable(enabled = loaded != null && !busy) { loaded?.let { pickRecent?.invoke(row, it) } }.padding(7.dp),
                                horizontalAlignment = Alignment.CenterHorizontally) {
                                AppIcon(loaded?.icon, Modifier.size(52.dp))
                                Text(if (loaded?.info?.isPoll == true) s(R.string.d_poll) else loaded?.info?.name.orEmpty(),
                                    Modifier.padding(top = 5.dp), fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                }
            }
            val poll = CatalogApp(AppPin.POLL_ID, pollName, null, "tool", "", null, PollDraft.FILE, null)
            val builtIn = items?.none { it.id == AppPin.POLL_ID } != false && filter != 2 && poll.matches(query)
            if (builtIn) item("built-in") { CatalogRow(account, poll, busy, missingIcons, alreadyPinned.any { it.isPoll }) { pick(poll) } }
            items(matching, key = { "app-" + it.id }) { entry ->
                CatalogRow(account, entry, busy, missingIcons, alreadyPinned.any { it.appId == entry.id }) { pick(entry) }
            }
            if (failed) item {
                val custom = base != AppCatalog.digues
                Column(Modifier.fillMaxWidth().padding(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(s(R.string.d_couldn_t_load_apps), color = secondary, fontSize = 16.sp)
                    if (custom) base.toHttpUrlOrNull()?.host?.let {
                        Text(it, Modifier.padding(top = 4.dp), color = secondary, fontSize = 13.sp)
                    }
                    TextButton({ reload++ }, enabled = !busy) { Text(s(R.string.d_retry)) }
                    if (custom) TextButton(useDefault, enabled = !busy) { Text(s(R.string.d_use_default_catalog)) }
                }
            } else if (items == null) item { Busy(Modifier.height(94.dp)) }
            else if (matching.isEmpty() && !builtIn) item { Hint(s(R.string.d_no_results)) }
        }
    }
}

@Composable
private fun CatalogRow(account: Long, item: CatalogApp, busy: Boolean, missing: MutableSet<String>, added: Boolean,
                       click: () -> Unit) {
    val lib = LocalStore.current.appLibrary
    val url = item.icon
    val image by key(account, url) {
        produceState(url?.let { lib.warm(account, it) }, missing) {
            if (url != null && value == null && url !in missing) {
                value = lib.icon(account, url)
                if (value == null) missing.add(url)
            }
        }
    }
    val unavailable = s(R.string.d_already_in_the_attachment_bar)
    val state = if (added) Modifier.alpha(.5f).semantics { stateDescription = unavailable } else Modifier
    Row(Modifier.fillMaxWidth().then(state).clickable(enabled = !busy && !added, onClick = click)
        .heightIn(min = 70.dp).padding(horizontal = 15.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(13.dp), verticalAlignment = Alignment.CenterVertically) {
        if (item.id == AppPin.POLL_ID) Box(Modifier.size(48.dp).background(Color(0xFFEE7763), RoundedCornerShape(13.dp)),
            contentAlignment = Alignment.Center) { Icon(Icons.Outlined.Poll, null, tint = Color.White) }
        else AppIcon(image, Modifier.size(48.dp))
        Column(Modifier.weight(1f)) {
            Text(if (item.id == AppPin.POLL_ID) s(R.string.d_poll) else item.name, color = ink, fontWeight = FontWeight.Medium,
                fontSize = 16.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            item.summary?.let { summary ->
                Text(summary, color = secondary, fontSize = 14.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
internal fun AppPicker(draft: AttachmentDraft) {
    val account = draft.c.account
    var selected by remember(draft) { mutableStateOf<CatalogApp?>(null) }
    var recent by remember(draft) { mutableStateOf<Pair<ChatMessage, WebxdcContent>?>(null) }
    var uri by remember(draft) { mutableStateOf<Uri?>(null) }
    CatalogList(account, draft.store.options.catalogUrl, draft.busy, draft.c.key.chatId.toString(), {
        if (draft.store.accountId == account) draft.store.update { it.copy(catalogUrl = AppCatalog.digues) }
    }, { uri = it }, { m, app ->
        if (app.info.isPoll) draft.tab = "poll" else recent = m to app
    }) {
        if (it.id == AppPin.POLL_ID) draft.tab = "poll" else selected = it
    }
    val entry = selected
    val last = recent
    val local = uri
    if (entry != null || last != null || local != null) {
        val chat = draft.c.info?.name ?: draft.c.summary?.name.orEmpty()
        val name = entry?.name ?: last?.second?.info?.name ?: s(R.string.d_app)
        val details = listOfNotNull(name, entry?.description?.take(380), entry?.bytes?.let {
            Formatter.formatShortFileSize(LocalContext.current, it)
        }).joinToString("\n")
        Confirm(s(R.string.d_send_to_arg, chat), s(R.string.d_send), { selected = null; recent = null; uri = null }, details) {
            draft.sendApp(entry, last?.first, uri = local)
        }
    }
}

@Composable
internal fun PinnedApp(draft: AttachmentDraft, pin: AppPin) {
    val chat = draft.c.info?.name ?: draft.c.summary?.name.orEmpty()
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(72.dp).clip(RoundedCornerShape(15.dp)).background(accent.copy(.1f))) {
            PinIcon(draft.c.account, pin.copy(icon = ""), Icons.Outlined.Widgets, accent)
        }
        Text(pin.name, fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
        pin.summary?.let { Text(it, color = secondary, fontSize = 15.sp, maxLines = 6, overflow = TextOverflow.Ellipsis) }
        Primary(s(R.string.d_send_to_arg, chat), enabled = !draft.busy) { draft.sendApp(pin = pin) }
    }
}
