// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */

package dev.ondori.digues.ui

import androidx.annotation.StringRes
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.*
import androidx.compose.ui.layout.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*
import dev.ondori.digues.R
import dev.ondori.digues.core.MessageKey
import dev.ondori.digues.domain.Reactions
import kotlin.math.*
import androidx.compose.ui.graphics.drawscope.clipPath

internal class LiftedMessage(val layer: GraphicsLayer) {
    var touch = Offset.Unspecified
    var key by mutableStateOf<MessageKey?>(null)
    var origin by mutableStateOf(Offset.Zero)
    var size by mutableStateOf(IntSize.Zero)
    var viewport by mutableStateOf(Offset.Zero)
}

internal val LocalLift = staticCompositionLocalOf<LiftedMessage?> { null }

internal fun Modifier.trackMessages(lift: LiftedMessage) = onGloballyPositioned {
    lift.viewport = it.positionInRoot()
}.pointerInput(lift) {
    awaitEachGesture {
        lift.touch = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial).position
    }
}

@Composable
internal fun Modifier.liftMessage(key: MessageKey?): Modifier {
    if (key == null) return this
    val lift = LocalLift.current ?: return this
    return onGloballyPositioned {
        lift.origin = it.positionInRoot()
        lift.size = it.size
        lift.key = key
    }.drawWithContent {
        lift.layer.record { this@drawWithContent.drawContent() }
        drawLayer(lift.layer)
    }
}

internal data class MessageAction(@param:StringRes val title: Int, val icon: ImageVector, val invoke: () -> Unit, val status: String? = null)

internal object PopupMotion {
    const val duration = 330

    fun alpha(millis: Float): Float {
        val t = (millis / 150f).coerceIn(0f, 1f)
        return (cos((t + 1f) * PI) / 2.0).toFloat() + .5f
    }

    private fun overshoot(millis: Float, duration: Int, tension: Float): Float {
        val t = (millis / duration).coerceIn(0f, 1f) - 1f
        return t * t * ((tension + 1f) * t + tension) + 1f
    }

    fun scale(millis: Float) = .95f + .05f * overshoot(millis, 200, 2f)
    fun reactions(millis: Float) = overshoot(millis, 250, .5f)
    fun pointer(progress: Float) = (progress.coerceIn(.25f, 1f) - .25f) / .75f

    fun reactionScale(millis: Float, index: Int, count: Int): Float {
        val delay = (200 * abs((index + .5f) / count - .8f)).toInt()
        val elapsed = millis - delay
        return if (index == count - 1) overshoot(elapsed, 300, 2f)
        else EaseOut.transform((elapsed / 150f).coerceIn(0f, 1f))
    }
    fun left(progress: Float) = (1f - max(.25f, progress)).coerceAtLeast(0f)
}

internal fun popupInset(spare: Int, density: Float): Int {
    val tailOffset = ceil(51f * density).toInt()
    return min(spare / 4 + (16f * density).roundToInt(), max(0, spare - tailOffset))
}

internal fun popupPosition(
    viewport: IntSize, panel: IntSize, touch: Offset, density: Float, top: Int, bottom: Int
): IntOffset {
    fun dp(value: Int) = ceil(value * density).toInt()
    val x = if (touch.isSpecified) touch.x.toInt() - panel.width - dp(28) else (viewport.width - panel.width) / 2
    val y = if (touch.isSpecified) touch.y.toInt() - max(0, panel.height - dp(240)) else (viewport.height - panel.height) / 2
    val inset = min(dp(18), max(0, viewport.width - panel.width) / 2)
    return IntOffset(x.coerceIn(inset, viewport.width - inset - panel.width),
        y.coerceIn(top, max(top, viewport.height - bottom - panel.height)))
}

// Keep large cards legible when the full popup fits next to them. Small messages retain the touch anchor.
internal fun avoidCard(
    y: Int, height: Int, actions: IntRect, card: IntRect, top: Int, edge: Int, gap: Int
): Int {
    val covered = card.intersect(actions)
    if (covered.isEmpty || covered.width * covered.height * 2 < card.width * card.height) return y
    val above = card.top - gap - height
    val below = card.bottom + gap
    return when {
        above >= top && (below + height > edge || abs(y - above) < abs(y - below)) -> above
        below + height <= edge -> below
        else -> y
    }
}

@Composable
internal fun MessagePopup(
    key: MessageKey, options: List<MessageAction>, emoji: List<String>, owned: String?, expanded: Boolean, motion: Boolean,
    toggle: () -> Unit, react: (String) -> Unit, close: () -> Unit
) {
    val lift = LocalLift.current
    val anchor = remember(key) { lift?.touch ?: Offset.Unspecified }
    val panel = if (dark) lerp(colors.surface, Color.White, .065f) else colors.surface
    val density = LocalDensity.current
    val top = max(WindowInsets.systemBars.getTop(density), with(density) { 24.dp.roundToPx() })
    val bottom = max(WindowInsets.systemBars.getBottom(density) + with(density) { 40.dp.roundToPx() },
        WindowInsets.ime.getBottom(density) + with(density) { 10.dp.roundToPx() })
    val end = PopupMotion.duration.toFloat()
    val timeline = remember(key, motion) { Animatable(if (motion) 0f else end) }
    LaunchedEffect(timeline) {
        if (motion) timeline.animateTo(end, tween(PopupMotion.duration, easing = LinearEasing))
    }
    val canReact = emoji.isNotEmpty()
    val dismissMenu by rememberUpdatedState(close)
    val backdrop = Modifier.fillMaxSize().drawBehind {
        drawRect(Color.Black.copy(.24f * PopupMotion.alpha(timeline.value)))
        if (lift != null && lift.key == key) {
            val origin = lift.origin - lift.viewport
            clipRect(top = top.toFloat(), bottom = size.height - bottom) {
                translate(origin.x, origin.y) { drawLayer(lift.layer) }
            }
        }
    // A clickable parent merges the scroll semantics into the full window, including the keyboard.
    }.pointerInput(key) {
        detectTapGestures { dismissMenu() }
    }.semantics {
        dismiss {
            dismissMenu()
            true
        }
    }
    Layout(modifier = backdrop, content = {
        if (canReact) {
            ReactionStrip(emoji, owned, panel, timeline, expanded, toggle, react)
        }
        ActionList(options, panel, timeline, close)
    }) { parts, bounds ->
        val viewport = IntSize(bounds.maxWidth, bounds.maxHeight)
        val width = (viewport.width - 36.dp.roundToPx()).coerceIn(0, 304.dp.roundToPx())
        val maxHeight = max(0, viewport.height - top - bottom)
        val gap = if (canReact) 10.dp.roundToPx() else 0
        val strip = if (canReact) parts.first().measure(
            Constraints(width, width, maxHeight = max(0, maxHeight - gap - 48.dp.roundToPx()))
        ) else null
        val gapAndStrip = (strip?.height ?: 0) + gap
        val actions = parts.last().measure(Constraints(
            maxWidth = max(0, width - if (canReact) ceil(51.dp.toPx()).toInt() else 0),
            maxHeight = max(0, maxHeight - gapAndStrip)
        ))
        val block = IntSize(if (canReact) width else actions.width, gapAndStrip + actions.height)
        val at = popupPosition(viewport, block, anchor, density.density, top, bottom)
        val spare = block.width - actions.width
        val inset = if (canReact) popupInset(spare, density.density) else 0
        layout(viewport.width, viewport.height) {
            val card = if (lift != null && lift.key == key && lift.size.height > 0)
                IntRect((lift.origin - lift.viewport).round(), lift.size) else null
            val y = if (card == null) at.y else avoidCard(at.y, block.height,
                IntRect(at.x + inset, at.y + gapAndStrip, at.x + inset + actions.width, at.y + block.height),
                card, top, viewport.height - bottom, 8.dp.roundToPx())
            actions.place(at.x + inset, y + gapAndStrip)
            strip?.place(at.x, y)
        }
    }
}

@Composable
private fun ActionList(actions: List<MessageAction>, background: Color, progress: Animatable<Float, AnimationVector1D>,
                       close: () -> Unit) {
    val shape = RoundedCornerShape(12.dp)
    val scroll = rememberScrollState()
    Surface(Modifier.widthIn(min = 200.dp).width(IntrinsicSize.Max)
        .graphicsLayer {
            val scale = PopupMotion.scale(progress.value)
            transformOrigin = TransformOrigin(1f, 1f)
            scaleX = scale
            scaleY = scale
            alpha = PopupMotion.alpha(progress.value)
        }, color = background, shape = shape, shadowElevation = 6.dp) {
        Column(Modifier.verticalScroll(scroll)) {
            actions.forEach { option ->
                val activate = {
                    close()
                    option.invoke()
                }
                if (option.status != null) {
                    val description = s(option.title)
                    val minHeight = with(LocalDensity.current) { maxOf(44.dp, 34.sp.toDp() + 10.dp) }
                    Box(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = activate)
                        .height(minHeight).semantics { contentDescription = description }) {
                        Row(Modifier.matchParentSize().padding(start = 11.dp, end = 8.dp),
                            verticalAlignment = Alignment.CenterVertically) {
                            Icon(option.icon, null, Modifier.size(23.dp), tint = secondary)
                            Text(option.status, Modifier.weight(1f).padding(horizontal = 5.dp), color = secondary,
                                fontSize = 14.sp, lineHeight = 17.sp, letterSpacing = 0.sp,
                                maxLines = 2, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                            Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, Modifier.size(15.dp), tint = secondary)
                        }
                        HorizontalDivider(Modifier.align(Alignment.BottomCenter), thickness = Dp.Hairline,
                            color = secondary.copy(.18f))
                    }
                } else PopupAction(option.title, option.icon, option.title == R.string.d_delete, activate)
            }
        }
    }
}

@Composable
internal fun PopupAction(@StringRes title: Int, icon: ImageVector, danger: Boolean, activate: () -> Unit) {
    val color = if (danger) colors.error else ink
    Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = activate)
        .heightIn(min = 48.dp).padding(start = 18.dp, end = 15.dp, top = 5.dp, bottom = 5.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(19.dp)) {
        Icon(messageActionPainter(title, icon), null, Modifier.size(24.dp), tint = color)
        Text(s(title), color = color, fontSize = 16.sp, letterSpacing = 0.sp, lineHeight = 20.sp)
    }
}

@Composable
private fun ReactionStrip(
    emoji: List<String>, owned: String?, panel: Color, progress: Animatable<Float, AnimationVector1D>,
    expanded: Boolean, toggle: () -> Unit, react: (String) -> Unit
) {
    val shape = RoundedCornerShape(24.dp)
    Box(Modifier.graphicsLayer {
        val phase = PopupMotion.reactions(progress.value)
        transformOrigin = TransformOrigin(.875f, .5f)
        scaleX = phase
        scaleY = phase
        alpha = PopupMotion.alpha(progress.value)
    }.drawBehind {
        val x = size.width - 51.dp.toPx()
        val radius = 8.dp.toPx() * PopupMotion.pointer(PopupMotion.reactions(progress.value))
        drawCircle(panel, radius, Offset(x, size.height))
        drawCircle(panel, radius / 2f, Offset(x + 8.dp.toPx(), size.height + 15.dp.toPx()))
    }) {
        Surface(modifier = Modifier.drawWithCache {
            val mask = Path()
            val radius = CornerRadius(min(size.height / 2, 24.dp.toPx()))
            onDrawWithContent {
                val left = PopupMotion.left(PopupMotion.reactions(progress.value)) * size.width
                if (left <= 0f) drawContent() else {
                    mask.rewind()
                    mask.addRoundRect(RoundRect(Rect(left, 0f, size.width, size.height), radius))
                    clipPath(mask) { this@onDrawWithContent.drawContent() }
                }
            }
        }, color = panel, shape = shape, shadowElevation = 4.dp) {
            Column {
                BoxWithConstraints(Modifier.fillMaxWidth().padding(vertical = 6.dp, horizontal = 8.dp)) {
                    val edge = minOf(36.dp, maxWidth / (emoji.size + 1))
                    val text = with(LocalDensity.current) { (edge * .75f).toSp() }
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        emoji.forEachIndexed { index, item ->
                            val active = owned != null && Reactions.normalized(owned) == Reactions.normalized(item)
                            Box(Modifier.weight(1f).height(36.dp).clip(CircleShape)
                                .background(if (active) accent.copy(.22f) else Color.Transparent)
                                .clickable(role = Role.Button) { react(item) }, contentAlignment = Alignment.Center) {
                                Text(item, Modifier.graphicsLayer {
                                    val zoom = PopupMotion.reactionScale(progress.value, index, emoji.size + 1)
                                    scaleX = if (active) zoom * .76f else zoom
                                    scaleY = scaleX
                                }, fontSize = text, lineHeight = text * 1.18f, maxLines = 1)
                            }
                        }
                        Box(Modifier.weight(1f).height(36.dp).clickable(role = Role.Button, onClick = toggle),
                            contentAlignment = Alignment.Center) {
                            Icon(if (expanded) Icons.Outlined.KeyboardArrowUp else Icons.Outlined.KeyboardArrowDown,
                                s(R.string.d_emoji), Modifier.size(minOf(edge, 30.dp)).graphicsLayer {
                                    scaleX = PopupMotion.reactionScale(progress.value, emoji.size, emoji.size + 1)
                                    scaleY = scaleX
                                }.background(ink.copy(.20f), CircleShape).padding(3.dp), tint = ink)
                        }
                    }
                }
                AnimatedVisibility(expanded, enter = expandVertically(tween(250, easing = EaseOut)),
                    exit = shrinkVertically(tween(180, easing = EaseOut))) {
                    EmojiPage(Modifier, "", null, null, react, insideMenu = true)
                }
            }
        }
    }
}
