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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import dev.ondori.digues.R
import android.graphics.Bitmap
import androidx.compose.animation.core.Easing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import dev.ondori.digues.media.ContactCard
import kotlin.math.floor

private val ContactUp = Easing { t -> val x = t - 1f; x * x * (3f * x + 2f) + 1f }

@Composable
internal fun ContactBubble(c: ChatController, m: ChatMessage, card: ContactCard, radius: Float) {
    val first = card.entries.first()
    val nav = LocalNav.current
    val enabled = card.multiple || card.firstStatus != CardIdentity.Blocked && card.firstStatus != CardIdentity.Own
    val active = enabled && c.selected.isEmpty() && !c.preview
    var details by remember(card.message, card.file) { mutableStateOf(false) }
    val profileLabel = s(if (card.multiple) R.string.d_contacts else R.string.d_profile)
    val actionLabel = s(if (card.multiple) R.string.d_contacts else R.string.d_open_chat)
    val tint = messageAction
    val corner = floor(radius / 3).dp
    val source = remember(card.message) { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    val progress = animateFloatAsState(if (pressed && !c.store.power.reduceMotion) 1f else 0f,
        if (pressed) tween(120, easing = DefaultEase) else tween(700, easing = ContactUp), label = "card")
    fun open(profile: Boolean) {
        if (card.multiple) details = true else nav.openCard(c, card, profile)
    }

    Column(Modifier.width(242.dp).graphicsLayer {
        scaleX = 1f - .0125f * progress.value
        scaleY = scaleX
    }.clip(RoundedCornerShape(corner)).background(tint.copy(.09f)).drawBehind {
        drawRect(tint, size = Size(3.dp.toPx(), size.height))
    }.padding(start = 3.dp)) {
        Row(Modifier.fillMaxWidth().then(if (!active) Modifier else Modifier.combinedClickable(
            interactionSource = source, indication = LocalIndication.current,
            onClickLabel = profileLabel, onLongClick = { c.focused = m }, onClick = { open(true) }
        )).padding(start = 10.dp, end = 7.dp, top = 9.dp, bottom = 9.dp),
            verticalAlignment = Alignment.CenterVertically) {
            ContactImage(first, card.photo)
            val sub = when {
                card.multiple -> s(R.string.d_count_more, card.entries.size - 1)
                card.firstStatus == CardIdentity.Blocked -> s(R.string.d_blocked_contact)
                else -> first.subtitle
            }
            Column(Modifier.weight(1f).padding(start = 9.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(first.name, fontSize = 15.sp, lineHeight = 19.sp, color = tint, fontWeight = FontWeight.SemiBold,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (sub != null) Text(sub, fontSize = 13.sp, lineHeight = 17.sp, maxLines = 1,
                    overflow = TextOverflow.MiddleEllipsis)
            }
        }
        if (enabled) {
            HorizontalDivider(Modifier.padding(horizontal = 7.dp), thickness = .66.dp, color = tint.copy(.18f))
            Box(Modifier.fillMaxWidth().heightIn(min = 36.dp).then(if (!active) Modifier else Modifier.combinedClickable(
                interactionSource = source, indication = LocalIndication.current,
                onClickLabel = actionLabel, onLongClick = { c.focused = m }, onClick = { open(false) }
            )).padding(horizontal = 7.dp, vertical = 6.dp), contentAlignment = Alignment.Center) {
                val label = if (card.multiple) s(R.string.d_view_contacts_count, card.entries.size) else s(R.string.d_message)
                Text(label, color = tint, fontWeight = FontWeight.Medium, fontSize = 14.sp, lineHeight = 18.sp)
            }
        }
    }

    if (details) CardContacts(c, card) { details = false }
}

@Composable
internal fun ContactImage(entry: VCard, bitmap: Bitmap?) {
    if (bitmap == null) Avatar(entry.name, entry.color, null, 44.dp)
    else Image(remember(bitmap) { bitmap.asImageBitmap() }, null, Modifier.size(44.dp).clip(CircleShape),
        contentScale = ContentScale.Crop)
}
