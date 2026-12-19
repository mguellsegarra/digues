// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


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
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import dev.ondori.digues.R
import android.view.animation.OvershootInterpolator
import androidx.compose.animation.*
import androidx.compose.animation.core.Easing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.window.Dialog
import dev.ondori.digues.media.*

@Composable
internal fun CatalogRows(account: Long, origin: ChatMessage, initial: StickerCatalog, chat: ChatController?) {
    val store = LocalStore.current
    val session = remember(account, origin.id, initial) { StickerCatalogSession(store, account, origin, initial) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(session) { session.observe() }
    val deadline = session.deadline
    LaunchedEffect(session, deadline) { if (deadline != null) session.timeOut(deadline) }

    val catalog = session.catalog
    val message = session.message
    val library = store.stickers.index(account)
    val focus = LocalFocusManager.current
    key(account, message.id) {
        var query by remember { mutableStateOf(catalog.query) }
        var rest by remember { mutableStateOf(if (catalog.lucky) StickerCatalog.shuffled(catalog.rest) else catalog.rest) }
        var peek by remember { mutableStateOf<Pair<CatalogEntry, MediaFile>?>(null) }
        val matches = remember(catalog, query) { if (query.isBlank()) null else catalog.filter(query) }
        val idle = rememberLazyListState()
        val search = rememberLazyListState()
        LaunchedEffect(query) { if (matches != null) search.scrollToItem(0) }

        fun choose(row: CatalogEntry, add: Boolean) {
            focus.clearFocus()
            scope.launch { session.select(row, add) }
        }

        fun LazyListScope.packs(packs: List<CatalogEntry>, full: Boolean) {
            itemsIndexed(packs, key = { _, row -> "pack/${row.id}" }, contentType = { _, _ -> full }) { i, row ->
                val added = row.packTitle in library?.packs.orEmpty()
                val status = when {
                    row.id in session.adding -> PackButton.Adding
                    row.id in session.later -> PackButton.Later
                    added -> PackButton.Added
                    else -> PackButton.Add
                }
                CatalogItem(account, message, row, full, showDivider = i > 0, status = status,
                    modifier = Modifier.animateItem(), open = { choose(row, false) }, peek = { focus.clearFocus(); peek = row to it },
                    add = { choose(row, !added) })
            }
        }

        Column(Modifier.fillMaxWidth().fillMaxHeight(.82f)) {
            Text(s(R.string.d_catalog), Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 2.dp)
                .semantics { heading() }, fontSize = 21.sp, fontWeight = FontWeight.SemiBold, color = ink)
            SearchInput(query, { query = it }, hint = R.string.d_search_for_stickers)
            session.notice?.let { message ->
                Hint(s(when (message) {
                    CatalogNotice.Paused -> R.string.d_sending_is_paused_for_now_try_again_later
                    CatalogNotice.Later -> R.string.d_too_many_requests_right_now_try_again_later
                    CatalogNotice.Timeout -> R.string.d_no_answer_try_again_later
                    CatalogNotice.Install -> R.string.d_can_t_add_stickers
                    CatalogNotice.Failed -> R.string.d_couldn_t_load_the_sticker_pack_please_try_again
                }))
            }
            if (matches != null) {
                if (matches.isEmpty()) EmptyLabel(s(R.string.d_no_packs_match_arg, query), Modifier.weight(1f))
                else LazyColumn(Modifier.weight(1f), state = search) { packs(matches, false) }
            } else LazyColumn(Modifier.weight(1f), state = idle) {
                if (catalog.chips.isNotEmpty()) item(key = "chips") {
                    LazyRow(contentPadding = PaddingValues(horizontal = 14.dp, vertical = 4.dp),
                        horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                        items(catalog.chips, key = { it }) { chip ->
                            Box(Modifier.heightIn(min = 40.dp).clip(CircleShape).clickable { focus.clearFocus(); query = chip },
                                contentAlignment = Alignment.Center) {
                                Text(chip, Modifier.background(accent.copy(.1f), CircleShape)
                                    .padding(horizontal = 14.dp, vertical = 7.dp),
                                    fontSize = 14.sp, color = accent, fontWeight = FontWeight.Medium)
                            }
                        }
                    }
                }
                if (catalog.featured.isNotEmpty() && catalog.full) item(key = "featured") {
                    CatalogSectionTitle(s(R.string.d_top_stickers))
                }
                packs(catalog.featured, true)
                if (rest.isNotEmpty()) {
                    item(key = "other") {
                        CatalogSectionTitle(s(R.string.d_all_stickers), if (rest.size < 2) null else ({
                            focus.clearFocus()
                            rest = StickerCatalog.shuffled(rest)
                        }))
                    }
                    packs(rest, false)
                }
            }
        }
        peek?.let { (row, file) ->
            Dialog(onDismissRequest = { peek = null }) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    MediaImage(file, Modifier.size(240.dp).padding(vertical = 12.dp), max = 720,
                        crop = false, animate = store.power.stickers)
                    Surface(shape = RoundedCornerShape(22.dp), modifier = Modifier.widthIn(max = 284.dp)) {
                        ActionRow(s(R.string.d_get_full_pack), Icons.Outlined.Collections, row.title) {
                            peek = null
                            choose(row, false)
                        }
                    }
                }
            }
        }
    }
    val preview = session.preview
    if (preview != null) Sheet(session::dismissPreview) {
        when (preview) {
            is CatalogPreview.Archive -> InstallPack(account, preview.message, preview.manifest, chat, session::dismissPreview)
            is CatalogPreview.Waiting -> {
                Text(preview.entry.packTitle, Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
                    fontSize = 20.sp, fontWeight = FontWeight.SemiBold, color = ink)
                LazyVerticalGrid(GridCells.Adaptive(74.dp), Modifier.heightIn(max = 340.dp).fillMaxWidth(),
                    contentPadding = PaddingValues(8.dp)) {
                    items(preview.entry.count) {
                        Spacer(Modifier.aspectRatio(1f).padding(12.dp).clip(RoundedCornerShape(14.dp)).background(secondary.copy(.08f)))
                    }
                }
                Box(Modifier.fillMaxWidth().height(68.dp)) { Busy() }
            }
            is CatalogPreview.Owned -> {
                Text(preview.name, Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
                    fontSize = 20.sp, fontWeight = FontWeight.SemiBold, color = ink)
                var selected by remember { mutableStateOf<Sticker?>(null) }
                val send: ((Sticker) -> Unit)? = if (chat?.canCompose == true) ({ sticker ->
                    chat.sendSticker(sticker)
                    session.dismissPreview()
                }) else null
                val stickers = library?.packs?.get(preview.name).orEmpty()
                StickerGrid(stickers, Modifier.heightIn(max = 340.dp).fillMaxWidth(), send ?: { selected = it }, { selected = it })
                selected?.let { StickerPeek(it, { selected = null }, send, editable = true) }
                LaunchedEffect(stickers.isEmpty()) { if (stickers.isEmpty()) session.dismissPreview() }
            }
        }
    }
}

@Composable
private fun CatalogSectionTitle(title: String, shuffle: (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().heightIn(min = 42.dp).padding(start = 16.dp, end = 6.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f).semantics { heading() }, fontSize = 18.sp, fontWeight = FontWeight.SemiBold, color = ink)
        if (shuffle != null) TextButton(onClick = shuffle) { Text(s(R.string.d_lucky)) }
    }
}

private enum class PackButton { Add, Adding, Added, Later }

@Composable
private fun CatalogItem(
    account: Long, message: ChatMessage, row: CatalogEntry, full: Boolean, showDivider: Boolean, status: PackButton,
    modifier: Modifier, open: () -> Unit, peek: (MediaFile) -> Unit, add: () -> Unit
) {
    Column(modifier.clickable(onClick = open)) {
        val pixel = with(LocalDensity.current) { 1.toDp() }
        if (showDivider) HorizontalDivider(Modifier.padding(start = if (full) 16.dp else 71.dp),
            thickness = pixel, color = colors.outlineVariant)
        Row(Modifier.fillMaxWidth().heightIn(min = if (full) 56.dp else 64.dp)
            .padding(start = if (full) 16.dp else 12.dp, end = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            if (!full) {
                PreviewSticker(account, message, row.cover, Modifier.size(48.dp), peek) { open() }
                Spacer(Modifier.width(11.dp))
            }
            Column(Modifier.weight(1f).offset(y = if (full) 0.dp else pixel).padding(top = 6.dp, bottom = 6.dp, end = 8.dp)) {
                Text(row.title, fontWeight = if (full) FontWeight.Medium else FontWeight.Normal,
                    fontSize = if (full) 17.sp else 16.sp, letterSpacing = 0.sp,
                    lineHeight = 22.sp, maxLines = 2, overflow = TextOverflow.Ellipsis,
                    color = if (dark) ink else Color(0xFF333333))
                if (!full) Spacer(Modifier.height(2.dp + pixel))
                val count = pluralStringResource(R.plurals.d_count_stickers, row.count, row.count)
                Text(if (appLocale().language == "en") count.lowercase() else count,
                    fontSize = 13.sp, letterSpacing = 0.sp, lineHeight = 18.sp,
                    color = if (dark) secondary else Color(0xFF717578))
            }
            CatalogButton(row.title, status, add)
        }
        if (full) Row(Modifier.fillMaxWidth().padding(start = 10.dp, end = 10.dp, bottom = 10.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            for (path in row.previews) Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                PreviewSticker(account, message, path, Modifier.widthIn(max = 75.dp).aspectRatio(1f), peek) { open() }
            }
        }
    }
}

private val installCurve = OvershootInterpolator(1.02f).let { Easing(it::getInterpolation) }

@Composable
private fun CatalogButton(title: String, status: PackButton, action: () -> Unit) {
    val label = s(when (status) {
        PackButton.Add -> R.string.d_add_arg
        PackButton.Adding -> R.string.d_adding_arg
        PackButton.Added -> R.string.d_arg_added
        PackButton.Later -> R.string.d_try_arg_later
    }, title)
    val enabled = status == PackButton.Add || status == PackButton.Added
    Box(Modifier.heightIn(min = 48.dp).widthIn(min = 60.dp, max = 144.dp).clip(CircleShape)
        .clickable(enabled, role = Role.Button, onClick = action).semantics { contentDescription = label },
        contentAlignment = Alignment.Center) {
        val nudge = with(LocalDensity.current) { (kotlin.math.ceil(18 * density) - 18.dp.toPx()).toDp() }
        AnimatedContent(status, Modifier.offset(y = nudge), transitionSpec = {
            val motion = tween<Float>(250, easing = installCurve)
            (scaleIn(motion, 0f) + fadeIn(motion)) togetherWith (scaleOut(motion, 0f) + fadeOut(motion))
        }, label = "Pack") { state ->
            val fill = when (state) {
                PackButton.Add -> accent
                PackButton.Later -> secondary.copy(.13f)
                else -> accent.copy(.14f)
            }
            Box(Modifier.background(fill, CircleShape).defaultMinSize(minWidth = 60.dp, minHeight = 28.dp)
                .padding(horizontal = 8.dp, vertical = 3.dp).clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
                if (state == PackButton.Adding) CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
                else Text(s(when (state) {
                    PackButton.Added -> R.string.d_added
                    PackButton.Later -> R.string.d_try_later
                    else -> R.string.d_add
                }), fontSize = 14.sp, lineHeight = 18.sp, fontWeight = FontWeight.Medium, letterSpacing = 0.sp,
                    color = if (state == PackButton.Add) onAccentText else if (state == PackButton.Later) secondary else accent,
                    maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}
