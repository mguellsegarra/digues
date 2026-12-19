package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.ui.text.AnnotatedString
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
import android.app.TimePickerDialog
import android.text.format.DateFormat
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.ui.graphics.*
import androidx.compose.ui.semantics.*
import androidx.compose.runtime.saveable.rememberSaveable
import coil3.compose.AsyncImage
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlin.math.*

@Composable
internal fun AppearancePreview(style: Appearance, size: Int?, modifier: Modifier = Modifier, wallpaper: Boolean = true) {
    val label = s(R.string.d_chat_preview_82f6b2a2)
    val profile = LocalStore.current.profile
    val locale = appLocale()
    val time = remember(locale) { LocalTime.of(19, 20).format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale)) }
    Box(modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = label }) {
        if (wallpaper) ChatWallpaper(style, Modifier.matchParentSize())
        Column(Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 13.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            for (out in listOf(false, true)) {
                val shape = BubbleShape(out, false, false, style.radius)
                val color = bubbleColor(out, style)
                val text = style.contentColor(out, color)
                val fill = style.messageBrush(out) ?: SolidColor(color)
                val tint = style.messageAction(out, color, text)
                val stamp = style.stamp(out, color, text)
                Column(Modifier.align(if (out) Alignment.End else Alignment.Start)
                    .padding(start = if (out) 40.dp else 0.dp, end = if (out) 0.dp else 40.dp)
                    .widthIn(max = 560.dp).background(fill, shape)
                    .padding(start = if (out) 11.dp else 17.dp, end = if (out) 17.dp else 11.dp,
                        top = 8.dp, bottom = 5.667.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (!out) Row(Modifier.height(IntrinsicSize.Min).clip(RoundedCornerShape(6.dp)).background(tint.copy(.10f))) {
                        Spacer(Modifier.width(3.dp).fillMaxHeight().background(tint))
                        Column(Modifier.padding(horizontal = 8.dp, vertical = 4.dp)) {
                            Text(profile?.name ?: s(R.string.d_you), color = tint, fontSize = 14.sp,
                                fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(s(R.string.d_good_morning), color = text, fontSize = 14.sp)
                        }
                    }
                    val body = s(if (out) R.string.d_it_s_morning_in_valls else R.string.d_do_you_know_what_time_it_is)
                    MessageFont(size) {
                        StampedText(remember(body) { AnnotatedString(body) }, text) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                TimeAndDelivery(time, stamp.label, stamp.check, if (out) 28 else null)
                            }
                        }
                    }
                }
            }
        }
    }
}

private val titles = mapOf("home" to R.string.d_home, "spring" to R.string.d_spring, "snow" to R.string.d_snow,
    "gem" to R.string.d_gem, "studio" to R.string.d_studio, "tulip" to R.string.d_tulip, "heart" to R.string.d_heart,
    "forest" to R.string.d_forest, "arcade" to R.string.d_arcade, "classic" to R.string.d_classic,
    "day" to R.string.d_day, "night" to R.string.d_night, "nightBlue" to R.string.d_night_blue)

@Composable
private fun ThemeTile(style: Appearance, label: String, emoji: String?, night: Boolean, chosen: Boolean, click: () -> Unit) {
    val round = RoundedCornerShape(15.dp)
    val outgoing = style.bubbleColor(night, true)
    val incoming = style.bubbleColor(night, false)
    Column(Modifier.width(88.dp).clip(round).clickable(onClick = click)
        .semantics(mergeDescendants = true) { selected = chosen }.padding(3.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Box(Modifier.fillMaxWidth().height(if (emoji == null) 76.dp else 103.dp)
            .then(if (chosen) Modifier.border(2.dp, accent, round) else Modifier)
            .padding(4.dp).clip(RoundedCornerShape(11.dp)).border(.6.dp, colors.outlineVariant, RoundedCornerShape(11.dp))) {
            ChatWallpaper(style, Modifier.matchParentSize(), night, true)
            Column(Modifier.fillMaxSize().padding(horizontal = 5.dp, vertical = 9.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                val radius = style.radius.coerceIn(2f, 10f)
                val left = BubbleShape(false, false, false, radius)
                val right = BubbleShape(true, false, false, radius)
                val stroke = if (night) Color.White.copy(.12f) else Color.Black.copy(.13f)
                Spacer(Modifier.size(50.dp, 21.dp).background(incoming, left).border(.6.dp, stroke, left))
                Spacer(Modifier.align(Alignment.End).size(45.dp, 21.dp)
                    .background(style.messageBrush(true) ?: SolidColor(outgoing), right).border(.6.dp, stroke, right))
                if (emoji != null) Text(emoji, Modifier.align(Alignment.CenterHorizontally), fontSize = 20.sp,
                    lineHeight = 24.sp, maxLines = 1)
            }
        }
        Text(label, color = if (chosen) accent else ink, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
internal fun ThemeStrip(options: UserOptions, key: ChatKey?) {
    val store = LocalStore.current
    val night = dark
    val selected = options.resolve(night, key).preset
    val choices = remember(options.themes) { builtIns.map { it.id } + options.themes.map { it.id } }
    val scroll = androidx.compose.foundation.lazy.rememberLazyListState(
        initialFirstVisibleItemIndex = choices.indexOf(selected).coerceAtLeast(0))
    LaunchedEffect(selected) {
        val idx = choices.indexOf(selected)
        if (idx >= 0 && scroll.layoutInfo.visibleItemsInfo.none { it.index == idx }) scroll.animateScrollToItem(idx)
    }
    LazyRow(Modifier.fillMaxWidth(), state = scroll, contentPadding = PaddingValues(horizontal = 10.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        items(choices, key = { it }) { id ->
            val custom = options.themes.firstOrNull { it.id == id }
            val name = custom?.name ?: s(titles.getValue(id))
            val emoji = builtIns.firstOrNull { it.id == (custom?.base ?: id) }?.emoji ?: "🎨"
            val choice = options.themeFor(options.palette(night), id)
            ThemeTile(choice, name, emoji, night, selected == id) {
                store.update { if (key == null) it.copy(themeId = id) else it.setStyle(night, key, choice) }
            }
        }
    }
}

@Composable
internal fun PaletteStrip(options: UserOptions, types: List<String> = palettes, night: Boolean = dark) {
    val store = LocalStore.current
    Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 12.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        for (type in types) {
            val isDark = type.startsWith("night")
            ThemeTile(options.themeFor(type), s(titles.getValue(type)), null, isDark, options.palette(night) == type) {
                store.update {
                    val mode = if (isDark == night || types.size < 4) it.night else if (isDark) "dark" else "light"
                    if (isDark) it.copy(darkPalette = type, night = mode) else it.copy(lightPalette = type, night = mode)
                }
            }
        }
    }
}

private val triggers = mapOf("system" to R.string.d_appearance_system, "scheduled" to R.string.d_scheduled,
    "brightness" to R.string.d_by_brightness, "off" to R.string.d_off)

@Composable
internal fun AppearanceScreen(chatId: Long? = null) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val key = chatId?.let { ChatKey(nav.accountId, it) }
    val user = store.options
    val night = dark
    val style = user.resolve(night, key)
    var messageEditor by rememberSaveable { mutableStateOf<String?>(null) }
    SettingsPage(s(if (key == null) R.string.d_appearance else R.string.d_chat_theme)) {
        Column(Modifier.fillMaxWidth().background(colors.surface)) {
            AppearancePreview(style, user.messageSize)
            ThemeStrip(user, key)
            ActionRow(s(R.string.d_chat_themes), Icons.Outlined.ColorLens) { nav.go(Screen.Themes, chatId) }
            ActionRow(s(R.string.d_chat_wallpaper), Icons.Outlined.Wallpaper) { nav.go(Screen.Wallpaper, chatId) }
        }
        if (key == null) Section(s(R.string.d_night_mode)) {
            ActionRow(s(R.string.d_auto_night_mode), Icons.Outlined.BrightnessAuto, trailing = {
                Text(s(triggers.getValue(user.night.takeIf { it in triggers } ?: "off")), color = accent)
            }) { nav.go(Screen.AutoNight) }
            ToggleRow(s(R.string.d_night_mode), night, Icons.Outlined.DarkMode) { on ->
                store.update { it.copy(night = if (on) "dark" else "light") }
            }
        }
        Section(s(R.string.d_messages)) {
            if (key == null) ActionRow(s(R.string.d_text_size), Icons.Outlined.FormatSize, trailing = {
                Text(user.messageSize?.toString() ?: s(R.string.d_appearance_system), color = accent)
            }) { messageEditor = "size" }
            ActionRow(s(R.string.d_message_corners), Icons.Outlined.RoundedCorner, trailing = {
                Text(style.radius.roundToInt().toString(), color = accent)
            }) { messageEditor = "radius" }
            if (key == null) {
                ToggleRow(s(R.string.d_large_emoji), user.largeEmoji, Icons.Outlined.SentimentSatisfiedAlt,
                    s(R.string.d_show_emoji_only_messages_bigger)) { value -> store.update { it.copy(largeEmoji = value) } }
                ActionRow(s(R.string.d_animated_emoji), Icons.Outlined.Animation) { nav.go(Screen.Stickers) }
            }
        }
        if (key != null) {
            Section {
                ActionRow(s(R.string.d_reset_to_default), Icons.Outlined.Restore, danger = true) {
                    store.update { it.setStyle(night, key, null) }
                }
            }
            Hint(s(R.string.d_this_wallpaper_applies_only_to_this_chat_on_this_device))
        } else {
            Section(s(R.string.d_media_viewer)) {
                ToggleRow(s(R.string.d_tap_edges_to_browse), user.tapEdges, Icons.Outlined.Swipe,
                    s(R.string.d_tap_the_left_or_right_edge_to_see_the_next_photo_or_video)) { value ->
                    store.update { it.copy(tapEdges = value) }
                }
            }
            Section(s(R.string.d_tab_bar)) {
                ToggleRow(s(R.string.d_tab_bar), user.bottomBar, Icons.Outlined.ViewColumn) { value ->
                    store.update { it.copy(bottomBar = value) }
                }
                ToggleRow(s(R.string.d_contacts_tab), user.contactsTab, Icons.Outlined.Contacts) { value ->
                    store.update { it.copy(contactsTab = value) }
                }
            }
            Section(s(R.string.d_app_icon)) { IconStrip(user.launcher) }
        }
    }
    messageEditor?.let { kind ->
        val text = kind == "size"
        val title = s(if (text) R.string.d_message_text_size else R.string.d_bubble_corner_radius)
        val system = LocalDensity.current.systemMessageSize()
        var follows by rememberSaveable(kind) { mutableStateOf(user.messageSize == null) }
        var value by rememberSaveable(kind) {
            mutableFloatStateOf(if (text) (user.messageSize ?: system).coerceIn(MessageSizes).toFloat() else style.radius)
        }
        val points = if (text) value.roundToInt().takeUnless { follows } else user.messageSize
        Sheet({ messageEditor = null }) {
            Column(Modifier.fillMaxWidth().weight(1f, fill = false).verticalScroll(rememberScrollState())) {
                AppearancePreview(if (text) style else style.copy(radius = value), points)
                if (text) {
                    ToggleRow(s(R.string.d_use_system_text_size), follows) { on ->
                        if (!on) value = system.toFloat()
                        follows = on
                    }
                }
                if (!text || !follows) {
                    val range = if (text) MessageSizes else 0..17
                    ValueSlider(title, value, range.first.toFloat()..range.last.toFloat(), value.roundToInt().toString(),
                        range.last - range.first - 1) { value = it }
                }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                TextButton(onClick = { if (text) follows = true else value = 17f }) { Text(s(R.string.d_reset)) }
                TextButton(onClick = {
                    messageEditor = null
                    store.update {
                        if (text) it.copy(messageSize = points)
                        else it.setStyle(night, key, it.resolve(night, key).copy(radius = value.roundToInt().toFloat()))
                    }
                }) { Text(s(R.string.d_done)) }
            }
        }
    }
}

@Composable
private fun IconStrip(current: String) {
    val store = LocalStore.current
    var pending by remember { mutableStateOf<LauncherIcon?>(null) }
    LazyRow(contentPadding = PaddingValues(horizontal = 10.dp, vertical = 10.dp)) {
        items(LauncherIcon.entries, key = { it.name }) { icon ->
            val checked = current == icon.name
            Column(Modifier.width(82.dp).clip(RoundedCornerShape(14.dp)).clickable(enabled = pending == null) {
                pending = icon
                store.action {
                    try {
                        icon.activate(store.app)
                        store.update { it.copy(launcher = icon.name) }
                    } finally { pending = null }
                }
            }.semantics(mergeDescendants = true) { selected = checked }.padding(4.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Box(Modifier.size(67.dp).then(if (checked) Modifier.border(2.dp, accent, RoundedCornerShape(17.dp)) else Modifier)
                    .padding(4.dp).clip(RoundedCornerShape(13.dp))) {
                    AsyncImage(icon.artwork, null, Modifier.fillMaxSize())
                    if (pending == icon) Busy()
                }
                Text(s(icon.label), fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    color = if (checked) accent else ink)
            }
        }
    }
}

@Composable
internal fun AutoNightScreen() {
    val store = LocalStore.current
    val options = store.options
    val context = LocalContext.current
    val locale = appLocale()
    val night = dark
    val current = options.night.takeIf { it in triggers } ?: "off"
    SettingsPage(s(R.string.d_auto_night_mode)) {
        Section {
            for ((code, title) in triggers) {
                ActionRow(s(title), trailing = { if (code == current) Icon(Icons.Outlined.Check, null, tint = accent) }) {
                    val mode = if (code != "off") code else if (night) "dark" else "light"
                    store.update { it.copy(night = mode) }
                }
            }
        }
        if (current == "scheduled") Section {
            for (start in listOf(true, false)) {
                val time = if (start) options.nightFrom else options.nightUntil
                val rendered = LocalTime.ofSecondOfDay(time * 60L)
                    .format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(locale))
                ActionRow(s(if (start) R.string.d_from else R.string.d_to), trailing = { Text(rendered, color = accent) }) {
                    TimePickerDialog(context, { _, h, m ->
                        val minutes = h * 60 + m
                        store.update { if (start) it.copy(nightFrom = minutes) else it.copy(nightUntil = minutes) }
                    }, time / 60, time % 60, DateFormat.is24HourFormat(context)).show()
                }
            }
        }
        if (current == "brightness") {
            val threshold = java.text.NumberFormat.getPercentInstance(locale).format(options.brightnessThreshold)
            Section {
                ValueSlider(s(R.string.d_brightness_threshold), options.brightnessThreshold, 0f..1f, threshold) { threshold ->
                    store.update { it.copy(brightnessThreshold = threshold) }
                }
            }
            Hint(s(R.string.d_the_night_theme_shows_while_screen_brightness_is_below_arg, threshold))
        }
        if (current != "off") Section(s(R.string.d_night_theme)) { PaletteStrip(options, palettes.takeLast(2), true) }
    }
}
