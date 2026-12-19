// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */

package dev.ondori.digues.ui

import androidx.compose.animation.*
import androidx.compose.animation.core.tween
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Reply
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.ChatController
import dev.ondori.digues.R
import dev.ondori.digues.core.ChatMessage
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull

@Composable
internal fun ReplyPanel(c: ChatController, reference: ChatMessage?, editing: Boolean, focus: () -> Unit) {
    val animate = !c.store.power.reduceMotion
    val insets = WindowInsets.ime
    val density = LocalDensity.current
    val focusNow by rememberUpdatedState(focus)
    var visible by remember(c) { mutableStateOf(reference != null) }
    var previous by remember(c) { mutableStateOf(reference) }
    var wasEditing by remember(c) { mutableStateOf(editing) }
    LaunchedEffect(c, reference?.id, editing) {
        if (reference == null) {
            visible = false
        } else {
            focusNow()
            if (animate && !visible && insets.getBottom(density) == 0) {
                // A hardware keyboard never produces a positive inset.
                withTimeoutOrNull(200) { snapshotFlow { insets.getBottom(density) }.first { it > 0 } }
            }
            previous = reference
            wasEditing = editing
            visible = true
        }
    }
    AnimatedVisibility(visible, enter = if (animate) expandVertically(
        tween(250, easing = MessageEase), expandFrom = Alignment.Top
    ) else EnterTransition.None, exit = if (animate) shrinkVertically(
        tween(250, easing = MessageEase), shrinkTowards = Alignment.Top
    ) else ExitTransition.None) {
        val message = reference ?: previous ?: return@AnimatedVisibility
        val nav = LocalNav.current
        val edit = if (reference != null) editing else wasEditing
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.weight(1f).clickable(enabled = visible) { nav.followQuote(c, message.id, message.chatId) },
                verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(52.dp, 46.dp), contentAlignment = Alignment.Center) {
                    Icon(if (edit) Icons.Outlined.Edit else Icons.AutoMirrored.Outlined.Reply,
                        null, Modifier.size(24.dp), tint = accent)
                }
                ReplyPhoto(c, message)
                Column(Modifier.weight(1f).padding(vertical = 6.dp)) {
                    Text(if (edit) s(R.string.d_edit_message) else s(R.string.d_reply_to_arg, message.senderName),
                        fontSize = 14.sp, lineHeight = 18.sp, letterSpacing = 0.sp, fontWeight = FontWeight.Bold,
                        color = accent, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(message.preview(c.bodies[message.id]), fontSize = 14.sp, lineHeight = 18.sp, letterSpacing = 0.sp, color = ink,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
            PanelButton(Icons.Outlined.Close, if (edit) R.string.d_cancel_editing else R.string.d_cancel_reply,
                Modifier.size(52.dp, 46.dp), secondary, enabled = visible) {
                if (edit) c.cancelEdit() else c.quote(null)
            }
        }
    }
}
