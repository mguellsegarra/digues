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
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.layout.LookaheadScope
import androidx.compose.ui.semantics.*
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.unit.Dp

@Composable
internal fun ContactRow(
    person: ContactInfo, query: String = "", selected: Boolean? = null,
    onHold: (() -> Unit)? = null, enabled: Boolean = true, status: Boolean = false, click: (() -> Unit)? = null
) {
    val divider = colors.outlineVariant
    val behavior = if (click == null) Modifier else Modifier.combinedClickable(
        enabled = enabled, onClick = click, onLongClick = onHold, role = if (selected == null) null else Role.Checkbox
    ).semantics { if (selected != null) toggleableState = ToggleableState(selected) }
    Row(Modifier.fillMaxWidth().then(behavior).drawWithContent {
        drawContent()
        drawLine(divider, Offset(72.dp.toPx(), size.height - .5f), Offset(size.width, size.height - .5f), 1f)
    }.heightIn(min = 58.dp).padding(start = 13.dp, end = 16.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(46.dp)) {
            Avatar(person.displayName, person.color, person.profileImage, 46.dp, modifier = Modifier.clearAndSetSemantics { })
            if (selected != null) DialogCheck(selected, Modifier.offset(27.dp, 27.dp))
        }
        Column(Modifier.weight(1f).padding(start = 13.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(matchText(person.displayName, query), fontSize = 16.sp, lineHeight = 20.sp,
                fontWeight = FontWeight.Medium, color = ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
            val detail = if (status && (query.isBlank() || !person.address.contains(query, true)))
                contactSubtitle(person, list = true) else person.address
            if (detail.isNotBlank()) Text(matchText(detail, query), color = secondary,
                fontSize = 14.sp, lineHeight = 18.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
internal fun MemberPicker(
    available: List<ContactInfo>?, chosen: List<ContactInfo>, choose: (List<ContactInfo>) -> Unit, modifier: Modifier,
    enabled: Boolean = true, invite: (() -> Unit)? = null
) {
    var query by remember { mutableStateOf("") }
    var deleting by remember { mutableStateOf<Long?>(null) }
    val users = remember(query, available) {
        available?.filter { it.isKeyContact && !it.isBlocked &&
            (it.displayName.contains(query, true) || it.address.contains(query, true)) }
    }
    val selected = remember(chosen) { chosen.mapTo(mutableSetOf()) { it.id } }
    fun toggle(person: ContactInfo) {
        if (!enabled) return
        deleting = null
        query = ""
        choose(if (person.id in selected) chosen.filterNot { it.id == person.id } else chosen + person)
    }
    Column(modifier) {
        SearchInput(query, { deleting = null; query = it })
        MemberChips(chosen, deleting, enabled) { person ->
            if (deleting == person.id) toggle(person) else deleting = person.id
        }
        LazyColumn(Modifier.fillMaxWidth().weight(1f, fill = false), contentPadding = PaddingValues(bottom = 78.dp)) {
            if (invite != null && query.isBlank()) item {
                ActionRow(s(R.string.d_invite_by_link), Icons.Outlined.Link, onClick = invite.takeIf { enabled })
            }
            if (users == null) item { Busy(Modifier.height(88.dp)) }
            else if (users.isEmpty()) item {
                EmptyLabel(s(if (query.isBlank()) R.string.d_no_contacts_yet_share_your_invite_qr_or_add_a_contact_by_link
                    else R.string.d_no_results), Modifier.heightIn(min = 108.dp))
            }
            else items(users, key = { it.id }) { person ->
                ContactRow(person, query, person.id in selected, enabled = enabled) { toggle(person) }
            }
        }
    }
}

@OptIn(ExperimentalSharedTransitionApi::class)
@Composable
private fun MemberChips(people: List<ContactInfo>, deleting: Long?, enabled: Boolean, click: (ContactInfo) -> Unit) {
    val window = viewportSize()
    val portrait = window.height > window.width || window.width >= 600.dp
    val limit = if (window.width >= 600.dp) 530.dp else minOf(window.width, window.height)
    val maxNameWidth = maxOf(48.dp, (limit - (32 + 18 + 57 * 2).dp) / 2)
    val scrolling = rememberScrollState()
    val motion = !LocalStore.current.power.reduceMotion
    val retained = remember { mutableStateListOf<ContactInfo>() }
    val duration = if (motion) 150 else 0
    LaunchedEffect(people) {
        val added = people.filterNot { p -> retained.any { it.id == p.id } }
        if (added.isNotEmpty()) {
            retained.addAll(added)
            withFrameNanos { }
            scrolling.animateScrollTo(scrolling.maxValue, tween(duration))
        }
    }
    val active = remember(people) { people.mapTo(mutableSetOf()) { it.id } }
    Box(Modifier.animateContentSize(tween(duration, easing = EaseBoth))) {
        if (retained.isNotEmpty()) LookaheadScope {
            FlowRow(Modifier.fillMaxWidth().heightIn(max = if (portrait) 144.dp else 56.dp)
                .verticalScroll(scrolling).padding(horizontal = 13.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(9.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for (person in retained) key(person.id) {
                    val present = person.id in active
                    val scale = remember { Animatable(if (motion) 0f else 1f) }
                    LaunchedEffect(present) {
                        scale.animateTo(if (present) 1f else 0f, tween(duration, easing = ViewerEase))
                        if (!present) retained.remove(person)
                    }
                    val moving = Modifier.animateBounds(this@LookaheadScope,
                        boundsTransform = { _, _ -> tween(duration, easing = ViewerEase) })
                    MemberChip(person, deleting == person.id, maxNameWidth, enabled && present,
                        moving.graphicsLayer {
                            scaleX = .01f + .99f * scale.value
                            scaleY = scaleX
                            alpha = scale.value
                        }) { click(person) }
                }
            }
        }
    }
}

@Composable
private fun MemberChip(
    person: ContactInfo, deleting: Boolean, maxNameWidth: Dp, enabled: Boolean,
    modifier: Modifier, click: () -> Unit
) {
    val progress by animateFloatAsState(if (deleting) 1f else 0f,
        if (LocalStore.current.power.reduceMotion) snap() else tween(120, easing = LinearEasing), label = "remove contact")
    val color = person.color.removePrefix("#").toLongOrNull(16)?.let { Color((it or 0xff000000).toInt()) } ?: accent
    val label = if (deleting) s(R.string.d_remove) else s(R.string.d_remove_arg, person.displayName)
    Row(modifier.clip(CircleShape).background(lerp(ink.copy(.05f), color, progress)).heightIn(min = 32.dp)
        .clickable(enabled, onClickLabel = label, onClick = click), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(32.dp), contentAlignment = Alignment.Center) {
            if (progress < 1f) Avatar(person.displayName, person.color, person.profileImage, 32.dp,
                modifier = Modifier.clearAndSetSemantics { })
            if (progress > 0f) Icon(Icons.Outlined.Close, null,
                Modifier.fillMaxSize().graphicsLayer { alpha = progress; rotationZ = 45f * (1f - progress) }
                    .background(color, CircleShape).padding(8.dp), tint = Color.White)
        }
        Text(person.displayName.substringBefore(' '), Modifier.padding(start = 9.dp, end = 16.dp).widthIn(max = maxNameWidth),
            color = lerp(ink, Color.White, progress), fontSize = 14.sp, lineHeight = 18.sp,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
