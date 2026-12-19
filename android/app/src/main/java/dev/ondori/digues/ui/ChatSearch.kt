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
import androidx.compose.animation.*
import androidx.compose.animation.core.tween
import androidx.compose.foundation.lazy.*
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.time.LocalDate

private data class SearchFilter(val term: String, val sender: Long?) {
    val empty get() = term.isEmpty() && sender == null
}

internal class ChatSearch(private val c: ChatController) {
    private val engine = MessageSearch(c.client, c.account)
    private val serial = Mutex()
    var query by mutableStateOf(c.search)
    var sender by mutableStateOf<ContactInfo?>(null)
    var pickSender by mutableStateOf(false)
    var calendar by mutableStateOf<LocalDate?>(null)
    var selectedDay by mutableStateOf<LocalDate?>(null)
    var showList by mutableStateOf(false)
    var retry by mutableIntStateOf(0)
    var retryPage by mutableIntStateOf(0)
    var failed by mutableStateOf(false)
        private set
    var ids by mutableStateOf<List<Long>>(emptyList())
        private set
    var index by mutableIntStateOf(0)
        private set
    var hits by mutableStateOf<List<SearchHit>>(emptyList())
        private set
    var cursor by mutableIntStateOf(0)
        private set
    var pageFailed by mutableStateOf(false)
        private set
    private var resolved by mutableStateOf<SearchFilter?>(null)
    private val filter get() = SearchFilter(query.trim(), sender?.id)
    val ready get() = filter == resolved && !failed
    val hasList get() = showList && ready && (cursor > 0 || pageFailed || ids.isEmpty())

    fun choose(position: Int) {
        if (!ready || position !in ids.indices) return
        index = position
        c.reveal(ids[position])
        showList = false
    }

    fun close() {
        c.searching = false
        c.search = ""
        c.searchMatches = emptySet()
    }

    suspend fun observe() {
        val request = filter
        selectedDay = null
        failed = false
        if (request.empty) {
            resolved = null
            c.search = ""
            c.searchMatches = emptySet()
            ids = emptyList()
            hits = emptyList()
            cursor = 0
            showList = false
            return
        }
        c.store.events.filter { it.overflow || it.affects(c.key) && it.kind in setOf("MsgsChanged", "IncomingMsg", "IncomingMsgBunch") }
            .map { Unit }.onStart { emit(Unit) }.conflate().collect {
                delay(200)
                serial.withLock {
                    val result = optional { engine.ids(request.term, c.chat, request.sender) }
                    currentCoroutineContext().ensureActive()
                    if (request != filter) return@withLock
                    failed = result == null
                    if (result == null) return@withLock
                    val previous = ids.getOrNull(index)
                    val selected = result.retainResult(previous)
                    val count = if (resolved == request) cursor else 0
                    val refresh = minOf(result.size, maxOf(count, if (showList) 40 else 0))
                    val first = if (refresh == 0) emptyList() else optional { details(result, 0, refresh, request.term) }
                    currentCoroutineContext().ensureActive()
                    if (request != filter) return@withLock
                    hits = first.orEmpty()
                    pageFailed = first == null
                    cursor = if (pageFailed) 0 else refresh
                    val changed = resolved != request || previous != result.getOrNull(selected)
                    ids = result
                    index = selected
                    resolved = request
                    c.searchMatches = result.toSet()
                    c.search = request.term
                    if (changed && !showList) result.getOrNull(index)?.let(c::reveal)
                }
            }
    }

    private suspend fun details(ids: List<Long>, from: Int, end: Int, term: String): List<SearchHit> {
        val clean = c.store.options.cleanReceived
        val rules = c.store.filters
        return withContext(Dispatchers.Default) {
            val messages = ids.subList(from, end).chunked(80).flatMap { engine.messages(it) }
            messages.filter { it.chatId == c.chat }.map { m ->
                val author = m.sender
                val row = ChatListItem(c.chat, m.senderName, author.color, "Single", avatarPath = author.profileImage)
                SearchHit(row, m, m.searchSnippet(term, clean, rules))
            }
        }
    }

    suspend fun more() = serial.withLock {
        val request = resolved ?: return@withLock
        if (!showList || !ready || cursor >= ids.size) return@withLock
        val end = minOf(cursor + 40, ids.size)
        val rows = optional { details(ids, cursor, end, request.term) }
        currentCoroutineContext().ensureActive()
        if (!showList || filter != request) return@withLock
        pageFailed = rows == null
        if (rows != null) {
            hits = hits + rows
            cursor = end
        }
    }

    suspend fun jump(date: LocalDate) {
        val target = optional { engine.firstOnDay(c.chat, date, nearest = true) }
        currentCoroutineContext().ensureActive()
        if (selectedDay != date) return
        selectedDay = null
        if (target == null) c.store.error = R.string.d_no_results
        else {
            showList = false
            c.reveal(target)
        }
    }
}

@Composable
internal fun rememberChatSearch(c: ChatController): ChatSearch? {
    if (!c.searching) return null
    val search = remember(c) { ChatSearch(c) }
    LaunchedEffect(search, search.query.trim(), search.sender?.id, search.retry) { search.observe() }
    LaunchedEffect(search, search.selectedDay) { search.selectedDay?.let { search.jump(it) } }
    LaunchedEffect(search, search.showList, search.ready, search.retryPage) {
        if (search.cursor == 0 && !search.pageFailed || search.retryPage > 0) search.more()
    }
    if (search.pickSender) SenderPicker(c, search)
    search.calendar?.let { date ->
        CalendarPicker(date, { search.calendar = null }) {
            search.calendar = null
            search.selectedDay = it
        }
    }
    return search
}

@Composable
internal fun SearchHeader(s: ChatSearch) {
    Row(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 6.dp, vertical = 5.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        GlassPanel { PanelButton(Icons.Outlined.Close, R.string.d_close, Modifier.size(46.dp)) { s.close() } }
        GlassPanel(Modifier.weight(1f)) {
            SearchInput(s.query, { s.query = it }, autoFocus = true, hint = R.string.d_search_messages, embedded = true)
        }
    }
    val sender = s.sender
    if (sender != null) {
        val name = if (sender.id == 1L) s(R.string.d_you) else sender.displayName
        val remove = s(R.string.d_remove_sender_arg, name)
        GlassPanel(Modifier.padding(start = 7.dp, bottom = 4.dp)) {
            Row(Modifier.clickable { s.sender = null }.semantics { contentDescription = remove }.heightIn(min = 40.dp)
                .padding(start = 5.dp, end = 12.dp), horizontalArrangement = Arrangement.spacedBy(7.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Avatar(name, sender.color, sender.profileImage, 30.dp)
                Text(name, Modifier.weight(1f, fill = false), color = ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Icon(Icons.Outlined.Close, null, Modifier.size(18.dp), tint = secondary)
            }
        }
    }
}

@Composable
internal fun SearchControls(c: ChatController, search: ChatSearch) {
    val matches = search.ids
    val count = matches.size
    val entry = search.index
    val motion = !c.store.power.reduceMotion
    val keyboard = LocalSoftwareKeyboardController.current
    Row(Modifier.fillMaxWidth().navigationBarsPadding().padding(start = 7.dp, end = 7.dp, top = 5.dp, bottom = 9.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        GlassPanel(Modifier.weight(1f)) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 3.dp).heightIn(min = 44.dp),
                verticalAlignment = Alignment.CenterVertically) {
                val slot = Modifier.size(44.dp)
                PanelButton(Icons.Outlined.CalendarMonth, R.string.d_jump_to_date, slot, tint = accent) {
                    search.calendar = LocalDate.now()
                }
                if (c.info?.group == true) PanelButton(Icons.Outlined.PersonSearch, R.string.d_search_by_sender, slot,
                    tint = accent) { search.pickSender = true }
                Box(Modifier.weight(1f).padding(horizontal = 6.dp)) {
                    when {
                        search.failed -> TextButton({ search.retry++ }) { Text(s(R.string.d_retry)) }
                        search.ready -> {
                            val label = when {
                                count == 0 -> s(R.string.d_no_results)
                                search.showList -> pluralStringResource(R.plurals.d_count_messages, count, count)
                                else -> s(R.string.d_count_of_count, entry + 1, count)
                            }
                            AnimatedContent(label, transitionSpec = {
                                fadeIn(tween(if (motion) 180 else 0)) togetherWith fadeOut(tween(if (motion) 100 else 0))
                            }, label = "matches") { text ->
                                Text(text, color = secondary, fontSize = 15.sp, maxLines = 2,
                                    overflow = TextOverflow.Ellipsis, lineHeight = 18.sp)
                            }
                        }
                    }
                }
                if (search.ready && count > 0) {
                    PanelButton(if (search.showList) Icons.Outlined.ChatBubbleOutline else Icons.AutoMirrored.Outlined.FormatListBulleted,
                        if (search.showList) R.string.d_show_as_chat else R.string.d_show_as_list, slot, tint = accent) {
                        keyboard?.hide()
                        search.showList = !search.showList
                    }
                }
            }
        }
        if (search.ready && !search.showList && count > 0) GlassPanel {
            Row(Modifier.padding(horizontal = 3.dp)) {
                PanelButton(Icons.Outlined.KeyboardArrowUp, R.string.d_older_result, Modifier.size(44.dp),
                    tint = accent, enabled = entry < count - 1) { search.choose(entry + 1) }
                PanelButton(Icons.Outlined.KeyboardArrowDown, R.string.d_newer_result, Modifier.size(44.dp),
                    tint = accent, enabled = entry > 0) { search.choose(entry - 1) }
            }
        }
    }
}

@Composable
internal fun ChatSearchResults(search: ChatSearch, modifier: Modifier) {
    val term = search.query.trim()
    val positions = remember(search.ids) { search.ids.withIndex().associate { it.value to it.index } }
    LazyColumn(modifier.background(colors.surface).overlayInput()) {
        items(search.hits, key = { it.message.id }) { row ->
            SearchResultRow(row, term) { positions[row.message.id]?.let(search::choose) }
        }
        if (search.pageFailed) item {
            ActionRow(s(R.string.d_retry), Icons.Outlined.Refresh, s(R.string.d_couldn_t_load_items)) { search.retryPage++ }
        } else if (search.cursor < search.ids.size) item {
            LaunchedEffect(search, search.cursor) { search.more() }
            Busy(Modifier.height(52.dp))
        } else if (search.hits.isEmpty()) item {
            EmptyLabel(s(R.string.d_no_results), Modifier.heightIn(min = 160.dp))
        }
    }
}

@Composable
private fun SenderPicker(c: ChatController, search: ChatSearch) {
    val close = { search.pickSender = false }
    var revision by remember { mutableIntStateOf(0) }
    var loaded by remember(c) { mutableStateOf(c.members) }
    var failed by remember(c) { mutableStateOf(false) }
    LaunchedEffect(revision) {
        val list = optional {
            val ids = c.client.rpc<List<Long>>("get_chat_contacts", c.account, c.chat)
            c.client.resolveMembers(c.account, ids)
        }
        ensureActive()
        failed = list == null
        if (list != null) loaded = list
    }
    Sheet(close) {
        Header(s(R.string.d_search_by_sender)) { Tool(Icons.Outlined.Close, R.string.d_cancel, onClick = close) }
        LazyColumn(Modifier.fillMaxWidth().heightIn(max = 440.dp)) {
            if (search.sender != null) item { ActionRow(s(R.string.d_any_sender), Icons.Outlined.Group) {
                search.sender = null
                close()
            } }
            items(loaded.orEmpty(), key = { it.id }) { person ->
                val shown = if (person.id == 1L) person.copy(displayName = s(R.string.d_you)) else person
                ContactRow(shown) { search.sender = person; close() }
            }
            if (failed) item { ActionRow(s(R.string.d_retry), Icons.Outlined.Refresh) { revision++ } }
            else if (loaded == null) item { Busy(Modifier.height(90.dp)) }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CalendarPicker(date: LocalDate, dismiss: () -> Unit, select: (LocalDate) -> Unit) {
    val day = 86_400_000L
    val today = LocalDate.now()
    val allowed = remember(today) {
        object : SelectableDates {
            override fun isSelectableDate(utcTimeMillis: Long) = utcTimeMillis <= today.toEpochDay() * day
            override fun isSelectableYear(year: Int) = year <= today.year
        }
    }
    val state = rememberDatePickerState(initialSelectedDateMillis = date.toEpochDay() * day, selectableDates = allowed)
    DatePickerDialog(onDismissRequest = dismiss,
        confirmButton = {
            TextButton({ state.selectedDateMillis?.let { select(LocalDate.ofEpochDay(Math.floorDiv(it, day))) } },
                enabled = state.selectedDateMillis != null) { Text(s(R.string.d_go)) }
        },
        dismissButton = { TextButton(dismiss) { Text(s(R.string.d_cancel)) } }
    ) { DatePicker(state) }
}
