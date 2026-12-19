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
import android.graphics.Bitmap
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.window.Dialog
import dev.ondori.digues.media.*
import java.util.UUID

@Composable
internal fun PaintColors(selected: Int, choose: (Int) -> Unit) {
    var custom by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().height(44.dp).selectableGroup(), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f).fillMaxHeight().clip(CircleShape).clickable { custom = true },
            contentAlignment = Alignment.Center) {
            Icon(Icons.Outlined.Palette, s(R.string.d_custom_color), Modifier.size(25.dp),
                tint = if (paintPalette.none { it.toInt() == selected }) Color(selected) else Color.White)
        }
        for ((index, color) in paintPalette.withIndex()) {
            val label = s(paintColorLabels[index])
            val current = color.toInt() == selected
            Box(Modifier.weight(1f).fillMaxHeight().clip(CircleShape).semantics { contentDescription = label }
                .selectable(current, role = Role.RadioButton) { choose(color.toInt()) }, contentAlignment = Alignment.Center) {
                Box(Modifier.padding(3.dp).size(31.dp).aspectRatio(1f).border(if (current) 2.dp else .75.dp,
                    if (current) Color.White else Color.Gray, CircleShape)
                    .padding(if (current) 4.dp else 1.dp).background(Color(color), CircleShape))
            }
        }
    }
    if (custom) ColorEditor(selected, { custom = false }, choose)
}

@Composable
internal fun PhotoInserts(state: EditorState) {
    val context = LocalContext.current
    val store = LocalStore.current
    val scope = rememberCoroutineScope()
    fun image(id: String, load: suspend () -> Bitmap?) {
        if (state.loading) return
        state.loading = true
        state.choosing = false
        scope.launch {
            try {
                val bitmap = state.assets[id] ?: optional { load() }
                ensureActive()
                if (state.account != store.accountId) return@launch
                if (bitmap == null) store.error = R.string.d_couldn_t_read_that_image
                else if (!state.addSticker(id, bitmap)) store.error = R.string.d_can_t_add_stickers
            } finally { state.loading = false }
        }
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri: Uri? ->
        if (uri != null) image(UUID.randomUUID().toString()) {
            val picked = context.copyFile(uri, 20L shl 20)
            try {
                withContext(Dispatchers.IO) { MediaCache.decode(picked.file.path, 1024) }
            } finally { withContext(Dispatchers.IO + NonCancellable) { picked.file.delete() } }
        }
    }
    if (state.choosing) Sheet({ state.choosing = false }) {
        var emoji by remember { mutableStateOf(false) }
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp).selectableGroup(),
            verticalAlignment = Alignment.CenterVertically) {
            for ((value, title) in listOf(false to R.string.d_stickers, true to R.string.d_emoji)) {
                val active = emoji == value
                Box(Modifier.weight(1f).heightIn(min = 40.dp).clip(CircleShape)
                    .background(if (active) accent.copy(.13f) else Color.Transparent)
                    .selectable(active, role = Role.Tab) { emoji = value }.padding(horizontal = 4.dp),
                    contentAlignment = Alignment.Center) {
                    Text(s(title), fontWeight = FontWeight.Medium, color = if (active) accent else secondary,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
            Tool(Icons.Outlined.PhotoLibrary, R.string.d_choose_photo, tint = accent) {
                state.choosing = false
                picker.launch("image/*")
            }
        }
        val panel = Modifier.fillMaxWidth().height((viewportSize().height * .47f).coerceIn(165.dp, 465.dp))
        if (emoji) {
            EmojiGrid(panel) {
                state.insert(state.fitted(state.caption(it)))
                state.choosing = false
                store.updateProfile(state.account) { profile -> profile.noteEmoji(it) }
            }
        } else PhotoPacks(state.account, Modifier.fillMaxWidth().heightIn(min = 156.dp, max = (viewportSize().height * .47f).coerceIn(165.dp, 465.dp))) { sticker ->
            if (sticker.file.account == state.account) image(sticker.file.key(1024).toString()) { stickerFrame(sticker.file) }
        }
    }
    state.writing?.let { mark ->
        LabelDialog(mark, { state.writing = null }) { updated ->
            state.writing = null
            if (state.selection == mark) {
                val caption = if (mark.label == updated.label && mark.font == updated.font) updated else state.fitted(updated)
                state.commit(state.edit.replacing(state.selected, caption))
            } else state.insert(state.fitted(updated))
        }
    }
}

@Composable
private fun PhotoPacks(account: Long, modifier: Modifier, insert: (Sticker) -> Unit) {
    val store = LocalStore.current
    val library = store.stickers.index(account)
    val profile = store.options.profile(account)
    var selected by remember(account) { mutableStateOf("") }
    var peek by remember(account) { mutableStateOf<Sticker?>(null) }
    var failed by remember(account) { mutableStateOf(false) }
    var retry by remember(account) { mutableIntStateOf(0) }
    LaunchedEffect(account, retry) {
        failed = false
        failed = optional { store.stickers.load(account) } == null
    }
    Column(modifier) {
        when {
            failed -> ActionRow(s(R.string.d_couldn_t_load_items), Icons.Outlined.Refresh, s(R.string.d_retry)) { retry++ }
            library == null -> Busy()
            library.files.isEmpty() -> EmptyLabel(s(R.string.d_no_results))
            else -> {
                val names = remember(library, profile.stickerOrder) { library.order(profile) }
                val all = remember(names, library) { names.flatMap { library.packs[it].orEmpty() } }
                val saved = remember(library, profile.favoriteStickers) {
                    profile.favoriteStickers.mapNotNull { library.lookup[it] }
                }
                val active = selected.takeIf { it in names || it == "/saved" && saved.isNotEmpty() }.orEmpty()
                LazyRow(Modifier.fillMaxWidth().height(48.dp), contentPadding = PaddingValues(horizontal = 6.dp),
                    horizontalArrangement = Arrangement.spacedBy(3.dp), verticalAlignment = Alignment.CenterVertically) {
                    item { PackTab("", active, Icons.Outlined.GridView, s(R.string.d_all_stickers)) { selected = "" } }
                    if (saved.isNotEmpty()) item {
                        PackTab("/saved", active, Icons.Outlined.StarOutline, s(R.string.android_favorites)) { selected = "/saved" }
                    }
                    items(names, key = { it }) { name ->
                        PackTab(name, active, null, name, library.packs[name]?.firstOrNull()?.file) { selected = name }
                    }
                }
                val contents = if (active == "/saved") saved else library.packs[active] ?: all
                key(active) { StickerGrid(contents, Modifier.fillMaxWidth(), insert, preview = { peek = it }) }
            }
        }
    }
    peek?.let { StickerPeek(it, { peek = null }, insert, sendLabel = R.string.d_add) }
}

@Composable
private fun LabelDialog(mark: PhotoMark, close: () -> Unit, save: (PhotoMark) -> Unit) {
    var label by remember(mark) { mutableStateOf(mark.label) }
    var font by remember(mark) { mutableStateOf(mark.font) }
    var framed by remember(mark) { mutableStateOf(mark.framed) }
    var color by remember(mark) { mutableIntStateOf(mark.color) }
    val focus = remember { FocusRequester() }
    val foreground = Color(color)
    val shade = if (!framed) Color.Transparent else if (foreground.luminance() < .22f) Color.White else Color.Black
    val title = s(R.string.d_text)
    Dialog(close) {
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(Color(0xff202024))
            .verticalScroll(rememberScrollState()).padding(horizontal = 10.dp, vertical = 6.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Tool(Icons.Outlined.Close, R.string.d_cancel, tint = Color.White, onClick = close)
                Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                    Icon(if (framed) Icons.Outlined.FontDownload else Icons.Outlined.FontDownloadOff, s(R.string.d_background),
                        Modifier.size(44.dp).clip(CircleShape).toggleable(value = framed, role = Role.Checkbox) { framed = it }.padding(9.dp),
                        tint = if (framed) accentOnBlack else Color.White)
                }
                Tool(Icons.Outlined.Done, R.string.d_done, enabled = label.isNotBlank(), tint = accentOnBlack) {
                    save(mark.copy(label = label.trim(), color = color, framed = framed, font = font))
                }
            }
            val fontFamily = when (font) {
                MarkFont.Sans -> FontFamily.SansSerif
                MarkFont.Serif -> FontFamily.Serif
                MarkFont.Monospace -> FontFamily.Monospace
            }
            Box(Modifier.fillMaxWidth().heightIn(min = 90.dp).padding(10.dp), contentAlignment = Alignment.Center) {
                BasicTextField(label, { if (it.length <= 512 && it.count { c -> c == '\n' } < 12) label = it },
                    Modifier.focusRequester(focus).semantics { contentDescription = title }.background(shade, RoundedCornerShape(6.dp))
                        .padding(6.dp), textStyle = TextStyle(color = foreground, fontFamily = fontFamily, fontSize = 23.sp,
                        fontWeight = FontWeight.Bold, textAlign = TextAlign.Center), cursorBrush = SolidColor(accentOnBlack),
                    maxLines = 5, decorationBox = { input ->
                        Box(contentAlignment = Alignment.Center) {
                            if (label.isEmpty()) Text(title, fontSize = 21.sp, color = Color.Gray)
                            input()
                        }
                    })
            }
            val fonts = listOf(R.string.d_default, R.string.android_serif, R.string.d_monospace)
            LazyRow(Modifier.fillMaxWidth().selectableGroup(), horizontalArrangement = Arrangement.Center) {
                items(MarkFont.entries) { item ->
                    Text(s(fonts[item.ordinal]), Modifier.clip(CircleShape)
                        .selectable(font == item, role = Role.RadioButton) { font = item }
                        .padding(horizontal = 10.dp, vertical = 12.dp), color = if (font == item) accentOnBlack else Color.White)
                }
            }
            PaintColors(color) { color = it }
        }
        LaunchedEffect(focus) { focus.requestFocus() }
    }
}
