// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import android.graphics.Paint
import android.graphics.Typeface
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.ondori.digues.domain.AttachmentStrip
import kotlin.math.*
import kotlinx.coroutines.flow.first

private val gather = MotionCurve(.42f, 0f, 1f, 1f)

internal fun attachmentScale(time: Float, position: Int): Float {
    val elapsed = time - 32f * (3 - position)
    return when {
        elapsed <= 0f -> 0f
        elapsed <= 200f -> 1.1f * tickEasing.transform(elapsed / 200f)
        elapsed <= 300f -> 1.1f - .1f * gather.transform((elapsed - 200f) / 100f)
        else -> 1f
    }
}

internal fun attachmentAlpha(time: Float, position: Int): Float =
    EaseBoth.transform(((time - 32f * (3 - position)) / 200f).coerceIn(0f, 1f))

@Composable
internal fun AttachmentBar(account: Long, tabs: List<AttachmentTab>, selected: Int, choose: ((AttachmentTab) -> Unit)?) {
    val motion = choose != null && !LocalStore.current.power.reduceMotion
    val density = LocalDensity.current
    val font = with(density) { 11.dp.toSp() }
    val titles = tabs.map { it.title() }
    val pressed = accent
    val ordinary = if (dark) Color.White else Color(0xFF333333)
    val fill = colors.surfaceContainer
    val rim = if (dark) Color.White.copy(.12f) else Color.Black.copy(.06f)
    val entrance = remember { Animatable(if (motion) 0f else 400f) }
    LaunchedEffect(motion) {
        if (motion && entrance.value == 0f) entrance.animateTo(400f, tween(400, 20, ViewerEase))
        else entrance.snapTo(400f)
    }
    BoxWithConstraints(Modifier.fillMaxWidth().padding(7.dp).height(56.dp)
        .shadow(4.dp, CircleShape).background(fill).border(.5.dp, rim, CircleShape).padding(4.dp)) {
        val viewport = constraints.maxWidth
        val strip = remember(titles, viewport, density) {
            val label = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
                // Measure at 12 dp before the attach variant switches to 11 dp, keeping its breathing room.
                textSize = 12f * density.density
            }
            AttachmentStrip(titles.map { label.measureText(it).roundToInt() }, density.density, viewport)
        }
        val scroll = rememberScrollState(if (choose == null) strip.reveal(selected) else 0)
        LaunchedEffect(strip, selected) {
            snapshotFlow { scroll.maxValue }.first { it < Int.MAX_VALUE }
            val reveal = strip.reveal(selected)
            if (!motion) scroll.scrollTo(reveal)
            else scroll.animateScrollTo(reveal, tween(280, easing = EaseOut))
        }
        Row(Modifier.fillMaxSize().scrollEdges(scroll, fill, 8.dp).horizontalScroll(scroll).selectableGroup()) {
            tabs.forEachIndexed { index, entry ->
                key(entry.id) {
                    val chosen = selected == index
                    val phase by animateFloatAsState(if (chosen) 1f else 0f,
                        if (motion) tween(320, easing = tabEase) else snap(), label = "attachment tab")
                    val tint = lerp(ordinary, pressed, phase)
                    val highlight = pressed.copy(.09f * tabEase.transform(phase))
                    val width = with(density) { strip.widths[index].toDp() }
                    val grow = Modifier.graphicsLayer {
                        val value = attachmentScale(entrance.value, index)
                        scaleX = value
                        scaleY = value
                    }
                    Box(Modifier.width(width).fillMaxHeight().graphicsLayer {
                        alpha = attachmentAlpha(entrance.value, index)
                    }.then(if (choose == null) Modifier else Modifier.selectable(chosen, role = Role.Tab,
                        interactionSource = null, indication = null) { choose(entry) })
                        .drawBehind {
                            if (phase > 0) scale((.6f + .4f * phase) * min(1f, attachmentScale(entrance.value, index))) {
                                drawRoundRect(highlight, cornerRadius = CornerRadius(size.minDimension / 2))
                            }
                        }, contentAlignment = Alignment.TopCenter) {
                        Box(Modifier.padding(top = 4.dp).size(24.dp).then(grow)) {
                            val glyph = when (entry.id) {
                                "photo" -> TabIcon.Gallery
                                "file" -> TabIcon.Files
                                "location" -> TabIcon.Location
                                "contact" -> TabIcon.Contacts
                                "poll" -> TabIcon.Poll.takeIf { entry.pin?.icon.isNullOrEmpty() }
                                else -> null
                            }
                            if (glyph != null) TabGlyph(glyph, entry.icon, chosen, motion, tint)
                            else PinIcon(account, entry.pin, entry.icon, tint)
                        }
                        Text(titles[index], Modifier.padding(top = 29.33.dp).padding(horizontal = 8.dp).then(grow),
                            color = tint, fontSize = font, lineHeight = font * 1.3f,
                            fontWeight = if (chosen) FontWeight.ExtraBold else FontWeight.Medium,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}
