// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.graphics.Paint
import android.graphics.Typeface
import android.os.Build
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Chat
import androidx.compose.material.icons.outlined.AccountCircle
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.*
import androidx.compose.ui.layout.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import dev.ondori.digues.R
import dev.ondori.digues.domain.MainTabSizes
import dev.ondori.digues.domain.badge
import kotlin.math.*

internal val tabEase = Easing { t -> 1f - (1f - t) * (1f - t) }

@Composable
internal fun GlassTabs(layer: GraphicsLayer, selected: Int, contacts: Boolean, modifier: Modifier, select: (Int) -> Unit) {
    val store = LocalStore.current
    val tabs = remember(contacts) { if (contacts) listOf(0, 1, 2) else listOf(0, 2) }
    val titles = tabs.map { s(when (it) { 0 -> R.string.d_chats; 1 -> R.string.d_contacts; else -> R.string.d_settings }) }
    val density = LocalDensity.current
    val other = store.profiles.sumOf { if (it.id != store.accountId) it.unread else 0 }
    val motion = !store.power.reduceMotion
    val blur = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && motion
    val base = if (dark) lerp(colors.surface, Color.White, .048f) else colors.surface
    val rim = if (dark) Color.White.copy(.10f) else Color.White.copy(.92f)
    val profile = store.profile
    var offset by remember { mutableStateOf(Offset.Zero) }
    val haptic = LocalHapticFeedback.current
    val latest by rememberUpdatedState(select)
    var hover by remember(tabs) { mutableIntStateOf(-1) }
    val finger = remember { mutableStateOf(Offset.Zero) }
    val zoom = animateFloatAsState(if (hover != -1) 1.055f else 1f,
        if (motion) spring(.75f, 1500f) else snap(), label = "tab drag")
    BoxWithConstraints(modifier.navigationBarsPadding().padding(horizontal = 8.dp).padding(bottom = 8.dp)
        .widthIn(max = 328.dp).fillMaxWidth().height(56.dp).graphicsLayer {
            scaleX = zoom.value
            scaleY = zoom.value
            if (size.width > 0 && size.height > 0)
                transformOrigin = TransformOrigin((finger.value.x / size.width).coerceIn(0f, 1f), .5f)
        }.shadow(6.dp, CircleShape, ambientColor = Color.Black.copy(.28f), spotColor = Color.Black.copy(.24f))
        .clip(CircleShape).onGloballyPositioned { offset = it.positionInRoot() }) {
        val widths = remember(titles, constraints.maxWidth, density) {
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL) }
            MainTabSizes.measure(constraints.maxWidth - with(density) { 4.dp.roundToPx() * 2 }, density.density) { size ->
                paint.textSize = ceil(size * density.density)
                titles.map { paint.measureText(it) }
            }
        }
        if (blur) Spacer(Modifier.matchParentSize().glassBlur(layer, base, 11.dp) { -offset })
        Row(Modifier.matchParentSize().background(base.copy(if (blur) .86f else .99f))
            .border(.5.dp, rim, CircleShape).padding(4.dp).selectableGroup()
            .pointerInput(widths, tabs) {
                fun update(point: Offset) {
                    var x = point.x
                    val index = widths.widths.indexOfFirst { w -> x -= w; x < 0f }.let { if (it < 0) tabs.lastIndex else it }
                    finger.value = point
                    if (hover != tabs[index]) haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    hover = tabs[index]
                }
                try {
                    detectDragGesturesAfterLongPress(onDragStart = ::update, onDragEnd = {
                        if (hover in tabs) latest(hover)
                        hover = -1
                    }, onDragCancel = { hover = -1 }) { change, _ -> update(change.position) }
                } finally {
                    hover = -1
                }
            }) {
            tabs.forEachIndexed { index, tab ->
                val active = tab == (if (hover != -1) hover else selected)
                val count = if (tab == 0) store.dialogs?.unread ?: 0 else if (tab == 2) other else 0
                val width = with(density) { widths.widths[index].toDp() }
                val font = with(density) { widths.textSize.dp.toSp() }
                val phase by animateFloatAsState(if (active) 1f else 0f,
                    if (motion) tween(320, easing = tabEase) else snap(), label = "tab selection")
                val tint = lerp(ink, accent, phase)
                val fill = accent.copy(.09f * tabEase.transform(phase))
                Box(Modifier.width(width).fillMaxHeight().clip(CircleShape).selectable(selected == tab, role = Role.Tab,
                    interactionSource = null, indication = null) { latest(tab) }.drawBehind {
                    if (phase > 0f) scale(.6f + .4f * phase) {
                        drawRoundRect(fill, cornerRadius = CornerRadius(min(size.width, size.height) / 2))
                    }
                }, contentAlignment = Alignment.TopCenter) {
                    Box(Modifier.padding(top = 4.dp).size(24.dp), contentAlignment = Alignment.Center) {
                        when (tab) {
                            0 -> TabGlyph(TabIcon.Chats, Icons.AutoMirrored.Outlined.Chat, active, motion, tint)
                            1 -> TabGlyph(TabIcon.Contacts, Icons.Outlined.AccountCircle, active, motion, tint)
                            2 -> if (profile?.photo != null) Avatar(profile.name, profile.color, profile.photo, 22.dp)
                                 else TabGlyph(TabIcon.Settings, Icons.Outlined.Settings, active, motion, tint)
                        }
                    }
                    Text(titles[index], Modifier.padding(top = 28.33.dp), fontSize = font, lineHeight = font * 1.3f,
                        fontWeight = if (active) FontWeight.ExtraBold else FontWeight.Medium, color = tint,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    TabCounter(count, motion, fill.compositeOver(base), otherProfiles = tab == 2)
                }
            }
        }
    }
}

@Composable
private fun TabCounter(count: Int, motion: Boolean, gap: Color, otherProfiles: Boolean) {
    val font = with(LocalDensity.current) { 10.dp.toSp() }
    var previous by remember { mutableIntStateOf(count) }
    SideEffect { if (count > 0) previous = count }
    AnimatedVisibility(count > 0, Modifier.offset(x = 11.dp, y = .67.dp),
        enter = if (motion) scaleIn(tween(380, easing = EaseOut)) else EnterTransition.None,
        exit = if (motion) scaleOut(tween(380, easing = EaseOut)) else ExitTransition.None) {
        Box(Modifier.background(gap, CircleShape).padding(1.33.dp).height(16.dp).widthIn(min = 16.dp)
            .background(accent, CircleShape).padding(horizontal = 4.dp), contentAlignment = Alignment.Center) {
            val label = if (otherProfiles) R.plurals.d_count_unread_in_other_profiles else R.plurals.d_count_unread_messages
            val description = if (count > 0) pluralStringResource(label, count, count) else null
            Text(badge(if (count > 0) count else previous), Modifier.clearAndSetSemantics {
                if (description != null) stateDescription = description
            }, color = onAccentText, fontWeight = FontWeight.Medium,
                fontSize = font, lineHeight = font * 1.2f, maxLines = 1)
        }
    }
}

@Composable
internal fun ComposeButton(visible: Boolean, modifier: Modifier, click: () -> Unit) {
    FloatingAction(visible, modifier, click) {
        Icon(painterResource(R.drawable.compose_message), s(R.string.d_new_message), Modifier.size(32.dp))
    }
}

@Composable
internal fun FloatingAction(visible: Boolean, modifier: Modifier, click: () -> Unit, content: @Composable () -> Unit) {
    val phase = animateFloatAsState(if (visible) 1f else 0f,
        if (LocalStore.current.power.reduceMotion) snap() else tween(380, easing = EaseOut), label = "compose visibility")
    if (visible || phase.value > 0f) {
        FloatingActionButton(onClick = { if (visible) click() }, modifier = modifier.size(48.dp).graphicsLayer {
            alpha = phase.value
            scaleX = .4f + .6f * phase.value
            scaleY = scaleX
            translationY = 40.dp.toPx() * (1f - phase.value)
        }, shape = CircleShape, containerColor = accent, contentColor = colors.onPrimary, content = content)
    }
}
