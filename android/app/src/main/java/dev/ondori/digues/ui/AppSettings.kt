package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.runtime.saveable.rememberSaveable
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
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.asImageBitmap

private val appSources = listOf(
    Triple(AppCatalog.digues, R.string.d_digues, R.string.d_default_catalog_at_apps_digues_me),
    Triple(AppCatalog.official, R.string.d_official, R.string.d_maintained_by_webxdc_at_apps_testrun_org),
    Triple(AppCatalog.community, R.string.d_xdc_store, R.string.d_community_catalog_at_experintellia_github_io)
)

@Composable
internal fun CatalogSettings() {
    val nav = LocalNav.current
    val store = LocalStore.current
    val account = nav.accountId
    val base = store.options.catalogUrl
    val own = base.takeUnless { target -> appSources.any { it.first == target } } ?: store.options.customCatalog
    var editing by remember { mutableStateOf(false) }
    var checking by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    Column(Modifier.fillMaxSize().background(colors.surfaceVariant)) {
        Header(s(R.string.d_app_catalog), nav::back)
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding()) {
            Section {
                for ((url, title, detail) in appSources) {
                    ActionRow(s(title), detail = s(detail), trailing = {
                        RadioButton(base == url, null)
                    }) { if (!checking) store.update { it.copy(catalogUrl = url) } }
                }
                ActionRow(s(R.string.d_custom), detail = own ?: s(R.string.d_use_your_own_web_address), trailing = {
                    if (checking) CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
                    else RadioButton(base == own, null)
                }) { if (!checking) editing = true }
            }
            Hint(s(R.string.d_used_in_the_app_tab_when_attaching_a_chat_app_digues_and_official_list_ba9293d4))
        }
    }
    if (editing) StringPrompt(s(R.string.d_custom), own.orEmpty(), { editing = false }, label = s(R.string.d_address),
        valid = { AppCatalog.base(it) != null }) { value ->
        val url = AppCatalog.base(value) ?: return@StringPrompt
        checking = true
        scope.launch {
            try {
                store.appLibrary.fetch(account, url, force = true)
                ensureActive()
                if (account == store.accountId) store.update { it.copy(catalogUrl = url, customCatalog = url) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                store.error = e.userMessage(R.string.d_no_app_catalog_was_found_at_this_address)
            } finally { checking = false }
        }
    }
}

private val pinIcons = linkedMapOf(
    "check" to (Icons.Outlined.Checklist to R.string.android_pin_checklist),
    "list" to (Icons.AutoMirrored.Outlined.List to R.string.android_pin_list),
    "event" to (Icons.Outlined.CalendarToday to R.string.d_date),
    "clock" to (Icons.Outlined.Schedule to R.string.android_pin_clock),
    "star" to (Icons.Outlined.StarOutline to R.string.android_pin_star),
    "heart" to (Icons.Outlined.FavoriteBorder to R.string.d_heart),
    "flag" to (Icons.Outlined.Flag to R.string.d_flags),
    "saved" to (Icons.Outlined.BookmarkBorder to R.string.d_saved),
    "edit" to (Icons.Outlined.Edit to R.string.d_edit),
    "draw" to (Icons.Outlined.Brush to R.string.d_draw),
    "book" to (Icons.AutoMirrored.Outlined.MenuBook to R.string.android_pin_book),
    "school" to (Icons.Outlined.School to R.string.android_pin_school),
    "idea" to (Icons.Outlined.Lightbulb to R.string.android_pin_idea),
    "puzzle" to (Icons.Outlined.Extension to R.string.android_pin_puzzle),
    "game" to (Icons.Outlined.SportsEsports to R.string.d_games),
    "dice" to (Icons.Outlined.Casino to R.string.android_pin_dice),
    "music" to (Icons.Outlined.MusicNote to R.string.d_music),
    "map" to (Icons.Outlined.Map to R.string.d_location),
    "cart" to (Icons.Outlined.ShoppingCart to R.string.android_pin_cart),
    "chat" to (Icons.AutoMirrored.Outlined.Chat to R.string.d_chat),
    "people" to (Icons.Outlined.PeopleOutline to R.string.d_contacts),
    "trophy" to (Icons.Outlined.EmojiEvents to R.string.android_pin_trophy),
    "poll" to (Icons.Outlined.Poll to R.string.d_poll),
    "search" to (Icons.Outlined.Search to R.string.d_search),
    "play" to (Icons.Outlined.PlayCircleOutline to R.string.d_play),
    "code" to (Icons.Outlined.Code to R.string.d_code),
    "camera" to (Icons.Outlined.PhotoCamera to R.string.d_camera),
    "voice" to (Icons.Outlined.MicNone to R.string.d_voice),
    "files" to (Icons.Outlined.FolderOpen to R.string.d_files)
)

@Composable
internal fun PinIcon(account: Long, pin: AppPin?, fallback: ImageVector, tint: Color = Color.White) {
    val store = LocalStore.current
    val symbol = pinIcons[pin?.icon]?.first
    when {
        pin == null -> Icon(fallback, null, Modifier.fillMaxSize(), tint)
        symbol != null -> Icon(symbol, null, Modifier.fillMaxSize(), tint)
        pin.icon.isNotEmpty() -> Text(pin.icon, Modifier.clearAndSetSemantics { },
            fontSize = with(androidx.compose.ui.platform.LocalDensity.current) { 21.dp.toSp() }, maxLines = 1, softWrap = false)
        pin.isPoll -> TabGlyph(TabIcon.Poll, Icons.Outlined.Poll, true, false, tint)
        else -> {
            val icon = store.shortcuts.icon(account, pin)
            if (icon == null) Icon(fallback, null, Modifier.fillMaxSize(), tint)
            else Image(icon.asImageBitmap(), null, Modifier.fillMaxSize().clip(RoundedCornerShape(20)))
        }
    }
}

@Composable
internal fun BarSettings() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val account = nav.accountId
    val pins = store.options.profile(account).pins
    var selected by rememberSaveable(account) { mutableStateOf<String?>(null) }
    var picking by rememberSaveable(account) { mutableStateOf(false) }
    var saving by remember(account) { mutableStateOf(false) }
    var source by rememberSaveable(account) { mutableStateOf(store.options.catalogUrl) }
    val editor = pins.firstOrNull { it.token == selected }
    val scope = rememberCoroutineScope()
    fun change(list: List<AppPin>) { store.shortcuts.change(account, list) }
    fun move(index: Int, delta: Int) {
        if (index + delta !in pins.indices) return
        change(pins.toMutableList().apply { add(index + delta, removeAt(index)) })
    }
    fun install(app: CatalogApp?, uri: Uri?) {
        if (saving || account != store.accountId || store.changing) return
        val target = selected
        saving = true
        scope.launch {
            try {
                val added = store.shortcuts.add(account, app, uri, target)
                picking = false
                selected = added.token
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                store.error = e.userMessage(R.string.d_couldn_t_add_app)
            } finally { saving = false }
        }
    }
    BackHandler(picking) { if (!saving) picking = false }
    Column(Modifier.fillMaxSize().background(colors.surfaceVariant).navigationBarsPadding()) {
        if (picking) {
            Header(s(if (editor == null) R.string.d_add_app else R.string.d_change_app), { if (!saving) picking = false })
            Row(Modifier.fillMaxWidth().background(colors.surface).horizontalScroll(rememberScrollState()).padding(horizontal = 8.dp)) {
                val custom = store.options.customCatalog
                val sources = appSources.map { it.first to it.second } + listOfNotNull(custom?.let { it to R.string.d_custom })
                for ((url, title) in sources) {
                    TextButton({ source = url }, enabled = !saving) {
                        Text(s(title), color = if (url == source) accent else secondary,
                            fontWeight = if (source == url) FontWeight.Bold else FontWeight.Normal)
                    }
                }
            }
            if (saving) LinearProgressIndicator(Modifier.fillMaxWidth())
            Box(Modifier.fillMaxSize().background(colors.surface)) {
                CatalogList(account, source, saving, selected, { source = AppCatalog.digues },
                    { install(null, it) }, null) { install(it, null) }
            }
        } else {
            Header(s(R.string.d_attachment_bar), nav::back)
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())) {
                Section {
                    for ((i, pin) in pins.withIndex()) key(pin.token) {
                        Row(Modifier.fillMaxWidth().clickable { selected = pin.token }.heightIn(min = 60.dp)
                            .padding(start = 16.dp, end = 5.dp), verticalAlignment = Alignment.CenterVertically) {
                            Box(Modifier.size(40.dp).background(if (pin.isPoll) Color(0xFFEE7763) else Color(0xFF40B5B4), CircleShape),
                                contentAlignment = Alignment.Center) { Box(Modifier.size(28.dp)) { PinIcon(account, pin, Icons.Outlined.Widgets) } }
                            Text(if (pin.isPoll) s(R.string.d_poll) else pin.name, Modifier.weight(1f).padding(horizontal = 10.dp),
                                color = ink, fontSize = 16.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            Tool(Icons.Outlined.KeyboardArrowUp, R.string.d_move_up, enabled = i > 0) { move(i, -1) }
                            Tool(Icons.Outlined.KeyboardArrowDown, R.string.d_move_down, enabled = i < pins.lastIndex) { move(i, 1) }
                        }
                    }
                    if (pins.size < AppPin.LIMIT) ActionRow(s(R.string.d_add_app), Icons.Outlined.Add) { picking = true }
                }
                Hint(s(R.string.d_up_to_3_apps_the_first_one_sits_next_to_contact_the_others_come_after))
                if (pins != listOf(AppPin.poll)) Section {
                    ActionRow(s(R.string.d_reset_to_default), Icons.Outlined.Restore) { change(listOf(AppPin.poll)) }
                }
            }
        }
    }
    if (editor != null && !picking) Sheet({ selected = null }) {
        val tabs = remember(pins) { attachmentTabs(pins) }
        val index = tabs.indexOfFirst { it.pin?.token == editor.token }
        val title = if (editor.isPoll) s(R.string.d_poll) else editor.name
        var emoji by remember(editor.token) { mutableStateOf(false) }
        fun icon(value: String) {
            change(pins.map { if (it.token == editor.token) it.copy(icon = value) else it })
            emoji = false
        }
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())) {
            if (index >= 0) Box(Modifier.padding(horizontal = 8.dp).clearAndSetSemantics { }) {
                AttachmentBar(account, tabs, index, null)
            }
            ActionRow(s(R.string.d_change_app), Icons.Outlined.Widgets, title) { picking = true }
            PinChoices(account, editor, { emoji = !emoji }, ::icon)
            if (emoji) EmojiGrid(Modifier.heightIn(max = 275.dp), ::icon)
            ActionRow(s(R.string.d_remove_from_bar), Icons.Outlined.DeleteOutline, danger = true) {
                selected = null
                change(pins - editor)
            }
        }
    }
}

@Composable
private fun PinChoices(account: Long, pin: AppPin, toggleEmoji: () -> Unit, select: (String) -> Unit) {
    val choices = remember(pin.isPoll) {
        val skip = if (pin.isPoll) "poll" else "search"
        listOf("", "emoji") + pinIcons.keys.filterNot { it == skip }
    }
    val chosen = when {
        pin.isPoll && pin.icon == "poll" -> ""
        pin.icon.isEmpty() || pin.icon in pinIcons -> pin.icon
        else -> "emoji"
    }
    BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp)) {
        val columns = (maxWidth / 48.dp).toInt().coerceIn(1, 6)
        Column(Modifier.fillMaxWidth().selectableGroup(), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            for (row in choices.chunked(columns)) {
                Row(Modifier.fillMaxWidth()) {
                    for (id in row) {
                        val symbol = pinIcons[id]
                        val label = when {
                            symbol != null -> s(symbol.second)
                            id.isEmpty() -> s(R.string.d_app_icon)
                            chosen == "emoji" -> s(R.string.d_emoji) + " " + pin.icon
                            else -> s(R.string.d_emoji)
                        }
                        val active = chosen == id
                        Box(Modifier.weight(1f).height(48.dp).clip(CircleShape)
                            .selectable(active, role = Role.RadioButton) { if (id == "emoji") toggleEmoji() else select(id) }
                            .semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
                            val ring = if (active) Modifier.border(2.dp, accent, CircleShape) else Modifier
                            Box(Modifier.size(44.dp).then(ring).padding(4.dp).background(accent.copy(.1f), CircleShape),
                                contentAlignment = Alignment.Center) {
                                Box(Modifier.size(23.dp), contentAlignment = Alignment.Center) {
                                    when {
                                        symbol != null -> Icon(symbol.first, null, tint = accent)
                                        id.isEmpty() -> PinIcon(account, pin.copy(icon = ""), Icons.Outlined.Widgets, accent)
                                        active -> PinIcon(account, pin, Icons.Outlined.SentimentSatisfied, accent)
                                        else -> Icon(Icons.Outlined.SentimentSatisfied, null, tint = accent)
                                    }
                                }
                            }
                        }
                    }
                    if (row.size < columns) Spacer(Modifier.weight((columns - row.size).toFloat()))
                }
            }
        }
    }
}
