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
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.lazy.items
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.semantics.*
import dev.ondori.digues.media.*
import kotlin.math.*

private val wallpaperTitles = mapOf(
    "doodles" to R.string.d_doodle_pattern, "pattern" to R.string.d_doodle_pattern, "cats" to R.string.d_cat_pattern,
    "space" to R.string.d_space_pattern, "food" to R.string.d_food_pattern, "travel" to R.string.d_travel_pattern,
    "music" to R.string.d_music_pattern, "botanical" to R.string.d_botanical_pattern, "ocean" to R.string.d_ocean_pattern,
    "mediterranean" to R.string.d_mediterranean_pattern, "geometric" to R.string.d_geometric_pattern,
    "nebula" to R.string.d_nebula, "forest" to R.string.d_forest, "coffee" to R.string.d_coffee,
    "solid" to R.string.d_solid_color, "gradient" to R.string.d_gradient, "photo" to R.string.d_custom_photo
)

@Composable
internal fun WallpaperScreen(chatId: Long? = null) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val key = chatId?.let { ChatKey(nav.accountId, it) }
    val night = dark
    val options = store.options
    val style = options.resolve(night, key)
    val variant = options.variant(night)
    val standard = if (key == null) options.copy(overrides = options.overrides - variant).resolve(night)
        else options.resolve(night)
    val choices = remember(night) { wallpaperChoices(night) }
    val saved = options.backgrounds(night, key)
    val defaults = listOf(standard) + choices
    val matches: (Appearance, Appearance) -> Boolean = { left, right -> left == left.withBackdrop(right) }
    val extra = saved.filter { past -> defaults.none { matches(it, past) } }
    val tiles = extra + defaults
    var editing by rememberSaveable(variant) { mutableStateOf(false) }
    var removing by remember(variant) { mutableStateOf(setOf<Appearance>()) }
    var reset by remember(variant) { mutableStateOf(false) }
    var preview by remember(variant) { mutableStateOf<Appearance?>(null) }
    var picked by remember(variant) { mutableStateOf<WallpaperDraft?>(null) }
    var reading by remember(variant) { mutableStateOf(false) }
    var saving by remember(variant) { mutableStateOf(false) }
    val page = nav.current.index
    val currentVariant by rememberUpdatedState(variant)
    val scope = rememberCoroutineScope()
    fun current() = scope.isActive && store.accountId == nav.accountId && nav.current.index == page &&
        currentVariant == variant && store.options.variant(night) == variant

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri != null && !reading && current()) {
            reading = true
            scope.launch {
                try {
                    val photo = WallpaperDraft.load(store.app, uri, nav.accountId)
                    if (current()) {
                        picked = photo
                        preview = photo.preview(night)
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    if (current()) store.error = R.string.d_couldn_t_save_wallpaper
                } finally { reading = false }
            }
        }
    }

    fun applyWallpaper(applied: Appearance) {
        if (saving || !current()) return
        val photo = picked
        saving = true
        scope.launch {
            var appliedPhoto = false
            try {
                photo?.persist()
                warmBackdrop(store.app, nav.accountId, applied, night)
                if (!current()) return@launch
                val custom = defaults.none { matches(it, applied) }
                store.update { it.setStyle(night, key, applied, keep = custom) }
                appliedPhoto = true
                picked = null
                preview = null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (current()) store.error = R.string.d_couldn_t_save_wallpaper
            } finally {
                if (!appliedPhoto) photo?.discard()
                saving = false
            }
        }
    }

    fun unmark() { editing = false; removing = emptySet() }
    fun clear(removed: Set<Appearance>, resetAll: Boolean) {
        store.update {
            val result = it.pruneGallery(night, key, removed)
            if (resetAll || removed.any { old -> matches(old, style) })
                result.setStyle(night, key, style.withBackdrop(standard)) else result
        }
        unmark()
    }
    BackHandler(editing) { unmark() }
    Column(Modifier.fillMaxSize().behindOverlay(preview != null, opaque = true).background(colors.background)) {
        Header(s(R.string.d_chat_wallpaper), { if (editing) unmark() else nav.back() }) {
            if (extra.isNotEmpty()) TextButton(onClick = { if (editing) unmark() else editing = true }) {
                Text(s(if (editing) R.string.d_done else R.string.d_edit))
            }
        }
        if (reading) LinearProgressIndicator(Modifier.fillMaxWidth())
        LazyVerticalGrid(GridCells.Adaptive(105.dp), modifier = Modifier.fillMaxWidth().weight(1f).navigationBarsPadding(),
            horizontalArrangement = Arrangement.spacedBy(3.dp), verticalArrangement = Arrangement.spacedBy(3.dp),
            contentPadding = PaddingValues(horizontal = 4.dp, vertical = 6.dp)) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Column {
                    if (key != null) Section(s(R.string.d_accent_color)) {
                        AccentStrip(style) { color -> store.update { it.setStyle(night, key, style.copy(accent = color)) } }
                    }
                    Section {
                        ActionRow(s(R.string.d_set_a_color), Icons.Outlined.Colorize) { preview = choices.first { it.wallpaper == "solid" } }
                        ActionRow(s(R.string.d_choose_from_photos), Icons.Outlined.PhotoLibrary) { picker.launch("image/*") }
                    }
                    Hint(s(if (key == null) R.string.d_to_change_just_one_chat_open_its_profile_and_tap_wallpaper
                        else R.string.d_this_wallpaper_applies_only_to_this_chat_on_this_device))
                }
            }
            itemsIndexed(tiles) { index, tile ->
                val custom = index < extra.size
                val checked = if (editing) tile in removing else matches(style, tile)
                val label = s(if (index == extra.size) R.string.d_theme_default else wallpaperTitles[tile.wallpaper] ?: R.string.d_chat_wallpaper)
                Box(Modifier.fillMaxWidth().aspectRatio(.84f).clip(RoundedCornerShape(8.dp))
                    .combinedClickable(enabled = !editing || custom, onClick = {
                        if (!editing) preview = tile
                        else removing = if (tile in removing) removing - tile else removing + tile
                    }, onLongClick = if (custom) ({ editing = true; removing = removing + tile }) else null)
                    .semantics { contentDescription = label; selected = checked }) {
                    ChatWallpaper(tile, Modifier.matchParentSize(), preview = true)
                    if (checked || custom && editing) Icon(
                        if (checked) Icons.Outlined.CheckCircle else Icons.Outlined.RadioButtonUnchecked,
                        null, Modifier.align(Alignment.TopEnd).padding(7.dp).size(24.dp).background(Color.White, CircleShape),
                        tint = if (checked) accent else secondary)
                    if (index == extra.size) Text(label, Modifier.align(Alignment.BottomCenter).fillMaxWidth()
                        .background(Color.Black.copy(.35f)).padding(4.dp), color = Color.White, fontSize = 12.sp,
                        maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                }
            }
            item(span = { GridItemSpan(maxLineSpan) }) {
                Section { ActionRow(s(R.string.d_reset_to_default), Icons.Outlined.Restore, danger = true) { reset = true } }
            }
        }
        if (editing) Row(Modifier.fillMaxWidth().background(colors.surface).navigationBarsPadding(), horizontalArrangement = Arrangement.Center) {
            TextButton(onClick = { clear(removing, false) }, enabled = removing.isNotEmpty()) { Text(s(R.string.d_delete)) }
        }
    }
    if (reset) Confirm(s(R.string.d_reset_wallpaper), s(R.string.d_reset), { reset = false },
        s(R.string.d_the_custom_wallpapers_saved_here_will_be_removed), danger = true) { clear(saved.toSet(), true) }
    preview?.let { initial ->
        WallpaperEditor(style.withBackdrop(initial), options.messageSize, picked, saving, close = {
            if (!saving) {
                picked = null
                preview = null
            }
        }, apply = ::applyWallpaper)
    }
}

@Composable
private fun WallpaperEditor(initial: Appearance, textSize: Int?, photo: WallpaperDraft?, saving: Boolean,
                            close: () -> Unit, apply: (Appearance) -> Unit) {
    var draft by remember(initial) { mutableStateOf(initial) }
    val night = dark
    val patterned = draft.wallpaper in patternNames || draft.wallpaper == "pattern"
    val shades = draft.backdropColors(night)
    BackHandler(onBack = close)
    Surface(Modifier.fillMaxSize().overlayInput(), color = colors.surface) {
        Column(Modifier.fillMaxSize()) {
            Header(s(R.string.d_wallpaper_preview), close) {
                if (saving) CircularProgressIndicator(Modifier.padding(12.dp).size(22.dp), strokeWidth = 2.dp)
                else Tool(Icons.Outlined.Check, R.string.d_apply, tint = accent) { apply(draft) }
            }
            Box(Modifier.weight(1f)) {
                ChatWallpaper(draft, Modifier.matchParentSize(), draft = photo)
                AppearancePreview(draft, textSize, Modifier.align(Alignment.BottomCenter).verticalScroll(rememberScrollState()), wallpaper = false)
            }
            Column(Modifier.fillMaxWidth().navigationBarsPadding().heightIn(max = 245.dp).verticalScroll(rememberScrollState())
                .padding(vertical = 8.dp)) {
                if (draft.image != null || draft.wallpaper in scenery) {
                    ToggleRow(s(R.string.d_blur), draft.blurred, Icons.Outlined.BlurOn) { draft = draft.copy(blurred = it) }
                    ToggleRow(s(R.string.d_dim), draft.dimmed, Icons.Outlined.DarkMode) { draft = draft.copy(dimmed = it) }
                } else {
                    val strip = androidx.compose.foundation.lazy.rememberLazyListState(
                        initialFirstVisibleItemIndex = patternNames.indexOf(initial.wallpaper).coerceAtLeast(0))
                    LazyRow(state = strip, horizontalArrangement = Arrangement.spacedBy(7.dp),
                        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 5.dp)) {
                        items(listOf("gradient") + patternNames, key = { it }) { id ->
                            val chosen = if (id == "gradient") !patterned else draft.wallpaper == id || draft.wallpaper == "pattern" && id == "doodles"
                            val title = s(if (id == "gradient") R.string.d_no_pattern else wallpaperTitles.getValue(id))
                            val item = draft.painted(shades, id)
                            Box(Modifier.size(62.dp).clip(RoundedCornerShape(13.dp)).clickable { draft = item }
                                .border(if (chosen) 2.dp else 1.dp, if (chosen) accent else colors.outlineVariant, RoundedCornerShape(13.dp))
                                .semantics { selected = chosen; contentDescription = title }) {
                                ChatWallpaper(item, Modifier.matchParentSize(), preview = true)
                            }
                        }
                    }
                    ColorSlots(shades) { draft = draft.painted(it) }
                    if (patterned) {
                        val value = draft.intensity ?: if (night) -.40f else .50f
                        ValueSlider(s(R.string.d_intensity), value, -1f..1f, (value * 100).roundToInt().toString()) {
                            draft = draft.copy(intensity = it)
                        }
                    }
                }
            }
        }
    }
}
