// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import androidx.compose.animation.core.Easing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.core.ChatMessage
import dev.ondori.digues.domain.PollOption
import dev.ondori.digues.domain.PollState
import kotlin.math.ceil

internal val PollEase = Easing { t -> 1f - (1f - t) * (1f - t) }

@Composable
private fun Modifier.pollTap(
    role: Role, enabled: Boolean, ink: Color, onHold: () -> Unit, onClick: () -> Unit
): Modifier {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    return drawBehind {
        if (pressed) drawRoundRect(ink.copy(.08f), cornerRadius = CornerRadius(6.dp.toPx()))
    }.combinedClickable(source, indication = null, role = role, enabled = enabled, onLongClick = onHold, onClick = onClick)
}

@Composable
private fun PollAnswer(
    option: PollOption, poll: PollState, show: Boolean, chosen: Boolean, checked: Boolean, textColor: Color, color: Color,
    canVote: Boolean, reducedMotion: Boolean, onHold: () -> Unit, vote: () -> Unit
) {
    val pct = poll.percentage(option.id)
    val correct = poll.correct == option.id
    val accent = when {
        poll.quiz && correct && show -> Color(0xFF2FAE69)
        poll.quiz && checked && show -> Color(0xFFE55754)
        else -> color
    }
    val motion = if (reducedMotion) snap<Float>() else tween(300, easing = PollEase)
    val percentage = animateFloatAsState(if (show) pct.toFloat() else 0f, motion, label = "vote")
    val reveal = animateFloatAsState(if (show) 1f else 0f, motion, label = "poll results")
    val inset = (32.67f * LocalDensity.current.fontScale.coerceIn(1f, 2f)).dp
    val active = checked || chosen
    val interaction = if (!canVote || show) Modifier else Modifier.pollTap(
        if (poll.multiple) Role.Checkbox else Role.RadioButton, true, textColor, onHold, vote)
    Box(Modifier.fillMaxWidth().then(interaction)
        .semantics(mergeDescendants = true) { selected = active }
        .drawBehind {
            val progress = reveal.value
            val left = inset.toPx()
            val bottom = size.height - 13.66.dp.toPx()
            if (progress < 1f && option.id != poll.options.last().id) {
                val y = size.height - 1f
                drawLine(textColor.copy(.13f * (1f - progress)), Offset(left - 2.dp.toPx(), y),
                    Offset(size.width - 6.dp.toPx(), y), 1f)
            }
            if (progress > 0f) {
                val width = (size.width - left - 7.67.dp.toPx()).coerceAtLeast(0f)
                val height = 5.dp.toPx()
                val fill = maxOf(height * progress, width * (percentage.value / 100f)).coerceAtMost(width)
                val rounding = CornerRadius(2.dp.toPx())
                val y = bottom + 6.dp.toPx()
                val alpha = (progress / .3f).coerceAtMost(1f)
                val trail = (fill - rounding.x).coerceAtLeast(0f)
                drawRoundRect(textColor.copy(alpha * 16f / 255), Offset(left + trail, y), Size(width - trail, height), rounding)
                drawRoundRect(accent.copy(alpha), Offset(left, y), Size(fill, height), rounding)
            }
        }) {
        Row(Modifier.fillMaxWidth().padding(top = 13.dp, bottom = 13.66.dp, end = 10.dp)) {
            if (show) {
                val number by remember(percentage) { derivedStateOf { ceil(percentage.value).toInt() } }
                Text("$number%", Modifier.width(inset).padding(end = 7.dp)
                    .wrapContentWidth(Alignment.End, unbounded = true).alignByBaseline(), color = textColor,
                    fontWeight = FontWeight.Medium, fontSize = 13.sp, lineHeight = 16.sp, letterSpacing = 0.sp)
            } else {
                Box(Modifier.width(inset).height(18.dp), contentAlignment = Alignment.CenterStart) {
                    val shape = if (poll.multiple) RoundedCornerShape(5.dp) else CircleShape
                    val border = if (chosen) color else textColor.copy(.38f)
                    Box(Modifier.padding(start = 2.5.dp).size(17.dp).border(1.5.dp, border, shape),
                        contentAlignment = Alignment.Center) {
                        if (chosen) Icon(Icons.Outlined.Check, null, Modifier.fillMaxSize()
                            .background(color, shape).padding(2.dp), tint = if (color.luminance() > .5f) Color.Black else Color.White)
                    }
                }
            }
            Text(option.text, Modifier.weight(1f).alignByBaseline(), fontSize = 15.sp, lineHeight = 18.sp,
                letterSpacing = 0.sp, color = textColor)
            if (show && !poll.anonymous) Text(poll.count(option.id).toString(),
                Modifier.padding(start = 6.dp).alignByBaseline(), fontSize = 11.sp,
                lineHeight = 13.sp, fontWeight = FontWeight.Medium, letterSpacing = 0.sp, color = textColor)
        }
        if (show && (checked || poll.quiz && correct)) {
            val symbol = if (poll.quiz && !correct) artworkPainter(R.drawable.poll_wrong, Icons.Outlined.Close)
                else artworkPainter(R.drawable.poll_right, Icons.Outlined.Check)
            val shape = if (poll.multiple) RoundedCornerShape(4.5.dp) else CircleShape
            Icon(symbol, null, Modifier.align(Alignment.BottomStart).padding(start = inset - 23.dp)
                .offset(y = 1.84.dp).size(14.dp).background(accent, shape),
                tint = if (accent.luminance() < .35f) Color.White else Color(0xFF342331))
        }
    }
}

@Composable
private fun PollFooter(stamp: ChatMessage?, modifier: Modifier, content: @Composable RowScope.() -> Unit) {
    Layout(content = {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center, content = content)
        Box { if (stamp != null) MessageTime(stamp) }
    }, modifier = Modifier.fillMaxWidth().then(modifier)) { children, constraints ->
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val button = children[0].measure(loose)
        val time = children[1].measure(loose)
        val left = (constraints.maxWidth - button.width) / 2
        val separate = time.width > 0 && time.width + 20.dp.roundToPx() >= left
        val height = maxOf(38.33.dp.roundToPx(), button.height + 12.dp.roundToPx())
        val total = height + if (separate) maxOf(18.dp.roundToPx(), time.height) else 0
        layout(constraints.maxWidth, total) {
            button.placeRelative(left, (height - button.height) / 2 + 3.dp.roundToPx())
            time.placeRelative(constraints.maxWidth - time.width, total - time.height + 1.33.dp.roundToPx())
        }
    }
}

@Composable
internal fun PollBubble(c: ChatController, content: WebxdcContent, textColor: Color, message: ChatMessage, showStamp: Boolean) {
    val id = content.key.messageId
    val poll = content.poll ?: return
    val voter = content.voter
    val show = poll.results(voter)
    val mine = poll.votes[voter].orEmpty()
    val waiting = id in c.voting
    var explanation by remember { mutableStateOf(false) }
    var results by remember { mutableStateOf(false) }
    var chosen by remember(content.key, show) { mutableStateOf(emptySet<String>()) }
    val color = messageAction
    val subtle = textColor.copy(.68f)
    val kind = when {
        poll.closed -> R.string.d_final_results
        poll.quiz -> R.string.d_quiz
        poll.multiple -> if (poll.anonymous) R.string.d_anonymous_poll_multiple else R.string.d_public_poll_multiple
        else -> if (poll.anonymous) R.string.d_anonymous_poll else R.string.d_public_poll
    }
    val count = if (poll.quiz) when (poll.total) {
        0 -> s(R.string.d_no_answers)
        1 -> s(R.string.d_1_answer)
        else -> s(R.string.d_count_answers, poll.total)
    } else when (poll.total) {
        0 -> s(R.string.d_no_votes)
        1 -> s(R.string.d_1_vote)
        else -> s(R.string.d_count_votes, poll.total)
    }
    val canVote = !waiting && c.selected.isEmpty() && c.canReact
    val menu = { c.focused = message }
    val publicResults = show && !poll.anonymous && poll.total > 0
    val submit = poll.multiple && !show
    Column(Modifier.width((viewportSize().width - 84.5.dp).coerceIn(170.dp, 495.dp)).padding(top = 5.67.dp)) {
        Text(poll.question, color = textColor, fontSize = 16.sp, lineHeight = 19.sp,
            fontWeight = FontWeight.Medium, letterSpacing = 0.sp)
        Row(Modifier.fillMaxWidth().padding(top = 5.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(s(kind), Modifier.weight(1f), fontSize = 12.sp, lineHeight = 14.sp, letterSpacing = 0.sp, color = subtle)
            if (show && poll.quiz && poll.explanation.isNotBlank()) Tool(Icons.Outlined.Lightbulb, R.string.d_show_explanation,
                Modifier.size(36.dp), color) { explanation = true }
        }
        Spacer(Modifier.height(4.dp))
        for (option in poll.options) key(option.id) {
            PollAnswer(option, poll, show, option.id in chosen, option.id in mine, textColor, color,
                canVote, c.store.power.reduceMotion, menu) {
                if (poll.multiple) chosen = if (option.id in chosen) chosen - option.id else chosen + option.id
                else c.poll(id, "vote", listOf(option.id))
            }
        }
        val footer = when {
            submit || publicResults -> Modifier.pollTap(
                role = Role.Button, enabled = !c.preview && (publicResults || chosen.isNotEmpty() && canVote),
                ink = textColor, onHold = menu,
                onClick = {
                    if (publicResults) results = true else c.poll(id, "vote", chosen.toList())
                }
            ).semantics { stateDescription = count }
            else -> Modifier
        }
        Box {
            PollFooter(message.takeIf { showStamp }, footer) {
                val label = when {
                    submit -> s(R.string.d_vote)
                    publicResults -> s(R.string.d_view_results)
                    else -> count
                }
                val tint = when {
                    submit && (chosen.isEmpty() || waiting) -> color.copy(.5f)
                    submit || publicResults -> color
                    else -> subtle
                }
                Text(label, color = tint, fontSize = 13.sp, lineHeight = 16.sp,
                    fontWeight = FontWeight.Medium, letterSpacing = 0.sp)
                if (publicResults) Text(" (${poll.total})", color = tint, fontSize = 13.sp, lineHeight = 16.sp,
                    fontWeight = FontWeight.Medium, letterSpacing = 0.sp)
            }
            if (waiting) LinearProgressIndicator(Modifier.fillMaxWidth().height(2.dp))
        }
    }
    if (explanation) AlertDialog(onDismissRequest = { explanation = false },
        title = { Text(s(R.string.d_explanation)) }, text = { Text(poll.explanation) },
        confirmButton = { TextButton({ explanation = false }) { Text(s(R.string.d_ok)) } })
    if (results) Sheet({ results = false }) {
        Row(Modifier.padding(start = 18.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(s(R.string.d_poll_results), Modifier.weight(1f), fontSize = 20.sp, fontWeight = FontWeight.SemiBold, color = ink)
            TextButton({ results = false }) { Text(s(R.string.d_done)) }
        }
        LazyColumn(Modifier.fillMaxWidth().heightIn(max = 510.dp)) {
            item { Text(poll.question, Modifier.padding(18.dp), fontSize = 18.sp, color = ink) }
            for (option in poll.options) {
                val people = poll.voters(option.id)
                item(key = option.id) {
                    Row(Modifier.fillMaxWidth().background(colors.surfaceVariant).padding(horizontal = 18.dp, vertical = 9.dp)) {
                        Text(option.text, Modifier.weight(1f), color = secondary, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                        Text("${poll.percentage(option.id)}%", color = accent)
                    }
                    if (people.isEmpty()) Hint(s(R.string.d_no_votes_yet))
                }
                items(people, key = { "${option.id.length}:${option.id}_${it.first}" }) { (_, name) ->
                    Row(Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Avatar(name, null, null, 36.dp)
                        Text(name, fontSize = 17.sp, color = ink)
                    }
                }
            }
        }
    }
}
