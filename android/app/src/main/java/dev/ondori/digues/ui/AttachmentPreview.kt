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
import androidx.compose.foundation.pager.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.*
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.ui.graphics.Brush
import dev.ondori.digues.media.*

@Composable
internal fun AttachmentPreview(draft: AttachmentDraft, initial: LibraryItem, all: List<LibraryItem>) {
    DarkSurfaceBars()
    val items = remember { all.filter { it.type == "Image" || it.video || it.type == "Gif" }.ifEmpty { listOf(initial) } }
    val pager = rememberPagerState(initialPage = items.indexOfFirst { it.uri == initial.uri }.coerceAtLeast(0)) { items.size }
    val scope = rememberCoroutineScope()
    val player = rememberPlayback()
    val current = items[pager.currentPage]
    val media = draft.edits[current.uri] ?: current
    var editing by remember { mutableStateOf<MediaFile?>(null) }
    var zoomed by remember { mutableStateOf(false) }
    var chrome by remember { mutableStateOf(true) }
    val close = { if (!draft.busy) draft.preview = null }
    BackHandler(onBack = close)
    val source = editing
    if (source != null) {
        PhotoEditor(source, { editing = null }) { output ->
            draft.replace(current, output)
            editing = null
        }
        return
    }
    var opened by remember(media) { mutableStateOf<MediaFile?>(null) }
    var failed by remember(media) { mutableStateOf(false) }
    var attempt by remember(media) { mutableIntStateOf(0) }
    LaunchedEffect(media, attempt) {
        zoomed = false
        draft.preview = current
        player.stop()
        val file = optional {
            val path = draft.open(media).owned ?: return@optional null
            MediaCache.describe(draft.c.account, path, media.type)
        }
        ensureActive()
        if (draft.store.accountId != draft.c.account) return@LaunchedEffect
        opened = file
        failed = file == null
        if (file != null && media.video) player.open(file, draft.store.power.videos)
    }
    Box(Modifier.fillMaxSize().background(Color.Black).imePadding()) {
        HorizontalPager(pager, Modifier.fillMaxSize(), pageSpacing = 18.dp, userScrollEnabled = !zoomed && !draft.busy,
            key = { items[it].uri.toString() }) { page ->
            val item = items[page]
            val original = draft.edits[item.uri] ?: item
            val file = opened.takeIf { page == pager.currentPage }
            if (file != null) {
                ZoomPage(file, player.takeIf { file.video }, { zoomed = it }) { direction ->
                    val next = pager.targetPage + direction
                    if (direction == 0 || next !in items.indices) chrome = !chrome
                    else scope.launch { pager.animateScrollToPage(next, animationSpec = androidx.compose.animation.core.tween(250, easing = ZoomEase)) }
                }
            } else if (failed && page == pager.currentPage) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    MediaUnavailable(media.video) { failed = false; attempt++ }
                }
            } else coil3.compose.AsyncImage(original.uri, original.name, Modifier.fillMaxSize())
        }
        if (chrome) {
            Row(Modifier.fillMaxWidth().background(Brush.verticalGradient(listOf(Color.Black.copy(.7f), Color.Transparent)))
                .statusBarsPadding().padding(6.dp), verticalAlignment = Alignment.CenterVertically) {
                Tool(Icons.AutoMirrored.Outlined.ArrowBack, R.string.d_back, tint = Color.White, onClick = close)
                Text("${pager.currentPage + 1} / ${items.size}", Modifier.weight(1f).padding(start = 8.dp),
                    fontWeight = FontWeight.Medium, color = Color.White, fontSize = 17.sp)
                if (media.type == "Image") Tool(Icons.Outlined.Edit, R.string.d_edit_photo, tint = Color.White,
                    enabled = opened != null && !draft.busy) { editing = opened }
                val checkLabel = s(R.string.d_select)
                val position = draft.selectionIndex(current)
                Box(Modifier.size(49.dp).semantics { contentDescription = checkLabel }
                    .toggleable(value = position >= 0, enabled = !draft.busy, role = Role.Checkbox) { draft.pick(current) },
                    contentAlignment = Alignment.Center) {
                    NumberCheck(position)
                }
            }
            Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth().navigationBarsPadding()) {
                if (media.video && player.failed == null && player.file != null) VideoControls(player, Modifier.background(Color.Black.copy(.4f)).padding(horizontal = 10.dp))
                CaptionRow(draft)
            }
        }
    }
}
