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
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.input.pointer.pointerInput
import kotlinx.coroutines.launch
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import dev.ondori.digues.R
import kotlin.math.ceil

internal val LocalSettingsPage = staticCompositionLocalOf { false }
internal object SettingsHint
internal data class CellInset(val dp: Int, val height: Int)

@Composable
internal fun SettingsPage(
    title: String, onBack: (() -> Unit)? = null, action: (@Composable () -> Unit)? = null,
    loading: Boolean = false, content: @Composable () -> Unit
) {
    val nav = LocalNav.current
    val viewport = viewportSize()
    val row = settingDp(when {
        minOf(viewport.width, viewport.height) >= 600.dp -> 58
        viewport.width > viewport.height -> 48
        else -> 56
    })
    val status = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val bottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val scroll = rememberScrollState()
    val scope = rememberCoroutineScope()
    val motion = !LocalStore.current.power.reduceMotion
    val titleFont = with(LocalDensity.current) { ceil(17.sp.toPx()).toSp() }
    val scrolled by remember(scroll) { derivedStateOf { scroll.value > 0 } }
    GlassSource { capture ->
        Box(Modifier.fillMaxSize().imePadding()) {
            Layout(modifier = Modifier.fillMaxSize().then(capture).background(colors.background).verticalScroll(scroll).navigationBarsPadding()
                .padding(top = status + row + settingDp(4), bottom = settingDp(12)), content = {
                CompositionLocalProvider(LocalSettingsPage provides true, content = content)
            }) { items, constraints ->
                val gap = ceil(12f * density).toInt()
                val children = items.map { it.measure(constraints.copy(minHeight = 0)) }
                var y = 0
                val offsets = IntArray(children.size) { i ->
                    if (i > 0 && items[i - 1].layoutId != SettingsHint && items[i].layoutId != SettingsHint) y += gap
                    y.also { y += children[i].height }
                }
                layout(constraints.maxWidth, constraints.constrainHeight(y)) {
                    children.forEachIndexed { i, child -> child.placeRelative(0, offsets[i]) }
                }
            }
            if (bottom > 0.dp && scroll.canScrollForward) Box(
                Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(maxOf(bottom, settingDp(40)))
            ) { EdgeFade(top = false) }
            Box(Modifier.fillMaxWidth().height(status + row + settingDp(6))) {
                if (scrolled) EdgeFade(top = true)
                Box(Modifier.fillMaxWidth().padding(top = status).height(row).pointerInput(scroll, motion) {
                    detectTapGestures {
                        scope.launch { if (motion) scroll.animateScrollTo(0) else scroll.scrollTo(0) }
                    }
                }) {
                    GlassPanel(Modifier.align(Alignment.CenterStart).padding(start = settingDp(6)).size(settingDp(46))) {
                        BackButton(onBack ?: nav::back)
                    }
                    Text(title, Modifier.align(settingCenter).padding(horizontal = settingDp(64)).semantics { heading() },
                        style = compactSettingText, fontSize = titleFont, fontWeight = FontWeight.Medium, color = ink,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (action != null) GlassPanel(Modifier.align(Alignment.CenterEnd).padding(end = settingDp(6)).size(settingDp(46))) {
                        action()
                    }
                    if (loading) LinearProgressIndicator(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(2.dp))
                }
            }
        }
    }
}

@Composable
private fun BackButton(onClick: () -> Unit) {
    val label = s(R.string.d_back)
    val color = ink
    Canvas(Modifier.fillMaxSize().clip(CircleShape).clickable(role = Role.Button, onClick = onClick)
        .semantics { contentDescription = label }) {
        fun px(n: Float) = ceil(n * density)
        val weight = px(2f)
        val mid = Offset(center.x - px(.66f), center.y)
        fun line(x: Float, y: Float, x2: Float, y2: Float) {
            drawLine(color, mid + Offset(x, y), mid + Offset(x2, y2), weight, StrokeCap.Round)
        }
        line(px(-6.75f), 0f, px(8f) - weight / 2f, 0f)
        val tip = px(-7.25f)
        val start = px(-.25f)
        val end = px(7f) - weight / 4f
        line(tip, -start, 0f, -end)
        line(tip, start, 0f, end)
    }
}

@Composable
private fun BoxScope.EdgeFade(top: Boolean) {
    val source = LocalBackdrop.current
    val base = colors.background
    val live = source != null
    if (source != null) {
        var origin by remember { mutableStateOf(Offset.Zero) }
        Spacer(Modifier.matchParentSize().onGloballyPositioned { origin = it.positionInRoot() }
            .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
            .drawWithCache {
                val depth = ceil((if (top) 32.dp else 28.dp).toPx()).coerceAtMost(size.height)
                val mask = if (top) Brush.verticalGradient(listOf(Color.Black, Color.Transparent),
                    size.height - depth, size.height) else Brush.verticalGradient(listOf(Color.Transparent, Color.Black), 0f, depth)
                onDrawWithContent { drawContent(); drawRect(mask, blendMode = BlendMode.DstIn) }
            }.glassBlur(source.layer, base, 12.dp) { source.origin - origin })
    }
    Spacer(Modifier.matchParentSize().drawWithCache {
        val depth = ceil((if (top) if (live) 56.dp else 48.dp else if (live) 40.dp else 30.dp).toPx())
            .coerceAtMost(size.height)
        val shade = base.copy(alpha = (if (live) 160 else 210) / 255f)
        val transparent = base.copy(alpha = 0f)
        val tint = if (top) Brush.verticalGradient(listOf(shade, transparent), size.height - depth, size.height)
            else Brush.verticalGradient(listOf(transparent, shade), 0f, depth)
        onDrawBehind { drawRect(tint) }
    })
}

@Composable
internal fun SettingsGroup(title: String?, content: @Composable () -> Unit) {
    val divider = if (dark) Color.Black.copy(.35f) else Color.Black.copy(.055f)
    var lines by remember { mutableStateOf<List<IntOffset>>(emptyList()) }
    Column(Modifier.fillMaxWidth().padding(horizontal = settingDp(12)).clip(RoundedCornerShape(settingDp(16)))
        .background(colors.surface)) {
        if (title != null) SettingHeading(title)
        Layout(content, Modifier.fillMaxWidth().drawWithContent {
            drawContent()
            val ltr = layoutDirection == LayoutDirection.Ltr
            for ((x, y) in lines) {
                val start = if (ltr) x.toFloat() else 0f
                val end = if (ltr) size.width else size.width - x
                drawLine(divider, Offset(start, y + .5f), Offset(end, y + .5f), 1f)
            }
        }) { items, constraints ->
            val rows = items.mapIndexed { i, item ->
                val cell = item.layoutId as? CellInset
                val height = if (cell != null && i < items.lastIndex) ceil(cell.height * density).toInt() + 1 else 0
                item.measure(constraints.copy(minWidth = 0, minHeight = height))
            }
            var height = 0
            val rules = mutableListOf<IntOffset>()
            val offsets = IntArray(rows.size) { i ->
                val inset = (items[i].layoutId as? CellInset)?.dp
                val y = height
                height += rows[i].height
                if (inset != null && i < rows.lastIndex) {
                    rules += IntOffset(ceil(inset * density).toInt(), height - 1)
                }
                y
            }
            lines = rules
            layout(constraints.maxWidth, height) {
                rows.forEachIndexed { i, child -> child.placeRelative(0, offsets[i]) }
            }
        }
    }
}
