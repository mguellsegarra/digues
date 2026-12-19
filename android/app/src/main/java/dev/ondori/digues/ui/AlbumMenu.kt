// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.ui.unit.IntSize
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.R
import dev.ondori.digues.media.LibraryAlbum

@Composable
internal fun AlbumMenu(
    account: Long,
    anchor: IntSize,
    albums: List<LibraryAlbum>,
    active: Long?,
    dismiss: () -> Unit,
    select: (LibraryAlbum) -> Unit
) {
    val rowHeight = with(LocalDensity.current) { maxOf(48.dp, 32.sp.toDp()) }
    val pixels = with(LocalDensity.current) { 30.dp.roundToPx() }
    val recents = s(R.string.d_recents)
    val density = LocalDensity.current
    val measurer = rememberTextMeasurer()
    val width = remember(albums, recents, density, measurer) {
        with(density) {
            val name = TextStyle(fontSize = 16.sp)
            val count = TextStyle(fontSize = 13.sp)
            val widest = albums.take(24).maxOf {
                val title = if (it.id == null) recents else it.title
                measurer.measure(title, name, maxLines = 1).size.width +
                    measurer.measure(it.count.toString(), count, maxLines = 1).size.width
            }
            (widest.toDp() + 82.dp).coerceIn(196.dp, 320.dp)
        }
    }
    TitleMenu(anchor, dismiss) { close ->
        LazyColumn(Modifier.width(width).height(minOf(384.dp, rowHeight * albums.size + 16.dp)),
            contentPadding = PaddingValues(vertical = 8.dp)) {
            items(albums, key = { it.id?.toString() ?: "all" }) { album ->
                val selected = album.id == active
                Row(Modifier.fillMaxWidth().height(rowHeight).selectable(selected, role = Role.Button) { close(); select(album) }
                    .padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(30.dp).clip(RoundedCornerShape(4.dp)).background(Color(0xFF2E2E2F)),
                        contentAlignment = Alignment.Center) {
                        Icon(Icons.Outlined.PhotoLibrary, null, Modifier.size(18.dp), tint = Color.White.copy(.3f))
                        album.cover?.let { GalleryImage(account, it, pixels, null, Modifier.matchParentSize()) }
                    }
                    Spacer(Modifier.width(12.dp))
                    Text(if (album.id == null) recents else album.title, Modifier.weight(1f, fill = false),
                        color = if (selected) accent else ink, fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(album.count.toString(), Modifier.padding(start = 6.dp).offset(y = 1.6.dp),
                        fontSize = 13.sp, color = secondary, maxLines = 1)
                }
            }
        }
    }
}
