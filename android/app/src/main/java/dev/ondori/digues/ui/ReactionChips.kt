// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.icu.text.ListFormatter
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.*
import dev.ondori.digues.ChatController
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.badge
import kotlin.math.ceil

internal data class ReactionChip(val value: Reaction, val people: List<ContactInfo>?)

// The last measured positions also let a second event interrupt an unfinished transition.
internal class ReactionHistory(var items: List<ReactionChip>) {
    var frame = ReactionFrame.Empty
}

internal class ReactionChips(
    val history: ReactionHistory, val current: List<ReactionChip>, motion: Boolean
) {
    val source = history.frame
    var progress by mutableStateOf(if (motion && history.items != current) Animatable(0f) else null)
    var items by mutableStateOf(if (progress == null) current else current + history.items.filter { old ->
        current.none { it.value.emoji == old.value.emoji }
    })
    fun isEmpty() = items.isEmpty()
}

@Composable
internal fun reactionChips(c: ChatController, m: ChatMessage): ReactionChips {
    val live = m.reactions?.reactions
    val current = if (live.isNullOrEmpty()) emptyList() else live.map {
        ReactionChip(it, c.reactors.people(c.message(m.id), it.emoji))
    }
    val motion = !c.preview && !c.store.power.reduceMotion
    val history = remember(c, m.id) { ReactionHistory(current) }
    val group = remember(history, current, motion) { ReactionChips(history, current, motion) }
    val items = group.items
    if (history.items != items) SideEffect {
        history.items = items
        if (items.isEmpty()) history.frame = ReactionFrame.Empty
    }
    group.progress?.let { animation ->
        LaunchedEffect(group) {
            animation.animateTo(1f, tween(250, easing = MessageEase))
            group.items = current
            group.progress = null
        }
    }
    return group
}

@Composable
internal fun ReactionBar(c: ChatController, m: ChatMessage, chips: ReactionChips, modifier: Modifier) {
    val density = LocalDensity.current.density
    val locale = appLocale()
    val motion = !c.preview && !c.store.power.reduceMotion
    val canReact = !m.isInfo && c.selected.isEmpty() && c.canReact
    val foreground = messageAction
    val self = c.store.profile?.takeIf { it.id == c.account }
    val metrics = remember(density) { ReactionLayout(density) }
    val items = chips.items
    CompositionLocalProvider(LocalDensity provides remember(density) { Density(density, 1f) }) {
        val style = remember(metrics) {
            TextStyle(fontWeight = FontWeight.Bold, fontSize = (metrics.counterMin / density).sp, letterSpacing = 0.sp)
        }
        val measurer = rememberTextMeasurer()
        val widths = remember(chips, measurer, metrics) {
            chips.current.associate { item ->
                val counter = if (item.people == null) measurer.measure(badge(item.value.count), style).size.width else 0
                item.value.emoji to metrics.width(item.people?.size ?: 0, counter)
            }
        }
        Layout(modifier = modifier, content = {
            for ((index, item) in items.withIndex()) key(item.value.emoji) {
                val r = item.value
                val owners = item.people
                val names = remember(owners, locale, self?.name) {
                    owners?.map { person -> if (person.id == 1L) self?.name ?: person.displayName else person.displayName }
                        ?.let { ListFormatter.getInstance(locale).format(it) }
                }
                val spoken = if (names != null) s(R.string.d_arg_from_arg, r.emoji, names) else r.emoji + " " + r.count
                val action = if (r.isFromSelf) s(R.string.d_remove_reaction) else s(R.string.d_react_arg, r.emoji)
                val tint by animateColorAsState(if (r.isFromSelf) accent else foreground.copy(39f / 255f),
                    if (motion) tween(250, easing = MessageEase) else snap(), label = "reaction")
                val active = index < chips.current.size
                val interactive = if (!canReact || !active) Modifier else
                    Modifier.clickable(role = Role.Button, onClickLabel = action) { c.react(m, r.emoji) }
                Layout(modifier = Modifier.clip(CircleShape).background(tint).then(interactive)
                    .clearAndSetSemantics {
                        if (active) {
                            contentDescription = spoken
                            selected = r.isFromSelf
                        } else hideFromAccessibility()
                    }, content = {
                        Box(contentAlignment = Alignment.Center) {
                            Text(r.emoji, fontSize = 17.sp, lineHeight = 20.sp, letterSpacing = 0.sp,
                                modifier = Modifier.wrapContentSize(unbounded = true))
                        }
                        if (owners != null) ReactionFaces(owners, self?.name, chips.progress)
                        else Box(contentAlignment = Alignment.Center) {
                            Text(badge(r.count), style = style,
                                color = if (r.isFromSelf) onAccentText else foreground, maxLines = 1)
                        }
                    }) { children, constraints ->
                    val icon = children[0].measure(Constraints.fixed(metrics.icon, metrics.icon))
                    val detail = children[1].measure(Constraints(minWidth = if (owners == null) metrics.counterMin else 0,
                        maxHeight = metrics.height))
                    layout(constraints.maxWidth, metrics.height) {
                        icon.placeRelative(metrics.iconStart, (metrics.height - icon.height) / 2)
                        detail.placeRelative(if (owners == null) metrics.counterStart else metrics.avatarStart,
                            (metrics.height - detail.height) / 2)
                    }
                }
            }
        }) { children, constraints ->
            val target = metrics.arrange(constraints.maxWidth, widths)
            val frame = chips.progress?.let { chips.source.towards(target, it.value) } ?: target
            chips.history.frame = frame
            val placed = children.mapIndexedNotNull { i, measurable ->
                val slot = frame.positions[items[i].value.emoji] ?: return@mapIndexedNotNull null
                slot to measurable.measure(Constraints.fixed(slot.width, metrics.height))
            }
            layout(constraints.constrainWidth(frame.width), constraints.constrainHeight(frame.height)) {
                for ((slot, child) in placed) {
                    val x = slot.x.toInt()
                    val y = slot.y.toInt()
                    if (frame === target) child.placeRelative(x, y)
                    else child.placeRelativeWithLayer(x, y) {
                        translationX = slot.x - x
                        translationY = slot.y - y
                        scaleX = slot.scale
                        scaleY = slot.scale
                        alpha = slot.alpha
                    }
                }
            }
        }
    }
}

private class FaceTrack(val person: ContactInfo, val from: ReactionFace, val to: Int?) {
    var last = from
    fun frame(t: Float) = if (t == 1f) ReactionFace(to ?: from.x, if (to == null) 0f else 1f) else from.towards(to, t)
}

private class FaceHistory {
    var displayed: List<FaceTrack> = emptyList()
}

@Composable
private fun ReactionFaces(people: List<ContactInfo>, self: String?, animation: Animatable<Float, AnimationVector1D>?) {
    val size = with(LocalDensity.current) { ceil(20.dp.toPx()).toInt() }
    val step = (size * .8f).toInt()
    val history = remember(size) { FaceHistory() }
    val faces = remember(history, people, animation) {
        val old = if (animation == null) emptyList() else history.displayed
        val current = people.mapIndexed { i, person ->
            val start = old.find { it.person.id == person.id }?.last
                ?: ReactionFace(i * step, if (old.isEmpty()) 1f else 0f)
            FaceTrack(person, start, i * step)
        }
        val removed = old.filter { before -> people.none { it.id == before.person.id } }
            .map { FaceTrack(it.person, it.last, null) }
        (current + removed).sortedByDescending { it.to ?: it.from.x }
    }
    SideEffect { history.displayed = faces }
    val blend = if (faces.size == 1) Modifier else Modifier.graphicsLayer {
        compositingStrategy = CompositingStrategy.Offscreen
    }
    Layout(modifier = blend, content = {
        for (face in faces) key(face.person.id) {
            val person = face.person
            val ring = if (faces.size == 1) Modifier else Modifier.drawBehind {
                val scale = animation?.let { face.frame(it.value).scale } ?: 1f
                drawCircle(Color.Transparent, (size / 2f + ceil(1.67.dp.toPx())) * scale, blendMode = BlendMode.Clear)
            }
            val effect = if (animation == null) ring else ring.graphicsLayer {
                val scale = face.frame(animation.value).scale
                scaleX = scale
                scaleY = scale
                alpha = scale
            }
            Avatar(if (person.id == 1L) self ?: person.displayName else person.displayName,
                person.color, person.profileImage, 20.dp, modifier = effect,
                overlap = { (face.frame(animation?.value ?: 1f).x.toFloat() / step).coerceIn(0f, 1f) })
        }
    }) { measurables, constraints ->
        val children = measurables.map { it.measure(Constraints.fixed(size, size)) }
        val right = faces.maxOf { maxOf(it.from.x, it.to ?: 0) }
        layout(constraints.constrainWidth(size + right), size) {
            val fraction = animation?.value ?: 1f
            children.forEachIndexed { i, child ->
                val face = faces[i]
                face.last = face.frame(fraction)
                child.placeRelative(face.last.x, 0)
            }
        }
    }
}
