package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Verified
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import android.os.Build
import androidx.annotation.StringRes
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.toArgb
import androidx.compose.foundation.text.selection.TextSelectionColors
import androidx.compose.foundation.text.selection.LocalTextSelectionColors
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.semantics.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.window.DialogWindowProvider
import androidx.compose.ui.window.SecureFlagPolicy
import androidx.core.view.WindowCompat
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.pluralStringResource
import androidx.annotation.PluralsRes
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import coil3.compose.AsyncImage
import java.io.File
import android.provider.Settings
import android.database.ContentObserver
import java.time.LocalTime
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.*

internal val LocalStore = staticCompositionLocalOf<AppStore> { error("Missing Digues store") }

internal val colors: ColorScheme @Composable get() = MaterialTheme.colorScheme
internal val dark: Boolean @Composable get() = colors.background.luminance() < .4f
internal val accent: Color @Composable get() = colors.primary
internal fun accentForeground(tint: Color, text: Boolean): Color {
    val light = tint.luminance() + .05f
    if (1.05f / light >= if (text) 4.5f else 3f) return Color.White
    val deep = Color(0xFF1B131A)
    return if (light >= (deep.luminance() + .05f) * 4.5f) deep else Color.Black
}
internal val onAccentText: Color @Composable get() = accentForeground(accent, true)
internal val accentHex: String @Composable get() {
    val tint = accent
    return remember(tint) { "#%06X".format(rgb(tint.toArgb())) }
}
internal val accentOnBlack: Color @Composable get() {
    val tint = accent
    return when {
        tint == Color(diguesAccent(false)) -> Color(diguesAccent(true))
        tint.luminance() < .175f -> lerp(tint, Color.White, .46f)
        else -> tint
    }
}
internal val secondary: Color @Composable get() = colors.onSurfaceVariant
internal val ink: Color @Composable get() = colors.onSurface

@Composable internal fun appLocale() = LocalResources.current.configuration.locales[0]
@Composable internal fun s(@StringRes res: Int) = stringResource(res)
@Composable internal fun ErrorText.localized() = if (status == null) s(resource) else s(resource, status)
@Composable internal fun s(@StringRes res: Int, vararg args: Any) = stringResource(res, *args)

@Composable
internal fun DiguesTheme(options: UserOptions, content: @Composable () -> Unit) {
    val night = resolvedNight(options)
    val primary = Color(options.resolve(night).accent ?: diguesAccent(night))
    val scheme = if (night) darkColorScheme(
        primary = primary, onPrimary = Color.White, surface = Color(0xFF221821), background = Color(0xFF1B131A),
        onSurface = Color(0xFFFFFFFF), onBackground = Color.White, onSurfaceVariant = Color(0xFF9C8499),
        surfaceContainer = Color(0xFF2C1F2B), surfaceContainerHigh = Color(0xFF322330),
        surfaceVariant = Color(0xFF2C1F2B), outlineVariant = Color(0x66000000), error = Color(0xFFEB5545)
    ) else lightColorScheme(
        primary = primary, onPrimary = Color.White, surface = Color.White, background = Color(0xFFF1F1F3),
        onSurface = Color(0xFF1A1D21), onBackground = Color(0xFF1A1D21), onSurfaceVariant = Color(0xFF75787A),
        surfaceContainer = Color.White, surfaceContainerHigh = Color(0xFFF2F4F6),
        surfaceVariant = Color(0xFFF1F3F5), outlineVariant = Color(0xFFE6E6E6), error = Color(0xFFDB4141)
    )
    val nightBlack = night && options.darkPalette == "night"
    val result = if (nightBlack) scheme.copy(
        surface = Color(0xFF1C1C1E), background = Color(0xFF000000), surfaceContainer = Color(0xFF252527),
        surfaceContainerHigh = Color(0xFF353537), surfaceVariant = Color(0xFF303033),
        onSurfaceVariant = Color(0xFFA0A0A8)
    ) else scheme
    AccentTheme(result, primary, content)
}

@Composable
internal fun AccentTheme(base: ColorScheme, tint: Color, content: @Composable () -> Unit) {
    val scheme = remember(base, tint) {
        val darkSurface = base.surface.luminance() < .4f
        val selection = lerp(base.surface, tint, if (darkSurface) .22f else .10f)
        val foreground = accentForeground(tint, false)
        base.copy(primary = tint, secondary = tint, surfaceTint = tint, onPrimary = foreground,
            onSecondary = foreground, primaryContainer = selection, secondaryContainer = selection,
            onPrimaryContainer = base.onSurface, onSecondaryContainer = base.onSurface,
            inversePrimary = tint, surfaceContainerLow = base.surface, surfaceContainerHighest = base.surfaceContainerHigh,
            surfaceContainerLowest = base.background, surfaceDim = base.background, surfaceBright = base.surface,
            outline = base.onSurfaceVariant)
    }
    val selection = remember(tint) { TextSelectionColors(tint, tint.copy(.32f)) }
    MaterialTheme(colorScheme = scheme) {
        CompositionLocalProvider(LocalContentColor provides scheme.onSurface, LocalTextSelectionColors provides selection,
            LocalTextStyle provides LocalTextStyle.current.copy(letterSpacing = 0.sp), content = content)
    }
}

@Composable
private fun resolvedNight(options: UserOptions): Boolean {
    val context = LocalContext.current
    val system = isSystemInDarkTheme()
    val minute by produceState(LocalTime.now().toSecondOfDay() / 60, options.night) {
        while (options.night == "scheduled") {
            val now = LocalTime.now()
            value = now.toSecondOfDay() / 60
            delay((60 - now.second) * 1000L)
        }
    }
    val brightness by produceState<Float?>(null, options.night, context) {
        if (options.night != "brightness") {
            value = null
            return@produceState
        }
        val resolver = context.contentResolver
        callbackFlow {
            val observer = object : ContentObserver(null) {
                override fun onChange(selfChange: Boolean) { trySend(Unit) }
            }
            resolver.registerContentObserver(Settings.System.getUriFor(Settings.System.SCREEN_BRIGHTNESS), false, observer)
            trySend(Unit)
            awaitClose { resolver.unregisterContentObserver(observer) }
        }.conflate().map {
            Settings.System.getInt(resolver, Settings.System.SCREEN_BRIGHTNESS, -1)
                .takeIf { it >= 0 }?.let { it.coerceAtMost(255) / 255f }
        }.flowOn(Dispatchers.IO).catch { emit(null) }.collect { value = it }
    }
    var prior by remember(options.night) { mutableStateOf(false) }
    val current = options.nightAt(minute, brightness, prior, system)
    SideEffect { prior = current }
    return current
}

@Composable
internal fun Tool(icon: ImageVector, @StringRes label: Int, modifier: Modifier = Modifier, tint: Color = ink,
                  enabled: Boolean = true, onClick: () -> Unit) {
    IconButton(onClick = onClick, modifier = modifier.size(48.dp), enabled = enabled) {
        Icon(icon, s(label), tint = if (enabled) tint else secondary.copy(alpha = .45f), modifier = Modifier.size(24.dp))
    }
}

@Composable
internal fun Header(
    title: String, onBack: (() -> Unit)? = null, subtitle: String? = null,
    leading: (@Composable () -> Unit)? = null, onTitle: (() -> Unit)? = null,
    actions: @Composable RowScope.() -> Unit = {}
) {
    Row(Modifier.fillMaxWidth().background(colors.surface).statusBarsPadding().heightIn(min = 56.dp)
        .padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        if (onBack != null) Tool(Icons.AutoMirrored.Outlined.ArrowBack, R.string.d_back, onClick = onBack)
        leading?.invoke()
        Column(
            Modifier.weight(1f).then(if (onTitle != null) Modifier.clickable(onClick = onTitle) else Modifier)
                .padding(start = if (leading == null) 12.dp else 8.dp, end = 4.dp, top = 5.dp, bottom = 5.dp)
        ) {
            Text(title, fontSize = (if (subtitle == null) 20 else 18).sp, letterSpacing = 0.sp, fontWeight = FontWeight.SemiBold,
                maxLines = 1, overflow = TextOverflow.Ellipsis, color = ink)
            if (subtitle != null) Text(subtitle, fontSize = 13.sp, lineHeight = 17.sp, letterSpacing = 0.sp,
                color = secondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        actions()
    }
    HorizontalDivider(thickness = Dp.Hairline, color = colors.outlineVariant)
}

@Composable
internal fun Primary(label: String, modifier: Modifier = Modifier, enabled: Boolean = true,
                     busy: Boolean = false, onClick: () -> Unit) {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) .97f else 1f, tween(180, easing = EaseOut), label = "button")
    Button(
        onClick = onClick, enabled = enabled && !busy, shape = RoundedCornerShape(14.dp),
        modifier = modifier.fillMaxWidth().heightIn(min = 50.dp).graphicsLayer { scaleX = scale; scaleY = scale },
        interactionSource = source, colors = ButtonDefaults.buttonColors(containerColor = accent,
            contentColor = onAccentText, disabledContainerColor = accent.copy(if (busy) 1f else .5f),
            disabledContentColor = onAccentText)
    ) {
        if (busy) CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp, color = colors.onPrimary)
        else Text(label, fontWeight = FontWeight.SemiBold, fontSize = 17.sp, letterSpacing = 0.sp, textAlign = TextAlign.Center)
    }
}

@Composable
internal fun Avatar(name: String, color: String?, photo: String?, size: Dp,
                    modifier: Modifier = Modifier, icon: ImageVector? = null, overlap: (() -> Float)? = null) {
    val night = dark
    val gradient = remember(name, color, icon, night) {
        val special = if (icon == null) null else color?.removePrefix("#")?.toLongOrNull(16)
        if (special != null) {
            val fill = Color((special or 0xff000000).toInt())
            Brush.verticalGradient(listOf(androidx.compose.ui.graphics.lerp(fill, Color.White, .2f), fill))
        } else {
            val pair = AvatarGradient.peer(color, name.hashCode(), night)
            Brush.verticalGradient(listOf(Color(pair.top), Color(pair.bottom)))
        }
    }
    Box(modifier.size(size).clip(CircleShape).background(gradient), contentAlignment = Alignment.Center) {
        if (icon != null) Icon(icon, null, Modifier.size(size * .55f), tint = Color.White)
        else {
            val initials = remember(name) { EmojiText.initials(name) }
            val letters = if (size <= 20.dp) .44f else .37f
            val type = with(LocalDensity.current) { (size * letters).toSp() }
            val center = if (overlap == null) Modifier else Modifier.graphicsLayer {
                val covered = overlap()
                translationX = this.size.width * .09f * covered
                translationY = .33.dp.toPx()
                scaleX = 1f - .12f * covered
                scaleY = scaleX
            }
            Text(initials, center, style = androidx.compose.ui.text.TextStyle(color = Color.White, fontWeight = FontWeight.Medium,
                fontSize = type, letterSpacing = 0.sp), maxLines = 1, softWrap = false)
            if (photo != null) AsyncImage(File(photo), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        }
    }
}

@Composable
internal fun ChatCounter(chat: ChatListItem, small: Boolean = false) {
    Counter(chat.freshMessageCounter, chat.isMuted, small,
        if (chat.isMuted) R.plurals.d_count_unread_messages_muted else R.plurals.d_count_unread_messages)
}

@Composable
internal fun Counter(
    value: Int, muted: Boolean = false, small: Boolean = false,
    @PluralsRes spoken: Int? = R.plurals.d_count_unread_messages
) {
    if (value <= 0) return
    val height = if (small) 18.dp else 20.666.dp
    Box(
        Modifier.defaultMinSize(minWidth = height, minHeight = height).clip(CircleShape)
            .background(if (muted) (if (dark) Color(0xFF5E475B) else Color(0xFFB4BBC2)) else accent)
            .padding(horizontal = if (small) 5.dp else 6.333.dp), contentAlignment = Alignment.Center
    ) {
        val font = with(LocalDensity.current) { (if (small) 11.dp else 13.dp).toSp() }
        val description = spoken?.let { pluralStringResource(it, value, value) }
        val semantics = if (description == null) Modifier else Modifier.clearAndSetSemantics { stateDescription = description }
        Text(badge(value), semantics, color = if (muted) Color.White else onAccentText, fontWeight = FontWeight.Medium,
            fontSize = font, lineHeight = font * 1.24f, maxLines = 1)
    }
}

@Composable
internal fun ActionRow(
    title: String, icon: ImageVector? = null, detail: String? = null, danger: Boolean = false,
    trailing: (@Composable () -> Unit)? = null, modifier: Modifier = Modifier, onClick: (() -> Unit)? = null
) {
    if (LocalSettingsPage.current) {
        SettingsAction(title, icon, detail, danger, trailing, modifier, onClick)
        return
    }
    Row(modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
        .heightIn(min = if (detail == null) 52.dp else 64.dp).padding(horizontal = 18.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(18.dp)) {
        if (icon != null) Icon(icon, null, Modifier.size(24.dp), tint = if (danger) colors.error else secondary)
        Column(Modifier.weight(1f)) {
            Text(title, fontSize = 16.sp, color = if (danger) colors.error else ink)
            if (detail != null) Text(detail, fontSize = 13.sp, lineHeight = 18.sp, color = secondary)
        }
        trailing?.invoke()
    }
}

@Composable
internal fun SectionTitle(title: String) {
    Text(title, Modifier.padding(start = 18.dp, end = 18.dp, top = 14.dp, bottom = 5.dp),
        color = accent, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
}

@Composable
internal fun Section(title: String? = null, content: @Composable () -> Unit) {
    if (LocalSettingsPage.current) {
        SettingsGroup(title, content)
        return
    }
    Column(Modifier.fillMaxWidth().padding(top = 10.dp).background(colors.surface)) {
        if (title != null) SectionTitle(title)
        content()
    }
}

@Composable
internal fun ToggleRow(title: String, value: Boolean, icon: ImageVector? = null, detail: String? = null,
                       enabled: Boolean = true, toggle: (Boolean) -> Unit) {
    ActionRow(title, icon, detail, modifier = Modifier.toggleable(value, enabled, Role.Switch, onValueChange = toggle), trailing = {
        SettingSwitch(value)
    })
}

@Composable
internal fun Hint(text: String) {
    if (LocalSettingsPage.current) {
        Text(text, Modifier.layoutId(SettingsHint).padding(horizontal = settingDp(24))
            .padding(top = settingDp(10), bottom = settingDp(17)), style = settingText, color = secondary, fontSize = 14.sp)
        return
    }
    Text(text, Modifier.padding(horizontal = 18.dp, vertical = 8.dp), color = secondary, fontSize = 14.sp, lineHeight = 19.sp,
        style = LocalTextStyle.current.copy(lineBreak = androidx.compose.ui.text.style.LineBreak.Heading))
}

@Composable
internal fun DialogBars(isLight: Boolean) {
    // The dialog reads its bar appearance only when its window is created.
    val window = (LocalView.current.parent as? DialogWindowProvider)?.window
    LaunchedEffect(window, isLight) {
        if (window != null) WindowCompat.getInsetsController(window, window.decorView).apply {
            isAppearanceLightStatusBars = isLight
            isAppearanceLightNavigationBars = isLight
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun Sheet(onClose: () -> Unit, dismissible: Boolean = true, content: @Composable ColumnScope.() -> Unit) {
    val store = LocalStore.current
    val isLight = !dark
    val secure = store.options.hideInRecents || store.privateSurfaces > 0
    val canDismiss by rememberUpdatedState(dismissible)
    ModalBottomSheet(onDismissRequest = { if (canDismiss) onClose() }, sheetState = rememberModalBottomSheetState(
        skipPartiallyExpanded = true, confirmValueChange = { it != SheetValue.Hidden || canDismiss }),
        properties = ModalBottomSheetProperties(isAppearanceLightStatusBars = isLight,
            isAppearanceLightNavigationBars = isLight, securePolicy = if (secure) SecureFlagPolicy.SecureOn else SecureFlagPolicy.Inherit),
        containerColor = colors.surface, shape = RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp)) {
        DialogBars(isLight)
        CompositionLocalProvider(LocalSettingsPage provides false) {
            Column(Modifier.fillMaxWidth().navigationBarsPadding().imePadding().padding(bottom = 12.dp), content = content)
        }
    }
}

@Composable
internal fun Confirm(title: String, button: String, dismiss: () -> Unit, detail: String? = null, danger: Boolean = false,
                     confirm: () -> Unit) {
    AlertDialog(
        onDismissRequest = dismiss, containerColor = colors.surface,
        title = { Text(title, fontSize = 20.sp, fontWeight = FontWeight.SemiBold) },
        text = detail?.let { { Text(it) } },
        dismissButton = { TextButton(onClick = dismiss) { Text(s(R.string.d_cancel)) } },
        confirmButton = { TextButton(onClick = { dismiss(); confirm() }) { Text(button, color = if (danger) colors.error else accent) } }
    )
}

@Composable
internal fun Busy(modifier: Modifier = Modifier) {
    Box(modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        CircularProgressIndicator(Modifier.size(30.dp), strokeWidth = 3.dp)
    }
}

@Composable
internal fun EmptyLabel(text: String, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
        Text(text, fontSize = 16.sp, color = secondary, textAlign = TextAlign.Center)
    }
}

@Composable
internal fun DarkSurfaceBars() {
    val store = LocalStore.current
    DisposableEffect(store) {
        store.darkSurfaces++
        onDispose { store.darkSurfaces-- }
    }
}

@Composable
internal fun viewportSize(): androidx.compose.ui.unit.DpSize {
    val size = androidx.compose.ui.platform.LocalWindowInfo.current.containerSize
    return with(LocalDensity.current) {
        androidx.compose.ui.unit.DpSize(size.width.toDp(), size.height.toDp())
    }
}

@Composable
internal fun Modifier.scrollEdges(scroll: ScrollState, surface: Color, width: Dp = 10.dp): Modifier {
    val spec = if (LocalStore.current.power.reduceMotion) androidx.compose.animation.core.snap<Float>()
        else tween(320, easing = EaseOut)
    val left = animateFloatAsState(if (scroll.canScrollBackward) 1f else 0f, spec, label = "leading edge")
    val right = animateFloatAsState(if (scroll.canScrollForward) 1f else 0f, spec, label = "trailing edge")
    return drawWithCache {
        val span = width.toPx()
        val leading = Brush.horizontalGradient(listOf(surface, Color.Transparent), endX = span)
        val trailing = Brush.horizontalGradient(listOf(Color.Transparent, surface), startX = size.width - span)
        onDrawWithContent {
            drawContent()
            if (left.value > 0) drawRect(leading, size = Size(span, size.height), alpha = left.value)
            if (right.value > 0) drawRect(trailing, Offset(size.width - span, 0f), Size(span, size.height), right.value)
        }
    }
}

@Composable
internal fun SystemBadge(modifier: Modifier) {
    Box(modifier.size(16.dp), contentAlignment = Alignment.Center) {
        Spacer(Modifier.size(10.dp).background(Color.White, CircleShape))
        Icon(Icons.Filled.Verified, s(R.string.d_system), Modifier.fillMaxSize(), tint = accent)
    }
}
