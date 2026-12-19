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
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.lazy.*
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import coil3.compose.AsyncImage
import dev.ondori.digues.media.*
import java.io.File

internal enum class PeerAction {
    Edit, ChangePhoto, Mute, More, Notifications, Timer, Report, Keys, Add,
    Invite, Block, Leave, Clear, Remove, Member
}

@Composable
internal fun PeerInfo(p: PeerController) {
    val anchors = remember(p.account, p.chatId) { MediaAnchors() }
    CompositionLocalProvider(LocalMediaAnchors provides anchors) { PeerContent(p) }
}

@Composable
private fun PeerContent(p: PeerController) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val context = LocalContext.current
    val state = rememberLazyListState()
    val activity = LocalActivity.current
    var action by remember { mutableStateOf<PeerAction?>(null) }
    var selected by remember { mutableStateOf<ContactInfo?>(null) }
    var gallery by remember { mutableStateOf<Gallery?>(null) }
    var expanded by rememberSaveable { mutableStateOf(false) }
    var section by rememberSaveable { mutableStateOf<PeerPane?>(null) }
    LaunchedEffect(p) { p.observe() }
    val info = p.chat
    if (info == null) {
        Column {
            Header(store.dialogs?.byId?.get(p.chatId)?.name.orEmpty(), nav::back)
            if (p.failed) Primary(s(R.string.d_retry), Modifier.padding(16.dp)) { p.reload() } else Busy()
        }
        return
    }
    val peer = p.person
    val subtitle = peerSubtitle(info, peer)
    val panes = p.panes
    val pane = section?.takeIf { it in panes } ?: panes.firstOrNull()
    val collapsedAt = with(LocalDensity.current) { (if (expanded) 260.dp else 118.dp).toPx() }
    val compact by remember(state, collapsedAt) { derivedStateOf {
        state.firstVisibleItemIndex > 0 || state.firstVisibleItemScrollOffset >= collapsedAt
    } }
    val top = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    val header = top + 56.dp
    val canEdit = info.canRename || peer != null && !info.isDeviceChat && !info.isSelfTalk
    val values = remember(peer, p.report) { peer?.let { relayAddresses(it.address, p.report) }.orEmpty() }
    val silent = p.silent
    val muted = when {
        info.isMuted -> s(R.string.d_muted)
        silent -> s(R.string.d_silent)
        else -> s(R.string.d_default)
    }
    fun member(person: ContactInfo) {
        if (person.id == 1L) nav.go(Screen.Settings)
        else {
            selected = person
            action = PeerAction.Member
        }
    }
    BackHandler(expanded) { expanded = false }
    Box(Modifier.fillMaxSize().background(colors.background)) {
        LazyColumn(Modifier.fillMaxSize().behindOverlay(gallery != null).padding(top = header).navigationBarsPadding(), state = state, contentPadding = PaddingValues(bottom = 26.dp)) {
            item("hero") {
                PeerHero(p, info, subtitle, expanded, state,
                    { if (info.profileImage != null) expanded = !expanded else if (info.editGroup) action = PeerAction.ChangePhoto },
                    { action = it })
            }
            item("details") {
                Section {
                    for (address in values) PeerText(address, s(R.string.d_address_d80c9bf9)) { context.copyText(address) }
                    val status = peer?.status ?: p.description
                    if (!status.isNullOrBlank()) {
                        PeerText(status, s(if (peer == null) R.string.d_description_c9046f7a else R.string.d_bio),
                            edit = if (info.editGroup) ({ action = PeerAction.Edit }) else null) {
                            context.copyText(status)
                        }
                    }
                    if (!info.isDeviceChat && !info.isSelfTalk) {
                        ActionRow(s(R.string.d_notifications), if (info.isMuted) Icons.Outlined.NotificationsOff else Icons.Outlined.Notifications,
                            trailing = { PeerValue(muted) }) { action = PeerAction.Notifications }
                    }
                    if (info.canInvite) ActionRow(s(R.string.d_invite_link), Icons.Outlined.QrCode2) { action = PeerAction.Invite }
                    if (!info.isDeviceChat && info.ephemeralTimer != null && info.canSend == true) {
                        ActionRow(s(R.string.d_disappearing_messages), Icons.Outlined.Timer,
                            trailing = { PeerValue(durationLabel(info.ephemeralTimer)) }) { action = PeerAction.Timer }
                    }
                    if (!info.isDeviceChat && !info.isSelfTalk) {
                        ActionRow(s(R.string.d_encryption), Icons.Outlined.Lock, trailing = {
                            PeerValue(s(if (info.isEncrypted) R.string.d_end_to_end else R.string.d_not_encrypted))
                        }) { action = PeerAction.Report }
                        if (peer?.e2eeAvail == true) ActionRow(s(R.string.d_compare_message_keys), Icons.Outlined.Key) {
                            action = PeerAction.Keys
                        }
                    }
                }
            }
            if (panes.isNotEmpty()) {
                stickyHeader("tabs") {
                    PeerTabs(panes, pane) { section = it }
                }
                when (pane) {
                    PeerPane.Members -> {
                        if (info.editGroup) item("add") {
                            ActionRow(s(R.string.d_add_member), Icons.Outlined.PersonAdd) { action = PeerAction.Add }
                        }
                        items(p.members.orEmpty(), key = { "person-"+it.id }) { person ->
                            ContactRow(person) { member(person) }
                        }
                        if (!p.past.isNullOrEmpty()) {
                            item("former") { Hint(s(R.string.d_past_members)) }
                            items(p.past.orEmpty(), key = { "past-"+it.id }) { person ->
                                ContactRow(person) { member(person) }
                            }
                        }
                    }
                    PeerPane.Groups -> items(p.groups.orEmpty(), key = { "group-"+it.id }) { group ->
                        DialogRow(group) { nav.chat(group.id) }
                    }
                    PeerPane.Links -> items(p.links.orEmpty(), key = { "link-${it.message}-${it.offset}" }) { entry ->
                        Row(Modifier.fillMaxWidth().background(colors.surface)
                            .combinedClickable(onClick = { openExternal(store, activity, entry.url) },
                                onLongClick = { context.copyText(entry.url) }).padding(16.dp),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                            Icon(Icons.Outlined.Link, null, tint = secondary)
                            Text(entry.url, Modifier.weight(1f), color = accent, maxLines = 3, overflow = TextOverflow.Ellipsis)
                            Tool(Icons.Outlined.ChatBubbleOutline, R.string.d_show_in_chat) { nav.chat(p.chatId, entry.message) }
                        }
                    }
                    PeerPane.Media -> items(p.media[pane].orEmpty().chunked(3), key = { "media-"+it.first().id }) { group ->
                        Row(Modifier.fillMaxWidth().padding(bottom = 2.dp), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                            for (m in group) Box(Modifier.weight(1f).aspectRatio(1f).background(colors.surfaceVariant)
                                .mediaAnchor(MessageKey(p.account, m.id))
                                .combinedClickable(onClick = {
                                    if (m.transferable) store.download(p.key, m, p::reload)
                                    else gallery = p.gallery(m.id) ?: run { store.error = R.string.d_couldn_t_open_photo; null }
                                }, onLongClick = { nav.chat(p.chatId, m.id) }), contentAlignment = Alignment.Center) {
                                val file = p.files[m.id]
                                if (file != null) {
                                    MediaImage(file, Modifier.fillMaxSize(), max = 400, label = m.preview(), animate = false)
                                    if (file.video) Text("▶ " + DisplayTime.duration(file.durationMs / 1000),
                                        Modifier.align(Alignment.BottomStart).padding(5.dp)
                                            .background(Color.Black.copy(.45f), CircleShape).padding(horizontal = 6.dp),
                                        color = Color.White, fontSize = 12.sp)
                                } else if (m.transferable) DownloadGlyph(m, Color.Black.copy(.44f), Modifier.size(48.dp))
                                else Icon(Icons.Outlined.BrokenImage, s(R.string.d_couldn_t_open_photo), tint = secondary)
                            }
                            repeat(3 - group.size) { Spacer(Modifier.weight(1f)) }
                        }
                    }
                    null -> Unit
                    else -> items(p.media[pane].orEmpty(), key = { "file-"+it.id }) { m ->
                        MediaRow(p, m)
                    }
                }
                if (pane != null && pane in p.more) item("next-" + pane.name) {
                    LaunchedEffect(pane, p.media[pane]?.size) { p.next(pane) }
                    Busy(Modifier.padding(8.dp))
                }
            }
        }
        Row(Modifier.fillMaxWidth().behindOverlay(gallery != null).background(colors.surface).statusBarsPadding().heightIn(min = 56.dp)
            .padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Tool(Icons.AutoMirrored.Outlined.ArrowBack, R.string.d_back) { if (expanded) expanded = false else nav.back() }
            Box(Modifier.weight(1f)) {
                androidx.compose.animation.AnimatedVisibility(compact,
                    enter = fadeIn(tween(160)) + slideInVertically(tween(180, easing = EaseOut)) { it / 2 },
                    exit = fadeOut(tween(100))) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Avatar(info.name, info.color, info.profileImage, 42.dp)
                        Column {
                            Text(info.name, maxLines = 1, overflow = TextOverflow.Ellipsis, color = ink, fontSize = 17.5.sp,
                                fontWeight = FontWeight.SemiBold)
                            if (subtitle != null) Text(subtitle, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                color = secondary, fontSize = 13.sp)
                        }
                    }
                }
            }
            if (canEdit) Tool(Icons.Outlined.Edit, R.string.d_edit) { action = PeerAction.Edit }
            if (compact) Tool(Icons.Outlined.MoreVert, R.string.d_more) { action = PeerAction.More }
        }
        gallery?.let { MediaViewer(it) { gallery = null } }
    }
    PeerSheets(p, info, action, selected) { action = it }
}

@Composable
private fun PeerValue(value: String) {
    Text(value, Modifier.widthIn(max = 130.dp), fontSize = 15.sp, color = accent,
        textAlign = TextAlign.End, maxLines = 2, overflow = TextOverflow.Ellipsis)
}

@Composable
private fun PeerText(value: String, label: String, edit: (() -> Unit)? = null, copy: () -> Unit) {
    var full by remember(value) { mutableStateOf(false) }
    var menu by remember(value) { mutableStateOf(false) }
    Box {
        Column(Modifier.fillMaxWidth().combinedClickable(onClick = { if (value.length > 130) full = !full else copy() },
            onLongClick = { if (edit != null) menu = true else copy() }).padding(horizontal = 18.dp, vertical = 11.dp)) {
            Text(value, fontSize = 16.sp, color = ink, maxLines = if (full) Int.MAX_VALUE else 5, overflow = TextOverflow.Ellipsis)
            Text(label, fontSize = 14.sp, color = secondary, modifier = Modifier.padding(top = 2.dp))
        }
        if (edit != null) DropdownMenu(menu, { menu = false }, shape = RoundedCornerShape(18.dp), containerColor = colors.surface) {
            DropdownMenuItem(text = { Text(s(R.string.d_copy)) }, leadingIcon = { Icon(Icons.Outlined.ContentCopy, null) },
                onClick = { menu = false; copy() })
            DropdownMenuItem(text = { Text(s(R.string.d_edit_description)) }, leadingIcon = { Icon(Icons.Outlined.Edit, null) },
                onClick = { menu = false; edit() })
        }
    }
}

@Composable
private fun PeerHero(p: PeerController, info: ChatInfo, subtitle: String?, expanded: Boolean, scroll: LazyListState,
                     photo: () -> Unit, select: (PeerAction) -> Unit) {
    val nav = LocalNav.current
    val hasPhoto = info.profileImage != null
    val shown = expanded && hasPhoto
    val tint = info.color.removePrefix("#").toLongOrNull(16)?.let { Color((it or 0xff000000).toInt()) } ?: accent
    val size by animateDpAsState(if (shown) 304.dp else 138.dp, tween(280, easing = EaseOut), label = "avatar")
    val textColor by animateColorAsState(if (shown) Color.White else ink, tween(180), label = "name")
    val night = dark
    val shade = lerp(colors.surface, tint, if (night) .18f else .10f)
    val lens = if (shown) Color.Black.copy(.35f) else lerp(colors.surface, accent, if (night) .19f else .12f)
    Box(Modifier.fillMaxWidth().background(Brush.verticalGradient(listOf(colors.surface, shade)))) {
        if (shown) {
            AsyncImage(File(requireNotNull(info.profileImage)), null, Modifier.matchParentSize().blur(14.dp),
                contentScale = ContentScale.Crop)
            Box(Modifier.matchParentSize().background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(.64f)))))
        }
        Column(Modifier.fillMaxWidth().padding(start = 11.dp, end = 11.dp, bottom = 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            val allowPhoto = hasPhoto || info.editGroup
            val avatar = Modifier.graphicsLayer {
                val dy = scroll.firstVisibleItemScrollOffset.toFloat()
                val fraction = (dy / 138.dp.toPx()).coerceIn(0f, 1f)
                scaleX = 1f - .42f * fraction
                scaleY = scaleX
                translationY = dy * .13f
                alpha = 1f - .8f * fraction
            }.clip(if (shown) RoundedCornerShape(24.dp) else CircleShape).clickable(enabled = allowPhoto, onClick = photo)
            if (shown) AsyncImage(File(requireNotNull(info.profileImage)), info.name,
                avatar.size(size), contentScale = ContentScale.Crop)
            else Avatar(info.name, info.color, info.profileImage, size, modifier = avatar)
            Text(info.name, Modifier.padding(top = 10.dp), fontSize = 25.sp, fontWeight = FontWeight.SemiBold,
                color = textColor, textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (subtitle != null) Text(subtitle, Modifier.padding(top = 2.dp), fontSize = 15.sp,
                color = if (shown) Color.White.copy(.91f) else secondary, textAlign = TextAlign.Center)
            Row(Modifier.fillMaxWidth().padding(top = 14.dp).height(IntrinsicSize.Min),
                horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                val color = if (shown) Color.White else accent
                if (info.canCall(p.person)) {
                    PeerButton(Icons.Outlined.Call, R.string.d_call, color, lens) { p.store.calls.place(p.key, info, false) }
                    PeerButton(Icons.Outlined.Videocam, R.string.d_video_0cab1c96, color, lens) {
                        p.store.calls.place(p.key, info, true)
                    }
                }
                if (!info.isDeviceChat && !info.isSelfTalk) {
                    PeerButton(if (info.isMuted || p.silent) Icons.Outlined.NotificationsOff else Icons.Outlined.Notifications,
                        if (info.isMuted) R.string.d_unmute_9d3ad0ba else if (p.silent) R.string.d_silent_5a9b9fc8
                        else R.string.d_mute_a7aa1b97, color, lens) {
                        if (info.isMuted) p.change { mute(p.key, 0) } else select(PeerAction.Mute)
                    }
                }
                PeerButton(Icons.Outlined.Search, R.string.d_search_24193290, color, lens) { nav.searchChat(p.key) }
                PeerButton(Icons.Outlined.MoreHoriz, R.string.d_more_187897ce, color, lens) { select(PeerAction.More) }
            }
        }
    }
}

@Composable
private fun RowScope.PeerButton(icon: ImageVector, label: Int, tint: Color, fill: Color, click: () -> Unit) {
    Column(Modifier.weight(1f).fillMaxHeight().heightIn(min = 60.dp).clip(RoundedCornerShape(16.dp))
        .background(fill).clickable(onClick = click).padding(horizontal = 2.dp, vertical = 6.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterVertically)) {
        Icon(icon, null, Modifier.size(24.dp), tint)
        Text(s(label), fontSize = 13.sp, lineHeight = 15.sp, maxLines = 2, overflow = TextOverflow.Ellipsis,
            color = tint, textAlign = TextAlign.Center, fontWeight = FontWeight.Medium)
    }
}

@Composable
private fun PeerTabs(panes: List<PeerPane>, selection: PeerPane?, changed: (PeerPane) -> Unit) {
    Row(Modifier.fillMaxWidth().background(colors.surface).horizontalScroll(rememberScrollState()).padding(horizontal = 4.dp)) {
        panes.forEach { pane ->
            val selected = pane == selection
            val label = when (pane) {
                PeerPane.Members -> R.string.d_members
                PeerPane.Media -> R.string.d_media
                PeerPane.Files -> R.string.d_files
                PeerPane.Music -> R.string.d_music
                PeerPane.Voice -> R.string.d_voice
                PeerPane.Links -> R.string.d_links
                PeerPane.Apps -> R.string.d_apps
                PeerPane.Groups -> R.string.d_groups
            }
            Box(Modifier.clickable { changed(pane) }.heightIn(min = 46.dp).padding(horizontal = 14.dp)
                .width(IntrinsicSize.Max), contentAlignment = Alignment.Center) {
                Text(s(label), color = if (selected) accent else secondary, fontSize = 15.sp, fontWeight = FontWeight.Medium,
                    modifier = Modifier.padding(vertical = 11.dp))
                if (selected) Box(Modifier.fillMaxWidth().height(3.dp).align(Alignment.BottomCenter)
                    .background(accent, RoundedCornerShape(topStart = 3.dp, topEnd = 3.dp)))
            }
        }
    }
}

@Composable
private fun MediaRow(p: PeerController, message: ChatMessage) {
    val nav = LocalNav.current
    val context = LocalContext.current
    val icon = when (message.viewType) {
        "Audio" -> Icons.Outlined.MusicNote
        "Voice" -> Icons.Outlined.Mic
        "Webxdc" -> Icons.Outlined.Widgets
        else -> Icons.Outlined.Description
    }
    val label = if (message.viewType == "Voice") s(R.string.d_voice_message) else message.preview()
    val size = android.text.format.Formatter.formatShortFileSize(context, message.fileBytes)
    val date = DisplayTime.day(message.timestamp, appLocale())
    Row(Modifier.fillMaxWidth().background(colors.surface)
        .clickable { nav.chat(p.chatId, message.id) }.heightIn(min = 66.dp).padding(horizontal = 14.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(icon, null, Modifier.size(44.dp).background(accent, CircleShape).padding(10.dp), tint = Color.White)
        Column(Modifier.weight(1f)) {
            Text(label, color = ink, fontWeight = FontWeight.Medium, fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text("$size · $date", fontSize = 14.sp, color = secondary, maxLines = 1)
        }
        if (message.transferable) {
            IconButton(onClick = { p.store.download(p.key, message, p::reload) }, enabled = message.canDownload) {
                DownloadGlyph(message, accent, Modifier.size(40.dp))
            }
        } else if (message.file != null) Tool(Icons.Outlined.Share, R.string.d_share) {
            p.store.action {
                val item = GalleryItem(message, requireNotNull(MediaCache.describe(p.account, message)))
                p.store.offerFile(item)
            }
        }
    }
}
