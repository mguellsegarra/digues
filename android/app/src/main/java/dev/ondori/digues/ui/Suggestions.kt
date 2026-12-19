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
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import androidx.compose.ui.layout.ContentScale
import coil3.compose.AsyncImage

private data class Suggestion(val id: String, val person: ContactInfo? = null, val kind: String? = null,
                              val command: BotCommand? = null)

@Composable
internal fun Suggestions(c: ChatController) {
    val field = c.input
    if (c.editing != null || !field.selection.collapsed || c.attachments.isNotEmpty()) return
    val inline = remember(field.text) { InlineQuery.parse(field.text) }
    if (inline != null) {
        InlineResults(c, inline, false)
        return
    }
    val query = remember(field) { MentionRoster.query(field.text, field.selection.end) }
    val history = c.mentionHistory
    val saved = c.store.options.profile(c.account).mentions
    val suggestions = remember(field.text, query, c.commands, c.roster, history, saved) {
        val commands = BotCommands.suggestions(field.text, c.commands)
        if (commands.isNotEmpty()) commands.map { Suggestion("command-${it.name}", it.bot, command = it) }
        else {
            val kinds = InlineQuery.suggestions(field.text).map { Suggestion("search-$it", kind = it) }
            val people = query?.let { c.roster.suggestions(it.text) }.orEmpty().map { Suggestion("member-${it.id}", person = it) }
            saved.rank(kinds + people, history, Suggestion::id)
        }
    }
    if (suggestions.isEmpty()) return
    LazyColumn(Modifier.fillMaxWidth().heightIn(max = 207.dp)) {
        items(suggestions, key = { it.id }) { row ->
            val kind = row.kind
            val command = row.command
            val member = row.person
            val title = if (command != null) "/" + command.name else if (kind != null) "@$kind" else member?.token.orEmpty()
            val detail = when {
                command != null -> command.description
                kind == "gif" -> s(R.string.d_gif_search)
                kind == "pic" -> s(R.string.d_image_search)
                else -> member?.address?.takeIf { it != title }.orEmpty()
            }
            Row(Modifier.fillMaxWidth().clickable(enabled = !c.sending) {
                when {
                    kind != null -> c.setText("@$kind ")
                    command != null -> c.bot(title, true)
                    query != null && member != null -> c.insertMention(query, member)
                }
            }.heightIn(min = 46.dp).padding(horizontal = 12.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(11.dp)) {
                if (member != null) Avatar(member.token, member.color, member.profileImage, 32.dp)
                else Icon(if (kind == "gif") Icons.Outlined.GifBox else Icons.Outlined.ImageSearch, null, Modifier.size(32.dp), accent)
                Text(title, fontWeight = FontWeight.Medium, fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.widthIn(max = 172.dp))
                Text(detail, Modifier.weight(1f), fontSize = 14.sp, color = secondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (command != null) Tool(Icons.Outlined.NorthWest, R.string.d_edit, Modifier.size(36.dp), secondary) { c.bot(title, false) }
            }
        }
    }
    HorizontalDivider(color = colors.outlineVariant)
}

@Composable
internal fun InlineResults(c: ChatController, query: InlineQuery, fromPanel: Boolean) {
    val store = c.store
    val offline = store.options.offline
    var items by remember(query) { mutableStateOf(emptyList<InlineResult>()) }
    var cursor by remember(query) { mutableStateOf<Int?>(null) }
    var next by remember(query) { mutableStateOf<Int?>(null) }
    var provider by remember(query.kind) { mutableStateOf<InlineSearch?>(null) }
    var loading by remember(query) { mutableStateOf(true) }
    var failed by remember(query) { mutableStateOf(false) }
    var retry by remember(query) { mutableIntStateOf(0) }
    LaunchedEffect(query, cursor, offline, retry) {
        if (offline) return@LaunchedEffect
        loading = true
        failed = false
        if (cursor == null) delay(275)
        val selected = try {
            InlineSearch.forKind(query.kind, store)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            failed = true
            loading = false
            return@LaunchedEffect
        }
        provider = selected
        if (selected != null) {
            val page = optional { selected.page(query.query, cursor ?: selected.first) }
            ensureActive()
            if (page == null) failed = true else {
                items = (items + page.items).distinctBy { it.id }
                next = page.next
            }
        }
        loading = false
    }
    @Composable fun nextPage() {
        if (failed) TextButton({ retry++ }) { Text(s(R.string.d_retry)) }
        else if (next != null) {
            LaunchedEffect(next) { cursor = next }
            Box(Modifier.size(58.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(Modifier.size(23.dp), strokeWidth = 2.dp)
            }
        }
    }
    when {
        offline -> Hint(s(R.string.d_offline_mode))
        items.isNotEmpty() && fromPanel -> LazyVerticalGrid(GridCells.Fixed(3), Modifier.fillMaxSize(),
            contentPadding = PaddingValues(4.dp), horizontalArrangement = Arrangement.spacedBy(3.dp),
            verticalArrangement = Arrangement.spacedBy(3.dp)) {
            items(items, key = { it.id }) { item ->
                InlineTile(c, query, item, true, Modifier.aspectRatio(1.2f))
            }
            if (failed || next != null) item { nextPage() }
        }
        items.isNotEmpty() -> LazyRow(Modifier.height(108.dp), contentPadding = PaddingValues(4.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            items(items, key = { it.id }) { item ->
                InlineTile(c, query, item, false, Modifier.fillMaxHeight().aspectRatio(item.ratio))
            }
            if (failed || next != null) item { nextPage() }
        }
        loading -> LinearProgressIndicator(Modifier.fillMaxWidth())
        failed -> ActionRow(s(if (query.kind == "gif") R.string.d_gifs_couldn_t_load else R.string.d_couldn_t_load_items),
            Icons.Outlined.Refresh, s(R.string.d_retry)) { retry++ }
        provider == null -> GifSetup()
        query.query.isBlank() -> Hint(s(when (provider?.provider) {
            SearchProvider.Klipy -> R.string.d_search_klipy
            SearchProvider.Giphy -> R.string.d_search_giphy
            else -> R.string.d_search_openverse
        }))
        else -> Hint(s(R.string.d_no_results))
    }
}

private val inlineFetches = Semaphore(3)

@Composable
private fun InlineTile(c: ChatController, query: InlineQuery, item: InlineResult, fromPanel: Boolean, modifier: Modifier) {
    val label = s(if (query.kind == "gif") R.string.d_gif else R.string.d_photo)
    val animate = query.kind != "gif" || (c.store.power.gifs && LocalAnimateMedia.current && c.store.foreground)
    key(c.account, item.preview) {
        var failed by remember { mutableStateOf(false) }
        val bytes by produceState<ByteArray?>(null) {
            value = inlineFetches.withPermit {
                optional { PublicWeb.get(item.preview, 3 * 1024 * 1024) { it in InlineSearch.supported }.bytes }
            }
            failed = value == null
        }
        Box(modifier.clip(RoundedCornerShape(8.dp)).background(secondary.copy(.12f))
            .clickable(enabled = !c.sending && !failed) { c.sendInline(query, item, fromPanel) },
            contentAlignment = Alignment.Center) {
            if (failed) Icon(Icons.Outlined.BrokenImage, label, tint = secondary)
            else bytes?.let { data ->
                val preview by key(animate) {
                    produceState<Any?>(if (animate) data else null) {
                        if (!animate) value = withContext(Dispatchers.IO) {
                            dev.ondori.digues.media.MediaCache.firstFrame(data, 480)
                        }
                    }
                }
                AsyncImage(preview, label, Modifier.matchParentSize(), contentScale = ContentScale.Crop)
            }
        }
    }
}

@Composable
internal fun MentionSheet(c: ChatController, person: ContactInfo) {
    val nav = LocalNav.current
    Sheet({ c.contact = null }) {
        Column(Modifier.fillMaxWidth().padding(20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Avatar(person.token, person.color, person.profileImage, 76.dp)
            Text(person.token, Modifier.padding(top = 12.dp), fontSize = 21.sp, fontWeight = FontWeight.Medium)
            if (person.address != person.token) Text(person.address, color = secondary)
            if (person.status.isNotBlank()) Text(person.status, Modifier.padding(top = 12.dp), fontSize = 16.sp)
        }
        ActionRow(s(R.string.d_open_chat), Icons.Outlined.ChatBubbleOutline) {
            c.contact = null
            val origin = nav.current
            c.store.action {
                val chat = c.client.chatByPerson(c.account, person.id) ?: throw UserError(R.string.d_blocked_contact)
                if (c.store.accountId == c.account && nav.current == origin) nav.chat(chat)
            }
        }
    }
}
