// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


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
import android.view.HapticFeedbackConstants
import androidx.compose.animation.*
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material.icons.automirrored.outlined.Backspace
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.rememberTextMeasurer
import kotlin.math.*

@Composable
internal fun PanelTabs(
    c: ChatController, pager: PagerState, search: Boolean, toggleSearch: () -> Unit, switch: (Int) -> Unit
) {
    val nav = LocalNav.current
    val current = pager.currentPage
    val duration = if (c.store.power.reduceMotion) 0 else 200
    val base = if (dark) lerp(colors.surface, Color.White, .075f) else colors.surface
    val surface = Modifier.shadow(2.dp, CircleShape).clip(CircleShape).background(base)
        .border(.6.dp, ink.copy(alpha = .085f), CircleShape)
    val tool = Modifier.size(36.dp).then(surface)
    Box(Modifier.fillMaxWidth().height(48.dp).padding(horizontal = 8.dp)) {
        Box(Modifier.align(Alignment.CenterStart)) {
            Tool(if (search) Icons.Outlined.Close else Icons.Outlined.Search,
                if (search) R.string.d_close_search else R.string.d_search, tool, ink.copy(.72f), onClick = toggleSearch)
        }
        if (pager.pageCount > 1) {
            BoxWithConstraints(Modifier.align(Alignment.Center).fillMaxWidth().padding(horizontal = 46.dp),
                contentAlignment = Alignment.Center) {
                val labels = listOf(s(R.string.d_emoji), s(R.string.d_gifs), s(R.string.d_stickers))
                val density = LocalDensity.current
                val measure = rememberTextMeasurer()
                val font = with(density) { 14.dp.toSp() }
                val style = remember(font) {
                    TextStyle(fontSize = font, fontWeight = FontWeight.Bold, lineHeight = font * 1.24f, letterSpacing = 0.sp)
                }
                val widths = remember(labels, style, maxWidth, density) {
                    val natural = labels.map { with(density) { measure.measure(it, style).size.width.toDp().value } }
                    val space = (maxWidth.value - 8f).coerceAtLeast(0f)
                    val scale = ((space - natural.sum()) / 96f).coerceIn(.35f, 1f)
                    val cells = natural.mapIndexed { i, width -> width + scale * (if (i == 1) 24f else 36f) }
                    val fit = min(1f, space / cells.sum())
                    cells.map { it * fit }
                }
                val tint = accent.copy(20f / 255f)
                Row(Modifier.then(surface).padding(horizontal = 4.dp).selectableGroup().drawBehind {
                    val at = (pager.currentPage + pager.currentPageOffsetFraction).coerceIn(0f, 2f)
                    val index = at.toInt()
                    val next = (index + 1).coerceAtMost(2)
                    val t = at - index
                    val unit = size.width / widths.sum().coerceAtLeast(1f)
                    fun padding(i: Int) = if (i == 1) 1f else 7f
                    val left = widths.take(index).sum() + (widths[index] * t)
                    val width = widths[index] * (1f - t) + widths[next] * t
                    val pad = (padding(index) * (1f - t) + padding(next) * t).coerceAtMost(width * .12f)
                    drawRoundRect(tint, Offset((left + pad) * unit, 5.dp.toPx()),
                        Size((width - 2f * pad) * unit, 26.dp.toPx()), CornerRadius(13.dp.toPx()))
                }, verticalAlignment = Alignment.CenterVertically) {
                    labels.forEachIndexed { index, text ->
                        Box(Modifier.width(widths[index].dp).height(36.dp).clip(CircleShape)
                            .selectable(current == index, role = Role.Tab) { switch(index) },
                            contentAlignment = Alignment.Center) {
                            Text(text, Modifier.graphicsLayer {
                                val selected = 1f - abs(pager.currentPage + pager.currentPageOffsetFraction - index).coerceIn(0f, 1f)
                                alpha = .6f + .2f * selected
                            }, style = style, color = ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
            }
        }
        AnimatedVisibility(current != 1, Modifier.align(Alignment.CenterEnd),
            enter = fadeIn(tween(duration, easing = EaseOut)) + scaleIn(tween(duration, easing = EaseOut)),
            exit = fadeOut(tween(duration, easing = EaseOut)) + scaleOut(tween(duration, easing = EaseOut))) {
            if (current == 0) BackspaceKey(c, tool)
            else Tool(Icons.Outlined.Settings, R.string.d_sticker_settings, tool, ink.copy(.72f)) { nav.go(Screen.Stickers) }
        }
    }
}

internal fun ChatController.backspace(): Boolean {
    val field = input
    val range = field.selection
    if (range.max == 0) return false
    val start = if (!range.collapsed) range.min else {
        val iterator = android.icu.text.BreakIterator.getCharacterInstance()
        iterator.setText(field.text)
        iterator.preceding(range.min).coerceAtLeast(0)
    }
    change(TextFieldValue(field.text.removeRange(start, range.max), TextRange(start)))
    return true
}

@Composable
private fun BackspaceKey(c: ChatController, modifier: Modifier) {
    val available = c.input.selection.max > 0
    val view = LocalView.current
    val label = s(R.string.d_delete)
    fun erase(): Boolean {
        if (!c.backspace()) return false
        view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
        return true
    }
    Box(modifier.semantics {
        contentDescription = label
        role = Role.Button
        if (!available) disabled()
        onClick { erase() }
    }.pointerInput(c, available) {
        if (!available) return@pointerInput
        detectTapGestures(onPress = {
            coroutineScope {
                var repeated = false
                val held = launch {
                    var interval = 350L
                    while (isActive) {
                        delay(interval)
                        if (!erase()) break
                        repeated = true
                        interval = max(50L, interval - 100)
                    }
                }
                val released = tryAwaitRelease()
                held.cancel()
                if (released && !repeated) erase()
            }
        })
    }, contentAlignment = Alignment.Center) {
        Icon(Icons.AutoMirrored.Outlined.Backspace, null, Modifier.size(21.dp), tint = ink.copy(if (available) .72f else .35f))
    }
}
