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
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.automirrored.outlined.Notes
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import coil3.compose.AsyncImage
import dev.ondori.digues.media.safeName

@Composable
internal fun ShareSheet(share: InboundShare, close: () -> Unit) {
    val invite = share.invite
    val dismiss = { if (!share.sending) close() }
    LaunchedEffect(share.completed) {
        if (share.completed) { delay(700); close() }
    }
    Sheet(dismiss) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            Tool(Icons.Outlined.Close, R.string.d_cancel, onClick = dismiss)
            Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                ProfileChooser(share.store.profiles, share.account, !share.loading && !share.locked, share::choose)
            }
            Spacer(Modifier.size(48.dp))
        }
        when {
            share.loading || share.sending || share.completed -> Column(Modifier.fillMaxWidth().height(222.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                if (share.completed) Icon(Icons.Outlined.CheckCircle, null, Modifier.size(50.dp), tint = accent)
                else CircularProgressIndicator(Modifier.size(34.dp), color = accent)
                if (!share.loading) Text(s(if (share.completed) R.string.d_sent else R.string.d_sending),
                    Modifier.padding(top = 12.dp), fontSize = 16.sp, fontWeight = FontWeight.Medium)
            }
            share.failure != null -> Column(Modifier.fillMaxWidth().padding(20.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp)) {
                Text(s(share.failure ?: R.string.d_couldn_t_send), color = ink, fontSize = 16.sp, textAlign = TextAlign.Center)
                Primary(s(R.string.d_retry)) {
                    if (share.loadFailed) share.load() else share.send()
                }
            }
            invite != null -> Column(Modifier.fillMaxWidth().padding(24.dp), verticalArrangement = Arrangement.spacedBy(24.dp),
                horizontalAlignment = Alignment.CenterHorizontally) {
                val kind = invite.result.kind
                Text(s(when (kind) {
                    "askVerifyContact" -> R.string.d_chat_with_arg
                    "askVerifyGroup" -> R.string.d_join_the_group_arg
                    else -> R.string.d_join_the_channel_arg
                }, invite.name), fontSize = 21.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                Primary(s(if (kind == "askVerifyContact") R.string.d_start_chat else R.string.d_join), onClick = share::send)
            }
            else -> ShareTargets(share)
        }
    }
}

@Composable
private fun ColumnScope.ShareTargets(share: InboundShare) {
    val account = share.account
    var round by remember { mutableIntStateOf(0) }
    var chats by remember(account) { mutableStateOf<List<ChatListItem>?>(null) }
    var failed by remember(account, share.query, round) { mutableStateOf(false) }
    val query = share.query
    LaunchedEffect(account, query, round) {
        if (query.isNotBlank()) delay(150)
        val rows = optional { share.store.client.shareDestinations(account, query) }
        ensureActive()
        if (share.query == query && share.account == account) {
            if (rows == null) failed = true else chats = rows
        }
    }
    if (share.files.isNotEmpty() || share.text.isNotEmpty()) Row(Modifier.padding(horizontal = 20.dp, vertical = 4.dp)
        .fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        val first = share.files.firstOrNull()
        if (first?.mime?.startsWith("image/") == true)
            AsyncImage(first.file, null, Modifier.size(40.dp).clip(RoundedCornerShape(6.dp)),
                contentScale = androidx.compose.ui.layout.ContentScale.Crop)
        else Icon(if (first != null) Icons.Outlined.AttachFile else Icons.AutoMirrored.Outlined.Notes, null, tint = secondary,
            modifier = Modifier.size(21.dp))
        val caption = remember(share.files, share.text) {
            (share.files.map { safeName(it.name) } + share.text).joinToString(" · ").take(512)
        }
        Text(caption, Modifier.weight(1f), maxLines = 2, overflow = TextOverflow.Ellipsis, color = secondary, fontSize = 14.sp)
    }
    SearchInput(query, { share.query = it })
    val rows = chats
    when {
        failed -> ActionRow(s(R.string.d_retry), Icons.Outlined.Refresh, s(R.string.d_couldn_t_load_items)) { round++ }
        rows == null -> Box(Modifier.height(206.dp).fillMaxWidth()) { Busy() }
        rows.isEmpty() -> Hint(s(R.string.d_no_results))
        else -> LazyVerticalGrid(GridCells.Fixed(4), Modifier.fillMaxWidth().weight(1f, fill = false).heightIn(max = 412.dp),
            contentPadding = PaddingValues(horizontal = 8.dp, vertical = 5.dp)) {
            items(rows, key = { "$account/${it.id}" }) { chat ->
                val key = ChatKey(account, chat.id)
                val checked = key in share.selected
                val scale by animateFloatAsState(if (checked) .88f else 1f, tween(180, easing = EaseOut), label = "avatar")
                Column(Modifier.heightIn(min = 103.dp).clip(RoundedCornerShape(12.dp))
                    .clickable { share.toggle(key) }.semantics { selected = checked }
                    .padding(start = 6.dp, end = 6.dp, top = 7.dp, bottom = 5.dp),
                    horizontalAlignment = Alignment.CenterHorizontally) {
                    Box(Modifier.size(56.dp)) {
                        if (checked) Box(Modifier.matchParentSize().border(2.dp, accent, CircleShape))
                        Avatar(chat.name, chat.color, chat.avatarPath, 56.dp,
                            Modifier.scale(scale), icon = if (chat.isSelfTalk) Icons.Outlined.Bookmark else null)
                        if (checked) Box(Modifier.align(Alignment.BottomEnd).offset(3.dp, 3.dp).size(24.dp)
                            .background(colors.surface, CircleShape).padding(2.dp).background(accent, CircleShape),
                            contentAlignment = Alignment.Center) {
                            Icon(Icons.Outlined.Check, null, Modifier.size(15.dp), tint = Color.White)
                        }
                    }
                    Text(chat.name, Modifier.padding(top = 3.dp), fontSize = 12.sp, lineHeight = 15.sp, maxLines = 2,
                        overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center, color = ink)
                }
            }
        }
    }
    AnimatedVisibility(share.selected.isNotEmpty(), enter = expandVertically() + fadeIn(), exit = shrinkVertically() + fadeOut()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            BasicTextField(share.caption, { share.caption = it }, Modifier.weight(1f).background(colors.surfaceVariant,
                RoundedCornerShape(22.dp)).padding(horizontal = 14.dp, vertical = 11.dp),
                maxLines = 5, textStyle = TextStyle(color = ink, fontSize = 17.sp), cursorBrush = SolidColor(accent),
                decorationBox = { inner ->
                    Box { if (share.caption.isEmpty()) Text(s(R.string.d_add_a_caption), color = secondary, fontSize = 17.sp); inner() }
                })
            Box {
                IconButton(onClick = share::send, modifier = Modifier.size(44.dp).background(accent, CircleShape)) {
                    Icon(Icons.AutoMirrored.Filled.Send, s(R.string.d_send), tint = Color.White, modifier = Modifier.size(23.dp))
                }
                if (share.selected.size > 1) Box(Modifier.align(Alignment.TopEnd).offset(5.dp, (-5).dp)
                    .sizeIn(minWidth = 19.dp, minHeight = 19.dp).background(colors.surface, CircleShape)
                    .border(1.dp, accent, CircleShape), contentAlignment = Alignment.Center) {
                    Text(share.selected.size.toString(), color = accent, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                }
            }
        }
    }
}

@Composable
internal fun ProfileChooser(profiles: List<Profile>, account: Long, enabled: Boolean, select: (Long) -> Unit) {
    val profile = profiles.firstOrNull { it.id == account }
    var menu by remember(account) { mutableStateOf(false) }
    val choose = profiles.size > 1 && enabled
    Box {
        Row(Modifier.clip(CircleShape).clickable(enabled = choose) { menu = true }
            .padding(horizontal = 8.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            if (profile != null) Avatar(profile.name, profile.color, profile.photo, 28.dp)
            Text(profile?.name ?: s(R.string.d_share), Modifier.weight(1f, fill = false), fontSize = 17.sp,
                fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (choose) Icon(Icons.Outlined.ExpandMore, null, Modifier.size(19.dp), tint = secondary)
        }
        DropdownMenu(menu && choose, { menu = false }) {
            for (item in profiles) {
                DropdownMenuItem(text = { Text(item.name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                    leadingIcon = { Avatar(item.name, item.color, item.photo, 32.dp) },
                    trailingIcon = if (item.id == account) ({ Icon(Icons.Outlined.Check, null, tint = accent) }) else null,
                    onClick = { menu = false; if (item.id != account) select(item.id) })
            }
        }
    }
}

