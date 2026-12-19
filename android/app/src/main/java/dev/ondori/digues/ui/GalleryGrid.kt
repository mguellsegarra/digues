// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Collections
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import coil3.request.ImageRequest
import dev.ondori.digues.R
import dev.ondori.digues.domain.DisplayTime
import dev.ondori.digues.domain.GalleryLayout
import dev.ondori.digues.media.*
import kotlin.math.ceil
import kotlinx.coroutines.flow.first

@Composable
internal fun GalleryGrid(
    draft: AttachmentDraft,
    entries: List<LibraryItem>,
    layout: GalleryLayout,
    next: LibraryCursor?,
    more: (LibraryCursor) -> Unit,
    manage: (() -> Unit)?,
    grant: () -> Unit,
) {
    val density = LocalDensity.current
    val side = with(density) { layout.side.toDp() }
    val space = with(density) { layout.gap.toDp() }
    val grid = rememberLazyListState()
    val gap = Arrangement.spacedBy(space)
    val cameras = layout.cameraRows
    val columns = layout.columns
    LaunchedEffect(next, entries.size, columns, cameras) {
        if (next != null) {
            snapshotFlow { grid.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: -1 }
                .first { it >= layout.plainRows - 15 / columns }
            more(next)
        }
    }
    val tile = Modifier.size(side)
    val first = RoundedCornerShape(topStart = 16.dp)
    val last = RoundedCornerShape(topEnd = 16.dp)
    LazyColumn(Modifier.fillMaxSize(), state = grid, verticalArrangement = gap,
        contentPadding = PaddingValues(vertical = space), horizontalAlignment = Alignment.CenterHorizontally) {
        if (manage != null) item("limited") {
            val context = LocalContext.current
            val store = LocalStore.current
            GalleryAccessBanner(manage) { store.action { context.permissions() } }
        }
        if (cameras > 0) item("camera") {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(space, Alignment.CenterHorizontally)) {
                CameraTile(Modifier.size(side, side * cameras + space * (cameras - 1)).clip(first)) { draft.camera = true }
                val panel = Modifier.width((side + space) * (columns - 1) - space)
                if (entries.isEmpty()) {
                    Column(panel.height(side).clip(last).background(secondary.copy(.08f)).clickable(onClick = grant)
                        .padding(9.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                        Icon(Icons.Outlined.Collections, null, Modifier.size(32.dp), tint = accent)
                        Text(s(R.string.d_choose_from_gallery), Modifier.padding(top = 6.dp), color = accent, fontSize = 15.sp,
                            fontWeight = FontWeight.Medium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                } else Column(panel, verticalArrangement = gap) {
                    repeat(cameras) { row ->
                        val start = row * (columns - 1)
                        Row(horizontalArrangement = gap) {
                            for (i in start until minOf(start + columns - 1, entries.size)) key(entries[i].uri) {
                                PhotoTile(draft, entries[i], if (i == columns - 2) tile.clip(last) else tile)
                            }
                        }
                    }
                }
            }
        }
        items(layout.plainRows, key = { entries[layout.plainStart(it)].uri.toString() }, contentType = { "photos" }) { row ->
            val start = layout.plainStart(row)
            Row(Modifier.width((side + space) * columns - space), horizontalArrangement = gap) {
                for (i in start until minOf(start + columns, entries.size)) key(entries[i].uri) {
                    val modifier = when {
                        layout.camera -> tile
                        i == 0 -> tile.clip(first)
                        i == columns - 1 -> tile.clip(last)
                        else -> tile
                    }
                    PhotoTile(draft, entries[i], modifier)
                }
            }
        }
    }
}

@Composable
internal fun GalleryImage(account: Long, item: LibraryItem, maxPx: Int, label: String?, modifier: Modifier) {
    val context = LocalContext.current
    val model = remember(item, context, account, maxPx) {
        ImageRequest.Builder(context).data(item.uri).size(maxPx)
            .memoryCacheKey("$account:${item.uri}:${item.modified}:$maxPx").build()
    }
    AsyncImage(model, label, modifier, contentScale = ContentScale.Crop)
}

internal const val PickedScale = .787f

@Composable
private fun PhotoTile(draft: AttachmentDraft, entry: LibraryItem, modifier: Modifier) {
    val index = draft.selectionIndex(entry)
    val item = draft.edits[entry.uri] ?: entry
    val visual = entry.type == "Image" || entry.type == "Gif" || entry.video
    val scale = animateFloatAsState(if (index < 0) 1f else PickedScale,
        if (draft.store.power.reduceMotion) snap() else tween(200, easing = ViewerEase), label = "photo selection")
    Box(modifier.background(Color(0x0C000000)).combinedClickable(enabled = !draft.busy,
        onLongClick = { draft.pick(entry) },
        onClick = { if (visual) draft.preview = entry else draft.pick(entry) })) {
        if (visual) {
            Box(Modifier.matchParentSize().graphicsLayer { scaleX = scale.value; scaleY = scale.value }) {
                GalleryImage(draft.c.account, item, 420, item.name, Modifier.matchParentSize())
                if (entry.video) GalleryDuration(entry.duration, Modifier.align(Alignment.BottomStart))
            }
        } else Column(Modifier.matchParentSize().padding(11.dp), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center) {
            Icon(Icons.Outlined.Description, null, tint = secondary)
            Text(entry.name, fontSize = 13.sp, maxLines = 3, overflow = TextOverflow.Ellipsis, color = ink)
        }
        val mark = s(R.string.d_select)
        val inset = with(LocalDensity.current) { ceil(5.dp.toPx()).toDp() }
        Box(Modifier.size(48.dp).align(Alignment.TopEnd).semantics {
            contentDescription = mark
            selected = index >= 0
            if (index >= 0) stateDescription = (index + 1).toString()
        }.clickable(enabled = !draft.busy, interactionSource = null, indication = null) { draft.pick(entry) }
            .padding(end = inset, top = inset), contentAlignment = Alignment.TopEnd) {
            NumberCheck(index)
        }
    }
}

@Composable
private fun GalleryDuration(milliseconds: Long, modifier: Modifier) {
    val font = with(LocalDensity.current) { 12.dp.toSp() }
    Row(modifier.padding(4.dp).height(17.dp).background(Color.Black.copy(.4f), RoundedCornerShape(4.dp))
        .padding(horizontal = 5.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.width(13.dp), contentAlignment = Alignment.CenterStart) {
            Image(painterResource(R.drawable.play_mini_video), null)
        }
        Text(DisplayTime.duration(milliseconds / 1000), fontSize = font, lineHeight = font * 1.15f,
            color = Color.White, maxLines = 1, fontWeight = FontWeight.Medium)
    }
}

@Composable
internal fun GalleryAccessBanner(reselect: () -> Unit, settings: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().heightIn(min = 64.dp).padding(start = 16.dp, end = 10.dp, top = 6.dp, bottom = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(s(R.string.android_selected_photos), Modifier.weight(1f), color = secondary, fontSize = 14.sp, lineHeight = 18.sp)
        Box(Modifier.widthIn(max = 142.dp)) {
            Button(onClick = { menu = true }, colors = ButtonDefaults.buttonColors(contentColor = onAccentText),
                contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp)) {
                Text(s(R.string.d_manage), fontWeight = FontWeight.SemiBold, fontSize = 13.sp, letterSpacing = 0.sp)
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }, containerColor = colors.surface) {
                DropdownMenuItem(text = { Text(s(R.string.d_select_more_photos)) }, onClick = {
                    menu = false
                    reselect()
                })
                DropdownMenuItem(text = { Text(s(R.string.d_change_settings)) }, onClick = {
                    menu = false
                    settings()
                })
            }
        }
    }
}
