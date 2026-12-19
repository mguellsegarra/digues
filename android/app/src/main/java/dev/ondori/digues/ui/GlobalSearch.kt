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
import androidx.compose.foundation.lazy.*
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.text.style.TextAlign
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import dev.ondori.digues.media.MediaCache
import dev.ondori.digues.media.MediaFile

private enum class Scope(val title: Int, val pane: PeerPane? = null) {
    All(R.string.d_all), Chats(R.string.d_chats), Messages(R.string.d_messages),
    Media(R.string.d_media, PeerPane.Media), Files(R.string.d_files, PeerPane.Files),
    Links(R.string.d_links, PeerPane.Links), Music(R.string.d_music, PeerPane.Music),
    Voice(R.string.d_voice, PeerPane.Voice), Apps(R.string.d_apps, PeerPane.Apps)
}

private val searchEvents = setOf("MsgsChanged", "IncomingMsg", "IncomingMsgBunch", "ChatModified",
    "ChatlistChanged", "ContactsChanged")

private class SearchResults(val engine: GlobalSearchEngine, val term: String, val pane: PeerPane?) {
    private val serial = Mutex()
    var people by mutableStateOf<SearchPeople?>(null)
        private set
    var page by mutableStateOf<SearchPage?>(null)
        private set
    var failed by mutableStateOf(false)
        private set
    var pageFailure by mutableStateOf(false)
        private set
    var loading by mutableStateOf(false)
        private set
    val hasPeople get() = people?.let { it.chats.isNotEmpty() || it.contacts.isNotEmpty() || it.address != null } == true

    suspend fun refresh() = serial.withLock {
        loading = true
        try {
            coroutineScope {
                val peers = if (pane != null) null else async { optional { engine.people(term) } }
                val hits = async { optional { engine.first(term, pane, page) } }
                val names = peers?.await()
                val updated = hits.await()
                ensureActive()
                if (names != null) people = names
                if (updated != null) page = updated
                failed = (peers != null && names == null) || updated == null
                pageFailure = false
            }
        } finally {
            loading = false
        }
    }

    suspend fun next(expected: SearchPage) = serial.withLock {
        if (page !== expected || !expected.more) return@withLock
        loading = true
        try {
            val result = optional { engine.load(expected, term, pane) }
            currentCoroutineContext().ensureActive()
            pageFailure = result == null
            if (result != null) page = result
        } finally {
            loading = false
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun GlobalSearch() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val account = nav.accountId
    val clean = store.options.cleanReceived
    val filters = store.filters
    var query by rememberSaveable(account) { mutableStateOf("") }
    var scope by rememberSaveable(account) { mutableStateOf(Scope.All) }
    val term = query.trim()
    val engine = remember(account, clean, filters) { GlobalSearchEngine(store.client, account, clean, filters) }
    val search = remember(engine, term, scope.pane) { SearchResults(engine, term, scope.pane) }
    val blank = term.isEmpty() && scope.pane == null
    val loop = rememberCoroutineScope()
    var opening by remember { mutableStateOf(false) }
    fun open(id: Long, message: Long? = null) {
        if (store.accountId != account || nav.current.screen != Screen.Search) return
        store.updateProfile(account) { it.rememberSearch(id) }
        nav.chat(id, message)
    }
    fun resolveChat(block: suspend CoreClient.() -> Long?) {
        if (opening) return
        opening = true
        loop.launch {
            try {
                val id = store.client.block() ?: throw UserError(R.string.d_blocked_contact)
                ensureActive()
                open(id)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                store.error = e.userMessage()
            } finally {
                opening = false
            }
        }
    }
    LaunchedEffect(search) {
        if (!blank) store.events.filter { it.overflow || it.contextId == account && it.kind in searchEvents }
            .map { Unit }.onStart { emit(Unit) }.conflate().collect {
                if (term.isNotEmpty()) delay(160)
                search.refresh()
            }
    }
    Column(Modifier.fillMaxSize().navigationBarsPadding().imePadding()) {
        Row(Modifier.statusBarsPadding(), verticalAlignment = Alignment.CenterVertically) {
            Tool(Icons.AutoMirrored.Outlined.ArrowBack, R.string.d_back, onClick = nav::back)
            SearchInput(query, { query = it }, autoFocus = true, hint = R.string.d_search_all_chats)
        }
        val scroll = rememberScrollState()
        PrimaryScrollableTabRow(selectedTabIndex = scope.ordinal, edgePadding = 6.dp, minTabWidth = 48.dp,
            scrollState = scroll, modifier = Modifier.scrollEdges(scroll, colors.surface, 12.dp),
            containerColor = colors.surface, contentColor = accent, divider = {}) {
            for (item in Scope.entries) Tab(scope == item, { scope = item },
                selectedContentColor = accent, unselectedContentColor = secondary) {
                Text(s(item.title), Modifier.heightIn(min = 44.dp).wrapContentHeight().padding(horizontal = 12.dp),
                    fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 1)
            }
        }
        key(scope, term) {
            if (blank) {
                if (scope != Scope.Messages) RecentChats(engine, account) { open(it) }
                else EmptyLabel(s(R.string.d_search_messages))
            } else {
                val people = search.people.takeIf { scope != Scope.Messages }
                val results = search.page.takeIf { scope != Scope.Chats }
                val complete = search.page != null || search.failed
                val hasNames = people != null && search.hasPeople
                val showProgress by produceState(false, search) {
                    delay(240)
                    value = true
                }
                if (!complete && showProgress) Busy() else LazyColumn(Modifier.fillMaxSize()) {
                    if (people != null && hasNames) {
                        item("chats") { ResultHeader(s(R.string.d_chats_and_contacts)) }
                        people.address?.let { address ->
                            item("new") {
                                ActionRow(address, Icons.Outlined.PersonAdd, s(R.string.d_new_chat)) {
                                    resolveChat { chatByAddress(account, address) }
                                }
                            }
                        }
                        items(people.chats, key = { "c" + it.id }) { row -> DialogRow(row, term) { open(row.id) } }
                        items(people.contacts, key = { "p" + it.id }) { user ->
                            ContactRow(user, term) { resolveChat { chatByPerson(account, user.id) } }
                        }
                    }
                    if (results != null) {
                        if (results.hits.isNotEmpty() && scope == Scope.All) item("messages") {
                            ResultHeader(s(R.string.d_messages))
                        }
                        items(results.hits, key = { "m" + it.message.id }) { hit ->
                            SearchResultRow(hit, term) { open(hit.chat.id, hit.message.id) }
                        }
                        if (results.more && !search.failed) item("next") {
                            if (search.pageFailure) {
                                ActionRow(s(R.string.d_retry), Icons.Outlined.Refresh) { loop.launch { search.next(results) } }
                            } else if (results.hits.isEmpty()) {
                                ActionRow(s(R.string.d_load_more_messages)) { loop.launch { search.next(results) } }
                            } else {
                                LaunchedEffect(results, search) { search.next(results) }
                                Busy(Modifier.height(58.dp))
                            }
                        }
                    }
                    if (search.failed) item("retry") {
                        ActionRow(s(R.string.d_retry), Icons.Outlined.Refresh, s(R.string.d_couldn_t_load_items)) {
                            if (!search.loading) loop.launch { search.refresh() }
                        }
                    } else if (complete && !hasNames && results?.more != true && results?.hits.isNullOrEmpty()) item("none") {
                        EmptyLabel(if (term.isEmpty()) s(R.string.d_no_results) else s(R.string.d_no_results_for_arg, term),
                            Modifier.heightIn(min = 140.dp))
                    }
                }
            }
        }
    }
}

@Composable
internal fun SearchResultRow(hit: SearchHit, term: String, click: () -> Unit) {
    val message = hit.message
    val text = if (message.viewType == "Voice" && hit.snippet.isBlank() && message.duration > 0) {
        s(R.string.d_voice_message) + " · " + DisplayTime.duration(message.duration / 1000L)
    } else hit.snippet
    val row = remember(hit, text) { hit.asDialog(text) }
    val thumbnail = message.viewType in listOf("Image", "Video", "Gif", "Sticker") && !message.needsDownload && message.file != null
    DialogRow(row, term, previewLines = 2, preview = if (!thumbnail) null else ({
        val account = LocalNav.current.accountId
        val file by key(account, message.id, message.file) {
            produceState<MediaFile?>(null) { value = MediaCache.describe(account, message) }
        }
        Box(Modifier.padding(end = 7.dp).size(28.dp).clip(RoundedCornerShape(5.dp)).background(colors.surfaceVariant)) {
            file?.let { MediaImage(it, Modifier.fillMaxSize(), max = 140, animate = false) }
        }
    }), onClick = click)
}

@Composable
private fun ResultHeader(title: String, clear: (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().background(colors.surfaceVariant).heightIn(min = 36.dp).padding(start = 16.dp, end = 5.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f).padding(vertical = 7.dp), color = secondary,
            fontWeight = FontWeight.Medium, fontSize = 14.sp)
        if (clear != null) TextButton(onClick = clear) { Text(s(R.string.d_clear_recent_searches), fontSize = 13.sp) }
    }
}

@Composable
private fun RecentChats(engine: GlobalSearchEngine, account: Long, open: (Long) -> Unit) {
    val store = LocalStore.current
    val recent = store.options.profile(account).recentSearches
    val home = store.dialogs?.takeIf { it.accountId == account }
    val suggestions = remember(home) { home?.suggestions().orEmpty() }
    var cached by remember(engine, recent) { mutableStateOf<Map<Long, RecentSearch>>(emptyMap()) }
    LaunchedEffect(engine, recent, home) {
        if (recent.isNotEmpty()) optional { engine.recent(recent) }?.let { loaded ->
            ensureActive()
            cached = loaded.associateBy { it.chat.id }
        }
    }
    val rows = recent.mapNotNull { home?.byId?.get(it) ?: cached[it]?.chat }
    LazyColumn(Modifier.fillMaxSize()) {
        if (suggestions.isNotEmpty()) item("suggestions") {
            LazyRow(Modifier.padding(vertical = 4.dp), contentPadding = PaddingValues(horizontal = 4.dp)) {
                items(suggestions, key = { it.id }) { row ->
                    Column(Modifier.width(80.dp).heightIn(min = 86.dp).clickable { open(row.id) }
                        .padding(start = 6.dp, end = 6.dp, top = 7.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Box {
                            val icon = when {
                                row.isSelfTalk -> Icons.Outlined.BookmarkBorder
                                row.isDeviceTalk -> Icons.Outlined.Devices
                                else -> null
                            }
                            Avatar(row.name, if (icon != null) accentHex else row.color, row.avatarPath, 54.dp, icon = icon)
                            if (row.freshMessageCounter > 0) Box(Modifier.align(Alignment.TopEnd)) {
                                ChatCounter(row, small = true)
                            }
                        }
                        Text(row.name, Modifier.padding(top = 3.dp, bottom = 5.dp), fontSize = 12.sp,
                            lineHeight = 15.sp, color = ink, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
                    }
                }
            }
        }
        if (rows.isNotEmpty()) {
            item("recent") {
                ResultHeader(s(R.string.d_recent)) { store.updateProfile(account) { it.copy(recentSearches = emptyList()) } }
            }
            items(rows, key = { it.id }) { row ->
                val details = cached[row.id]
                val subtitle = when {
                    row.isDeviceTalk -> s(R.string.d_local_system_notices)
                    row.isSelfTalk -> ""
                    details?.count != null -> pluralStringResource(R.plurals.d_count_members, details.count, details.count)
                    details?.peer != null -> contactSubtitle(details.peer)
                    else -> ""
                }
                DialogRow(row.copy(summaryText1 = "", summaryText2 = subtitle, lastMessageType = null,
                    summaryStatus = 0, lastUpdated = null, isPinned = false, lastPoll = false, lastPlace = false)) { open(row.id) }
            }
        }
    }
}
