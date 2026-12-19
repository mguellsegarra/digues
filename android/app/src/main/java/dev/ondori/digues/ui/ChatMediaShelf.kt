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
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.ui.window.Dialog
import androidx.compose.material.icons.automirrored.outlined.*
import dev.ondori.digues.media.*

@Composable
internal fun GifPage(
    c: ChatController, searching: Boolean, query: String, mood: EmojiMood?, setMood: ((EmojiMood?) -> Unit)?
) {
    val profile = c.store.options.profile(c.account)
    val favorites = profile.favoriteGifs
    val offline = c.store.options.offline
    var tab by remember(c.account) { mutableStateOf("recent") }
    val active = if (tab == "favorites" && favorites.isEmpty()) "recent" else tab
    val search = active == "search" || mood != null || searching
    Column(Modifier.fillMaxSize()) {
        if (!searching && mood == null) {
            Row(Modifier.fillMaxWidth().height(43.dp).padding(horizontal = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(3.dp), verticalAlignment = Alignment.CenterVertically) {
                PackTab("recent", active, Icons.Outlined.Forum, s(R.string.d_from_chats)) { tab = "recent" }
                if (favorites.isNotEmpty())
                    PackTab("favorites", active, Icons.Outlined.StarOutline, s(R.string.android_favorites)) { tab = "favorites" }
                PackTab("search", active, Icons.AutoMirrored.Outlined.TrendingUp, s(R.string.d_gif_search)) { tab = "search" }
                Text(s(when (active) {
                    "favorites" -> R.string.android_favorites
                    "search" -> R.string.d_gif_search
                    else -> R.string.d_from_chats
                }), Modifier.padding(start = 8.dp), color = secondary, fontSize = 14.sp, fontWeight = FontWeight.Medium)
            }
        }
        if (setMood != null) MoodStrip(mood, setMood)
        if (search) InlineResults(c, InlineQuery("gif", mood?.gifQuery ?: query), true)
        else FromChats(c, MediaShelf.Gifs, favorites, active == "favorites") {
            if (offline) EmptyLabel(s(R.string.d_offline_mode))
            else InlineResults(c, InlineQuery("gif", ""), true)
        }
    }
}

@Composable
internal fun GifSetup() {
    val nav = LocalNav.current
    ActionRow(s(R.string.d_gif_search), Icons.Outlined.Key, s(R.string.d_stickers_and_gifs)) {
        nav.go(Screen.Stickers, argument = "gif")
    }
}

@Composable
internal fun FromChats(
    c: ChatController, shelf: MediaShelf, favorites: List<Long> = emptyList(), savedOnly: Boolean = false,
    empty: @Composable () -> Unit = { EmptyLabel(s(R.string.d_no_results)) }
) {
    val gif = shelf == MediaShelf.Gifs
    var clips by remember(c, shelf) { mutableStateOf<List<ChatClip>?>(null) }
    var selected by remember(c, shelf) { mutableStateOf<ChatClip?>(null) }
    var failed by remember(c, shelf) { mutableStateOf(false) }
    var retry by remember(c, shelf) { mutableIntStateOf(0) }
    LaunchedEffect(c, shelf, retry) {
        failed = false
        val loaded = optional { c.client.chatClips(c.account, shelf, favorites) }
        ensureActive()
        if (c.account != c.store.accountId) return@LaunchedEffect
        if (loaded == null) failed = true else clips = loaded
    }
    val list = remember(clips, savedOnly, favorites) {
        if (!savedOnly) clips else clips?.associateBy { it.source.id }?.let { byId -> favorites.mapNotNull { byId[it] } }
    }
    when {
        failed -> ActionRow(s(R.string.d_couldn_t_load_items), Icons.Outlined.Refresh, s(R.string.d_retry)) { retry++ }
        list == null -> Busy()
        list.isEmpty() -> empty()
        else -> LazyVerticalGrid(if (gif) GridCells.Fixed(3) else GridCells.Adaptive(74.dp),
            Modifier.fillMaxSize(), contentPadding = PaddingValues(5.dp)) {
            items(list, key = { it.source.id }) { clip ->
                val tag = StickerFiles.emoji(clip.source.fileName)
                val label = when {
                    gif -> s(R.string.d_gif)
                    tag != null -> s(R.string.d_sticker_arg, tag)
                    else -> s(R.string.d_sticker)
                }
                MediaImage(clip.file, Modifier.aspectRatio(if (gif) 1.25f else 1f).padding(if (gif) 2.dp else 5.dp)
                    .clip(RoundedCornerShape(8.dp)).combinedClickable(enabled = !c.sending,
                        onClick = { c.sendFromChats(clip) }, onLongClick = { selected = clip }),
                    max = if (gif) 400 else 236, crop = gif, label = label)
            }
        }
    }
    selected?.let { clip ->
        if (gif) GifPreview(c, clip) { selected = null }
        else InspectSticker(c, clip.source, clip) { selected = null }
    }
}

@Composable
private fun GifPreview(c: ChatController, clip: ChatClip, close: () -> Unit) {
    val id = clip.source.id
    val favorite = id in c.store.options.profile(c.account).favoriteGifs
    Dialog(onDismissRequest = close) {
        Surface(shape = RoundedCornerShape(20.dp)) {
            Column(Modifier.widthIn(max = 300.dp).verticalScroll(rememberScrollState())) {
                MediaImage(clip.file, Modifier.fillMaxWidth().aspectRatio(clip.file.size.ratio.coerceIn(.75f, 2f)), crop = false)
                ActionRow(s(R.string.d_send), Icons.AutoMirrored.Outlined.Send) {
                    c.sendFromChats(clip)
                    close()
                }
                ActionRow(s(if (favorite) R.string.android_unfavorite else R.string.android_favorite),
                    if (favorite) Icons.Outlined.Star else Icons.Outlined.StarOutline) {
                    c.store.updateProfile(c.account) {
                        it.copy(favoriteGifs = if (favorite) it.favoriteGifs - id
                            else (listOf(id) + it.favoriteGifs).distinct().take(60))
                    }
                    close()
                }
            }
        }
    }
}
