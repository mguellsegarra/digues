package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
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
import kotlinx.coroutines.flow.first
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.unit.Dp
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.window.Dialog
import dev.ondori.digues.media.*
import java.io.File

@Composable
internal fun StringPrompt(title: String, initial: String, close: () -> Unit, label: String? = null,
                         secret: Boolean = false, multiline: Boolean = false,
                         valid: (String) -> Boolean = { it.isNotBlank() }, save: (String) -> Unit) {
    var value by remember(initial) { mutableStateOf(initial) }
    if (secret) SecureSurface()
    AlertDialog(onDismissRequest = close, containerColor = colors.surface,
        properties = androidx.compose.ui.window.DialogProperties(securePolicy =
            if (secret) androidx.compose.ui.window.SecureFlagPolicy.SecureOn else androidx.compose.ui.window.SecureFlagPolicy.Inherit),
        title = { Text(title, fontSize = 20.sp, fontWeight = FontWeight.SemiBold) },
        text = {
            OutlinedTextField(value, { value = it }, Modifier.fillMaxWidth(), singleLine = !multiline,
                keyboardOptions = if (secret) androidx.compose.foundation.text.KeyboardOptions(
                    keyboardType = androidx.compose.ui.text.input.KeyboardType.Password, autoCorrectEnabled = false)
                    else androidx.compose.foundation.text.KeyboardOptions.Default,
                visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None,
                label = if (label == null) null else ({ Text(label) }), maxLines = if (multiline) 6 else 1)
        },
        dismissButton = { TextButton(onClick = close) { Text(s(R.string.d_cancel)) } },
        confirmButton = { TextButton(onClick = { save(value.trim()) }, enabled = valid(value.trim())) { Text(s(R.string.d_save)) } })
}

@Composable
internal fun StickerPanel(c: ChatController, panel: KeyboardPanel, page: Int, choose: (Int) -> Unit, insert: (String) -> Unit) {
    val enabled = c.editing == null && c.attachments.isEmpty()
    val pages = if (enabled) 3 else 1
    val pager = rememberPagerState(initialPage = page.coerceIn(0, pages - 1)) { pages }
    val scope = rememberCoroutineScope()
    val searching = panel.searching
    var finishing by remember { mutableStateOf(false) }
    var query by remember(pager.currentPage, searching) { mutableStateOf("") }
    val keyboard = LocalSoftwareKeyboardController.current
    val focus = LocalFocusManager.current
    fun finishSearch(next: () -> Unit = {}) {
        if (!searching) return next()
        if (finishing) return
        finishing = true
        keyboard?.hide()
        scope.launch {
            try {
                // Keep both rows until the IME has relinquished its inset, including during focus handoff.
                withTimeoutOrNull(550) { snapshotFlow { panel.inset() }.first { it == 0 } }
                if (!panel.open || !panel.searching) return@launch
                focus.clearFocus()
                panel.searching = false
                next()
            } finally {
                finishing = false
            }
        }
    }
    BackHandler(searching) { finishSearch() }
    LaunchedEffect(pager, enabled) {
        if (!enabled) {
            if (pager.currentPage != 0) panel.searching = false
            pager.scrollToPage(0)
        }
        else snapshotFlow { pager.settledPage }.collect { choose(it) }
    }

    Column(Modifier.fillMaxSize().background(if (dark) colors.surface else colors.background)) {
        HorizontalDivider(color = colors.outlineVariant, thickness = Dp.Hairline)
        if (searching) {
            val label = when (pager.currentPage) {
                1 -> R.string.d_gif_search
                2 -> R.string.d_search_for_stickers
                else -> R.string.d_search
            }
            SearchInput(query, { query = it }, true, label)
        }
        HorizontalPager(pager, Modifier.weight(1f).fillMaxWidth(), userScrollEnabled = !searching) { index ->
            val selected = index == pager.currentPage
            val lookup = selected && searching
            var mood by remember(lookup) { mutableStateOf<EmojiMood?>(null) }
            val term = if (lookup) query else ""
            val chooseMood = if (lookup) null else { value: EmojiMood? -> mood = value }
            when (index) {
                0 -> EmojiPage(Modifier.fillMaxSize(), term, mood, chooseMood, insert)
                1 -> if (selected) GifPage(c, lookup, term, mood, chooseMood)
                else -> StickerShelf(c, lookup, term, mood, chooseMood)
            }
        }
        PanelTabs(c, pager, searching, { if (searching) finishSearch() else panel.searching = true }) { index ->
            finishSearch { scope.launch { pager.scrollToPage(index) } }
        }
    }
}

@Composable
private fun StickerShelf(
    c: ChatController, searching: Boolean, query: String, mood: EmojiMood?, setMood: ((EmojiMood?) -> Unit)?
) {
    val store = c.store
    val profile = store.options.profile(c.account)
    val library = store.stickers.index(c.account)
    val nav = LocalNav.current
    if (library == null) {
        LaunchedEffect(c.account) { if (optional { store.stickers.load(c.account) } == null) store.error = R.string.d_can_t_add_stickers }
        Busy()
        return
    }
    val packs = remember(library, profile.stickerOrder) { library.order(profile) }
    val favorites = remember(library, profile.favoriteStickers) { profile.favoriteStickers.mapNotNull(library.lookup::get) }
    val recents = remember(library, profile.recentStickers) { profile.recentStickers.mapNotNull(library.lookup::get) }
    var tab by rememberSaveable { mutableStateOf(if (recents.isEmpty()) "" else "/recent") }
    var peek by remember { mutableStateOf<Sticker?>(null) }
    val ordered = remember(library, packs) { packs.flatMap { library.packs[it].orEmpty() } }
    val list = when {
        searching || mood != null -> key(library, query, mood) {
            val matches by produceState<List<Sticker>?>(null) {
                value = withContext(Dispatchers.Default) {
                    if (mood == null) library.filter(query.trim())
                    else ordered.filter { EmojiCatalog.matches(it.tag, mood) }
                }
            }
            matches
        }
        tab == "/favorites" -> favorites
        tab == "/recent" -> recents
        tab == "" -> ordered
        else -> library.packs[tab].orEmpty()
    }
    Column(Modifier.fillMaxSize()) {
        if (!searching && mood == null) LazyRow(Modifier.fillMaxWidth().height(43.dp), contentPadding = PaddingValues(horizontal = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(3.dp), verticalAlignment = Alignment.CenterVertically) {
            item { PackTab("", tab, Icons.Outlined.GridView, s(R.string.d_all_stickers)) { tab = "" } }
            if (favorites.isNotEmpty()) item {
                PackTab("/favorites", tab, Icons.Outlined.StarOutline, s(R.string.android_favorites)) { tab = "/favorites" }
            }
            if (recents.isNotEmpty()) item {
                PackTab("/recent", tab, Icons.Outlined.Schedule, s(R.string.d_recent)) { tab = "/recent" }
            }
            items(packs, key = { it }) { name ->
                PackTab(name, tab, null, name, library.packs[name]?.firstOrNull()?.file) { tab = name }
            }
            item {
                PackTab("/chats", tab, Icons.Outlined.Forum, s(R.string.d_from_chats)) { tab = "/chats" }
            }
            item { Tool(Icons.Outlined.Add, R.string.d_add_stickers, Modifier.size(36.dp), accent) { nav.go(Screen.Stickers) } }
        }
        if (setMood != null) MoodStrip(mood, setMood)
        if (tab == "/chats" && !searching && mood == null) FromChats(c, MediaShelf.Stickers)
        else if (list == null) Busy()
        else if (list.isEmpty()) {
            if (library.files.isEmpty()) ActionRow(s(R.string.d_add_stickers), Icons.Outlined.AddCircleOutline) { nav.go(Screen.Stickers) }
            else EmptyLabel(s(R.string.d_no_results))
        } else key(tab, searching, mood) {
            StickerGrid(list, Modifier.fillMaxSize(), select = { c.sendSticker(it) }, preview = { peek = it })
        }
    }
    peek?.let { StickerPeek(it, { peek = null }, c::sendSticker) }
}

@Composable
internal fun PackTab(id: String, selected: String, icon: ImageVector?, label: String, cover: MediaFile? = null, select: () -> Unit) {
    Box(Modifier.size(36.dp).clip(RoundedCornerShape(10.dp)).background(if (selected == id) accent.copy(.15f) else Color.Transparent)
        .clickable(onClick = select).padding(4.dp), contentAlignment = Alignment.Center) {
        if (icon != null) Icon(icon, label, Modifier.size(24.dp), tint = if (id == selected) accent else secondary)
        if (cover != null) MediaImage(cover, Modifier.fillMaxSize(), max = 96, crop = false, label = label, animate = false)
    }
}

@Composable
internal fun StickerGrid(items: List<Sticker>, modifier: Modifier, select: (Sticker) -> Unit, preview: (Sticker) -> Unit,
                         editor: Boolean = false) {
    LazyVerticalGrid(if (items.size == 4) GridCells.Fixed(4) else GridCells.Adaptive(74.dp), modifier, contentPadding = PaddingValues(5.dp)) {
        items(items, key = { it.key }) { sticker ->
            Box(Modifier.aspectRatio(1f).clip(RoundedCornerShape(14.dp))
                .combinedClickable(onClick = { select(sticker) }, onLongClick = { preview(sticker) })) {
                MediaImage(sticker.file, Modifier.fillMaxSize().padding(6.dp),
                    max = 236, crop = false,
                    label = if (sticker.tag.isBlank()) s(R.string.d_sticker) else s(R.string.d_sticker_arg, sticker.tag))
                if (editor && sticker.tag.isNotBlank()) {
                    Text(StickerIndex.firstTag(sticker.tag), Modifier.align(Alignment.BottomEnd).clearAndSetSemantics { }
                        .padding(2.dp).background(colors.surface.copy(.86f), CircleShape).padding(3.dp),
                        fontSize = 16.sp, lineHeight = 19.sp, maxLines = 1)
                }
            }
        }
    }
}

@Composable
internal fun StickerPeek(item: Sticker, close: () -> Unit, send: ((Sticker) -> Unit)? = null, editable: Boolean = false,
                         sendLabel: Int = R.string.d_send_sticker) {
    val store = LocalStore.current
    val id = item.file.account
    val favorite = item.key in store.options.profile(id).favoriteStickers
    var tagging by remember { mutableStateOf(false) }
    var remove by remember { mutableStateOf(false) }
    Dialog(onDismissRequest = close) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.verticalScroll(rememberScrollState())) {
            if (item.tag.isNotEmpty()) Text(item.tag, fontSize = 34.sp)
            MediaImage(item.file, Modifier.size(228.dp).padding(vertical = 12.dp), max = 700, crop = false, animate = store.power.stickers)
            Surface(shape = RoundedCornerShape(22.dp), modifier = Modifier.widthIn(max = 285.dp)) {
                Column(Modifier.padding(vertical = 5.dp)) {
                    if (send != null) ActionRow(s(sendLabel), Icons.Outlined.NearMe) { close(); send(item) }
                    ActionRow(s(if (favorite) R.string.android_unfavorite else R.string.android_favorite),
                        if (favorite) Icons.Outlined.Star else Icons.Outlined.StarOutline) {
                        store.updateProfile(id) {
                            it.copy(favoriteStickers = if (favorite) it.favoriteStickers - item.key
                                else listOf(item.key) + it.favoriteStickers)
                        }
                        close()
                    }
                    if (editable) {
                        ActionRow(s(R.string.d_sticker_emoji), Icons.Outlined.TagFaces) { tagging = true }
                        ActionRow(s(R.string.d_remove_from_stickers), Icons.Outlined.DeleteOutline, danger = true) { remove = true }
                    }
                }
            }
        }
    }
    if (tagging) StringPrompt(s(R.string.d_sticker_emoji), item.tag, { tagging = false },
        valid = { runCatching { stickerName(item.pack, it, item.name) }.isSuccess }) { tag ->
        store.action { store.stickers.edit(item, tag); close() }
    }
    if (remove) Confirm(s(R.string.d_remove_from_stickers), s(R.string.d_remove), { remove = false }, danger = true) {
        store.action { store.stickers.edit(item, null); close() }
    }
}

@Composable
internal fun StickerSuggestions(c: ChatController) {
    if (c.editing != null || c.attachments.isNotEmpty()) return
    val library = c.store.stickers.index(c.account) ?: return
    val items = remember(library, c.input.text) { library.suggestions(c.input.text) }
    if (items.isEmpty()) return
    LazyRow(Modifier.fillMaxWidth().height(76.dp).padding(5.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        items(items, key = { it.key }) { item ->
            MediaImage(item.file, Modifier.size(66.dp).clip(RoundedCornerShape(10.dp)).clickable(enabled = !c.sending) {
                c.sendSticker(item, clearEmoji = true)
            }, max = 200, crop = false, label = s(R.string.d_sticker_arg, item.tag))
        }
    }
}
