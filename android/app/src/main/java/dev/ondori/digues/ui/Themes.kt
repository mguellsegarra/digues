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
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.semantics.*
import dev.ondori.digues.media.offerFile
import java.io.File

@Composable
internal fun ThemesScreen(chatId: Long? = null) {
    val nav = LocalNav.current
    val store = LocalStore.current
    val options = store.options
    val key = chatId?.let { ChatKey(nav.accountId, it) }
    val night = dark
    val style = options.resolve(night, key)
    var editing by remember(night) { mutableStateOf(false) }
    var creating by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf<SavedTheme?>(null) }
    var selected by remember { mutableStateOf<SavedTheme?>(null) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) store.action(R.string.d_couldn_t_import_theme) {
            val imported = withContext(Dispatchers.IO) {
                val file = store.app.copyFile(uri, ThemeExchange.LIMIT.toLong()).file
                try { ThemeExchange.import(file.readBytes(), UserOptions()) } finally { file.delete() }
            }
            if (store.accountId == nav.accountId) store.update { original ->
                original.copy(themeId = imported.themeId, themes = original.themes + imported.themes,
                    overrides = original.overrides + imported.overrides)
            }
        }
    }
    SettingsPage(s(R.string.d_chat_themes), action = if (key != null) null else {
        {
            IconButton({ creating = true }, Modifier.fillMaxSize()) {
                Icon(artworkPainter(R.drawable.msg_add, Icons.Outlined.Add), s(R.string.d_create_theme),
                    Modifier.size(24.dp), tint = ink)
            }
        }
    }) {
        Column(Modifier.fillMaxWidth().background(colors.surface)) {
            AppearancePreview(style, options.messageSize)
            ThemeStrip(options, key)
        }
        if (key == null) Section(s(R.string.d_theme)) { PaletteStrip(options) }
        Section(s(R.string.d_accent_color)) {
            AccentStrip(style) { color -> store.update { it.setStyle(night, key, style.withAccent(it.palette(night), color)) } }
            ActionRow(s(R.string.d_edit_colors), Icons.Outlined.Tune) { editing = true }
            ActionRow(s(R.string.d_chat_background), Icons.Outlined.Wallpaper) { nav.go(Screen.Wallpaper, chatId) }
            ActionRow(s(R.string.d_reset_to_default), Icons.Outlined.Refresh) { store.update { it.setStyle(night, key, null) } }
        }
        if (key == null) Section(s(R.string.d_my_themes)) {
            options.themes.forEach { saved ->
                ActionRow(saved.name, Icons.Outlined.Palette, trailing = {
                    if (options.themeId == saved.id) Icon(Icons.Outlined.Check, null, tint = accent)
                    Tool(Icons.Outlined.MoreVert, R.string.d_more) { selected = saved }
                }) { store.update { it.copy(themeId = saved.id) } }
            }
            ActionRow(s(R.string.d_create_theme), Icons.Outlined.Add) { creating = true }
            ActionRow(s(R.string.d_choose_file), Icons.Outlined.FileOpen) {
                picker.launch(arrayOf("application/json", "text/plain", "application/octet-stream"))
            }
        }
    }
    if (creating) StringPrompt(s(R.string.d_create_theme), "", { creating = false }, label = s(R.string.d_theme_name),
        valid = { it.isNotBlank() && it.length <= 120 }) { name ->
        store.update { it.saveTheme(name) }
        creating = false
        selected = store.options.themes.last()
    }
    if (editing) ThemeEditor(style, options.messageSize, { editing = false }) { edited ->
        store.update { it.setStyle(night, key, edited) }
    }
    selected?.let { theme ->
        Sheet({ selected = null }) {
            Text(theme.name, Modifier.padding(horizontal = 18.dp, vertical = 9.dp), fontSize = 20.sp,
                fontWeight = FontWeight.SemiBold)
            ActionRow(s(R.string.d_edit_colors), Icons.Outlined.Edit) {
                selected = null
                store.update { it.copy(themeId = theme.id) }
                editing = true
            }
            ActionRow(s(R.string.d_share_colors), Icons.Outlined.Share) {
                selected = null
                store.action {
                    val file = withContext(Dispatchers.IO) {
                        val bytes = ThemeExchange.export(theme, options)
                        File.createTempFile("colors-", ".json", store.app.cacheDir).apply { writeBytes(bytes) }
                    }
                    try { store.offerFile(nav.accountId, file, "Digues Theme.json", "application/json") }
                    finally { withContext(NonCancellable + Dispatchers.IO) { file.delete() } }
                }
            }
            ActionRow(s(R.string.d_delete), Icons.Outlined.DeleteOutline, danger = true) { selected = null; deleting = theme }
        }
    }
    deleting?.let { target ->
        Confirm(s(R.string.d_delete_theme), s(R.string.d_delete), { deleting = null }, target.name, danger = true) {
            store.update { it.removeTheme(target.id) }
        }
    }
}

@Composable
internal fun AccentStrip(style: Appearance, change: (Int) -> Unit) {
    val current = style.accent ?: accent.toArgb()
    var edit by remember { mutableStateOf(false) }
    val default = rgb(diguesAccent(dark))
    val blue = if (dark) 0x64B5EF else 0x168ACD
    val swatches = listOf(default, 0xCB4D4D, 0xE68E39, 0xB39334, 0x4AAF64, 0x34AFAF, blue, 0x8670DC, 0xC95AA4).map(::argb)
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 9.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Tool(Icons.Outlined.Colorize, R.string.d_custom_color, tint = Color(current)) { edit = true }
        for (shade in swatches) {
            val chosen = shade == current
            val hex = "#%06X".format(rgb(shade))
            Box(Modifier.size(44.dp).clip(CircleShape).clickable { change(shade) }.semantics {
                contentDescription = hex
                selected = chosen
            }.padding(4.dp).then(if (chosen) Modifier.border(2.dp, Color(shade), CircleShape).padding(5.dp) else Modifier)
                .background(Color(shade), CircleShape))
        }
    }
    if (edit) ColorEditor(current, { edit = false }, change)
}

@Composable
private fun ThemeEditor(initial: Appearance, size: Int?, close: () -> Unit, save: (Appearance) -> Unit) {
    var draft by remember(initial) { mutableStateOf(initial) }
    val night = dark
    val palette = LocalStore.current.options.palette(night)
    val background = draft.backdropColors(night)
    val messages = draft.messageColors.ifEmpty { listOf(bubbleColor(true, draft).toArgb()) }
    Sheet(close) {
        Column(Modifier.verticalScroll(rememberScrollState())) {
            AppearancePreview(draft, size)
            Section(s(R.string.d_accent_color)) { AccentStrip(draft) { draft = draft.withAccent(palette, it) } }
            Section(s(R.string.d_messages)) {
                ColorSlots(messages) { draft = draft.copy(messageColors = it, outgoing = it.first(), customMessageColors = true) }
            }
            Section(s(R.string.d_background)) {
                ColorSlots(background) { draft = draft.painted(it) }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                TextButton(onClick = close) { Text(s(R.string.d_cancel)) }
                TextButton(onClick = { save(draft); close() }) { Text(s(R.string.d_save)) }
            }
        }
    }
}
