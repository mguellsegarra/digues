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
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import kotlinx.coroutines.flow.drop
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.lazy.layout.LazyLayoutCacheWindow
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.graphicsLayer
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import java.time.LocalDate

@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun rememberChatListState(): LazyListState {
    val window = remember { LazyLayoutCacheWindow(aheadFraction = .6f, behindFraction = .3f) }
    return rememberLazyListState(cacheWindow = window)
}

@Composable
internal fun Conversation(c: ChatController, current: Boolean) {
    val style = c.store.options.resolve(dark, c.key)
    val tint = style.accent?.let(::Color) ?: accent
    val anchors = remember(c.key) { MediaAnchors() }
    AccentTheme(colors, tint) {
        CompositionLocalProvider(LocalMediaAnchors provides anchors) { ConversationContent(c, style, current) }
    }
}

@Composable
private fun ConversationContent(c: ChatController, style: Appearance, current: Boolean) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val state = rememberChatListState()
    val scope = rememberCoroutineScope()
    val reader = rememberReader()
    val audio = rememberAudioQueue(c, reader)
    val selectable = c.selected.isNotEmpty()
    val selection = selectionOffset(selectable)
    val search = rememberChatSearch(c)
    val results = search?.hasList == true && !selectable
    val menu = c.focused != null
    PreloadLinks(c)
    val sheet = c.attaching
    val full = sheet?.camera == true || sheet?.preview != null || c.locations.focus != null
    val covered = full || menu || sheet != null || c.viewing != null || c.contact != null || c.forwarding.isNotEmpty()
        || c.details != null || c.deleting.isNotEmpty() || c.confirmPoll != null || c.inspectingSticker != null
    val apps = LocalMiniApps.current
    val dock = apps.tabs.isNotEmpty()
    val backdrop = rememberChatBackdrop(c, style, current && apps.active == null && !full)
    OpenChatApp(c, current)
    val shown = current && !covered && !results && search?.pickSender != true && search?.calendar == null && apps.active == null && store.calls.current?.minimized != false
    DisposableEffect(c, shown) {
        c.showing = shown
        onDispose { c.showing = false }
    }
    DisposableEffect(c) { onDispose { c.save() } }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { c.save() }
    val arrivals = remember(c, state) { MessageArrival(c, state) }
    val entering = arrivals.current
    LaunchedEffect(c) { c.observe(arrivals::receive) }
    LaunchedEffect(entering) { if (entering != null) arrivals.run(entering) }
    LaunchedEffect(c) {
        snapshotFlow { Triple(store.foreground, store.filters, store.options.cleanReceived) }
            .drop(1).collect { (active) -> if (active) c.reload() }
    }
    var highlight by remember { mutableStateOf<Long?>(null) }
    LaunchedEffect(c.jump, c.rows) {
        val wanted = c.jump ?: return@LaunchedEffect
        val index = c.rows.indexOfFirst { row -> row.messages.any { it.id == wanted } }
        if (index >= 0) {
            state.scrollToItem(index, -state.layoutInfo.viewportSize.height / 3)
            highlight = wanted
            c.jump = null
        }
    }
    LaunchedEffect(highlight) { if (highlight != null) { delay(1150); highlight = null } }
    BackHandler(selectable || c.searching || c.editing != null || c.reply != null) {
        when {
            selectable -> c.selected = emptySet()
            search?.showList == true -> search.showList = false
            search != null -> search.close()
            c.editing != null -> c.cancelEdit()
            else -> c.quote(null)
        }
    }
    val layer = androidx.compose.ui.graphics.rememberGraphicsLayer()
    val lift = remember(layer, c) { LiftedMessage(layer) }
    val dust = rememberSpoilers(shown && store.foreground, !store.power.reduceMotion)
    CompositionLocalProvider(LocalAudio provides audio, LocalLift provides lift, LocalArrival provides arrivals,
        LocalSpoilers provides dust) {
    Box(Modifier.fillMaxSize()) {
        val blur = if (menu && !store.power.reduceMotion) Modifier.menuBlur(8.dp) else Modifier
        CompositionLocalProvider(LocalAnimateMedia provides shown) {
        ChatScaffold(Modifier.fillMaxSize().trackMessages(lift).behindOverlay(covered, full).then(blur).imePadding(), backdrop::frame, top = {
            when {
                selectable -> SelectionHeader(c)
                search != null -> SearchHeader(search)
                else -> ChatHeader(c, nav)
            }
            if (c.pins.isNotEmpty() && !c.searching && !selectable)
                GlassPanel(Modifier.padding(horizontal = 7.dp, vertical = 2.dp)) { PinBar(c) }
            LocationBar(c)
            if (reader.current != null) ReadingBar(reader) { c.reveal(it) }
            if (audio.message != null) AudioBar(c, audio)
        }, bottom = {
            when {
                selectable -> SelectionActions(c)
                search != null -> SearchControls(c, search)
                else -> when (c.bar) {
                    ChatBar.Device -> Box(Modifier.fillMaxWidth().navigationBarsPadding(), contentAlignment = Alignment.Center) {
                        ServicePill(s(R.string.d_messages_from_digues_about_your_profile), Modifier)
                    }
                    ChatBar.Request -> RequestBar(c)
                    ChatBar.Retry -> GlassPanel(Modifier.fillMaxWidth().navigationBarsPadding().padding(7.dp)) {
                        Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 6.dp),
                            verticalAlignment = Alignment.CenterVertically) {
                            Text(s(R.string.android_draft_unavailable), Modifier.weight(1f), fontSize = 14.sp)
                            TextButton(onClick = { scope.launch { c.restoreDraft() } }) { Text(s(R.string.d_retry)) }
                        }
                    }
                    ChatBar.Composer -> Composer(c)
                    ChatBar.None -> Spacer(Modifier.navigationBarsPadding())
                }
            }
        }) { top, bottom ->
                ChatWallpaper(style, chat = c, backdrop = backdrop)
                when {
                    c.loading && c.rows.isEmpty() -> Busy()
                    c.failed && c.rows.isEmpty() -> Button(c::reload, Modifier.align(Alignment.Center)) { Text(s(R.string.d_retry)) }
                    else -> {
                        val motion = !store.power.reduceMotion
                        LazyColumn(
                            Modifier.fillMaxSize().behindOverlay(results, results), state = state, reverseLayout = true,
                            contentPadding = PaddingValues(top = top + 2.dp, bottom = bottom + if (dock) 65.dp else 5.dp)
                        ) {
                            items(c.rows, key = { it.first.id }, contentType = {
                                if (it.service) "service" else it.first.viewType
                            }) { group ->
                                if (c.later && c.jump == null && group.first.id == c.rows.firstOrNull()?.first?.id)
                                    LaunchedEffect(c.rows.size) { c.newer() }
                                val selected = group.messages.any { it.id in c.selected }
                                val glowing = highlight != null && group.messages.any { it.id == highlight }
                                val bg by animateColorAsState(if (selected || glowing) accent.copy(.23f) else Color.Transparent,
                                    tween(if (glowing) 90 else 290), label = "match")
                                val separate = entering?.source?.key?.messageId == group.last.id &&
                                    (!store.options.largeEmoji || remember(group.last.text) { EmojiText.parse(group.last.text) } == null)
                                val placement = when {
                                    !motion || separate -> Modifier
                                    entering != null -> Modifier.graphicsLayer { translationY = entering.shift() }
                                    else -> Modifier.animateItem(fadeInSpec = tween(150),
                                        placementSpec = tween(MessageDuration, easing = MessageEase), fadeOutSpec = tween(165))
                                }
                                Column(Modifier.fillMaxWidth().then(placement).background(bg)) {
                                    HistorySeparators(group.unread, group.date)
                                    if (group.service) {
                                        ServicePill(group.first.text, Modifier.align(Alignment.CenterHorizontally)
                                            .liftMessage(c.focused?.takeIf { it.id == group.first.id }?.let { c.message(it.id) })
                                            .combinedClickable(onClick = {
                                                val m = group.first
                                                val id = m.appParent
                                                when {
                                                    selectable -> c.toggle(m.id)
                                                    id != null && !c.preview -> c.openingApp = MessageRoute(c.key, m.id, id)
                                                    else -> c.focused = m
                                                }
                                            }, onLongClick = { c.focused = group.first }))
                                    } else MessageRow(c, group, style, if (separate) entering else null, selection)
                                }
                            }
                            if (c.more) item("older") {
                                LaunchedEffect(c.rows.size) { c.older() }
                                Box(Modifier.fillMaxWidth().padding(10.dp), contentAlignment = Alignment.Center) {
                                    CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp)
                                }
                            }
                        }
                        val floating by remember(c, state) {
                            derivedStateOf {
                                if (!state.isScrollInProgress) return@derivedStateOf null
                                val index = state.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: return@derivedStateOf null
                                c.rows.getOrNull(index)?.takeUnless { it.startsDay }?.day
                            }
                        }
                        if (!results) floating?.let { DayPill(it, Modifier.align(Alignment.TopCenter).padding(top = top)) }
                        val scrolled by remember { derivedStateOf { c.later || state.firstVisibleItemIndex > 0 || state.firstVisibleItemScrollOffset > 100 } }
                        androidx.compose.animation.AnimatedVisibility(scrolled && !results, Modifier.align(Alignment.BottomEnd).padding(10.dp)
                            .padding(bottom = bottom + if (dock) 60.dp else 0.dp),
                            enter = slideInVertically(tween(190, easing = EaseOut)) { it } + fadeIn(), exit = fadeOut(tween(140))) {
                            Surface(onClick = { if (c.later) c.latest() else scope.launch { state.animateScrollToItem(0) } },
                                shape = CircleShape, shadowElevation = 2.dp, modifier = Modifier.size(42.dp)) {
                                Icon(Icons.Outlined.KeyboardArrowDown, s(R.string.d_scroll_to_newest_message), Modifier.padding(7.dp), tint = secondary)
                            }
                        }
                    }
                }
                if (search != null && results) {
                    ChatSearchResults(search, Modifier.fillMaxSize().padding(top = top, bottom = bottom))
                }
                if (current && !covered && dock && !results) Box(Modifier.fillMaxSize().padding(top = top, bottom = bottom)) {
                    AppDock(Modifier.fillMaxSize())
                }
        }
        }
        ChatOverlays(c, reader)
        c.contact?.let { MentionSheet(c, it) }
        c.attaching?.let { AttachmentSheet(it) }
        c.locations.focus?.let { ChatMap(c, it) }
        c.viewing?.let { gallery -> MediaViewer(gallery) { c.viewing = null } }
    }
    }
}


@Composable
private fun ChatHeader(c: ChatController, nav: Navigator) {
    val chat = c.info
    val row = c.summary
    val name = chat?.name ?: row?.name.orEmpty()
    val person = c.members?.firstOrNull { it.id > 9 }
    val subtitle = if (chat == null) null else peerSubtitle(chat, person)
    val profile = { nav.peer(c.key) }
    val call = c.store.calls.current == null && chat.canCall(person)
    val self = chat?.isSelfTalk ?: (row?.isSelfTalk == true)
    val system = chat?.isDeviceChat ?: (row?.isDeviceTalk == true)
    GlassHeaderRow(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 6.dp, vertical = 5.dp)) {
        GlassPanel {
            PanelButton(Icons.AutoMirrored.Outlined.ArrowBack, R.string.d_back, Modifier.size(46.dp), onClick = nav::back)
        }
        GlassPanel(Modifier.weight(1f)) {
            Row(Modifier.fillMaxWidth().heightIn(min = 46.dp).clickable(onClick = profile)
                .padding(start = 2.dp, end = 9.dp, top = 2.dp, bottom = 2.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Avatar(name, if (self || system) accentHex else chat?.color ?: row?.color, chat?.profileImage ?: row?.avatarPath, 42.dp,
                    icon = when { system -> Icons.Outlined.Devices; self -> Icons.Outlined.BookmarkBorder; else -> null })
                Column(Modifier.weight(1f)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(name, Modifier.weight(1f, fill = false), maxLines = 1, overflow = TextOverflow.Ellipsis, color = ink,
                            letterSpacing = 0.sp, fontSize = 17.5.sp, lineHeight = 21.sp, fontWeight = FontWeight.Medium)
                        if (system) SystemBadge(Modifier.padding(start = 4.dp))
                    }
                    if (subtitle != null) Text(subtitle, color = secondary, fontSize = 13.sp, lineHeight = 17.sp,
                        letterSpacing = 0.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        GlassPanel {
            Row(Modifier.padding(horizontal = 4.dp)) {
                val slot = Modifier.size(width = 37.5.dp, height = 46.dp)
                if (call) PanelButton(Icons.Outlined.Call, R.string.d_audio_call, slot, iconSize = 22.dp) {
                    c.store.calls.place(c.key, chat, false)
                }
                PanelButton(Icons.Outlined.Search, R.string.d_search_in_chat, slot) { c.searching = true }
            }
        }
    }
}

@Composable
private fun RequestBar(c: ChatController) {
    val nav = LocalNav.current
    val source = remember(c) { nav.current }
    val chat = c.info ?: return
    RequestOptions(chat.name, chat.chatType, nav.requestPending(c.key)) { decision ->
        nav.decideRequest(c.key, decision, source)
    }
}

@Composable
internal fun RequestOptions(name: String, chatType: String, busy: Boolean, decide: (RequestDecision) -> Unit) {
    var pending by remember(name, chatType) { mutableStateOf<RequestDecision?>(null) }
    GlassPanel(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 7.dp, vertical = 9.dp), radius = 30.dp) {
        Column(Modifier.fillMaxWidth().padding(8.dp)) {
            Text(s(R.string.d_arg_wants_to_chat_with_you, name),
                Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp), fontSize = 14.sp,
                fontWeight = FontWeight.Medium, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                maxLines = 3, overflow = TextOverflow.Ellipsis)
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                IconButton(onClick = { pending = RequestDecision.Delete }, enabled = !busy) {
                    Icon(Icons.Outlined.DeleteOutline, s(R.string.d_delete), tint = colors.error)
                }
                if (supportsRequestBlock(chatType)) TextButton(onClick = { pending = RequestDecision.Block },
                    modifier = Modifier.weight(1f).heightIn(min = 44.dp), enabled = !busy, contentPadding = PaddingValues(4.dp)) {
                    Text(s(R.string.d_block), color = colors.error, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                }
                Button(onClick = { decide(RequestDecision.Accept) }, modifier = Modifier.weight(1f).heightIn(min = 44.dp),
                    colors = ButtonDefaults.buttonColors(contentColor = onAccentText), enabled = !busy,
                    contentPadding = PaddingValues(4.dp)) {
                    Text(s(R.string.d_accept), fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
    when (pending) {
        RequestDecision.Block -> Confirm(s(R.string.d_block_arg, name), s(R.string.d_block), { pending = null },
            s(R.string.d_blocked_contacts_can_t_message_or_call_you_and_they_aren_t_notified), danger = true) {
            decide(RequestDecision.Block)
        }
        RequestDecision.Delete -> Confirm(s(R.string.d_delete_chat), s(R.string.d_delete), { pending = null },
            s(R.string.d_delete_this_chat_and_its_messages_from_all_your_devices), danger = true) {
            decide(RequestDecision.Delete)
        }
        RequestDecision.Accept, null -> Unit
    }
}

@Composable
private fun PinBar(c: ChatController) {
    var position by rememberSaveable { mutableIntStateOf(0) }
    val list = c.pins
    val index = position % list.size
    val message = list[index]
    Row(Modifier.fillMaxWidth().clickable { c.reveal(message.id); position = (index + 1) % list.size }
        .padding(start = 16.dp, end = 5.dp), verticalAlignment = Alignment.CenterVertically) {
        SummaryStrip(if (list.size == 1) s(R.string.d_pinned_message) else s(R.string.d_pinned_message_count, list.size - index),
            message.preview(c.bodies[message.id]), Modifier.weight(1f)) { ReplyPhoto(c, message) }
        Tool(Icons.Outlined.PushPin, R.string.d_pinned_messages, tint = secondary) { c.focused = message }
    }
}

@Composable
internal fun ColumnScope.HistorySeparators(unread: Boolean, date: LocalDate?) {
    if (unread) Box(Modifier.padding(vertical = 5.dp).fillMaxWidth()
        .background(colors.surface.copy(.88f)).padding(5.dp), contentAlignment = Alignment.Center) {
        Text(s(R.string.d_unread_messages), color = accent, fontSize = 14.sp, fontWeight = FontWeight.Medium)
    }
    date?.let { DayPill(it, Modifier.align(Alignment.CenterHorizontally)) }
}

@Composable
private fun DayPill(date: LocalDate, modifier: Modifier) {
    val locale = appLocale()
    val today = LocalDate.now()
    ServicePill(when (date) {
        today -> s(R.string.d_today)
        today.minusDays(1) -> s(R.string.d_yesterday)
        else -> remember(date, locale, today) { DisplayTime.day(date, locale, today) }
    }, modifier)
}

@Composable
internal fun ServicePill(text: String, modifier: Modifier) {
    if (text.isBlank()) return
    Text(text, modifier.padding(horizontal = 30.dp, vertical = 5.dp)
        .background(if (dark) colors.surface.copy(.70f) else Color(0xBA344D30), RoundedCornerShape(16.dp))
        .padding(horizontal = 12.dp, vertical = 4.dp), color = Color.White, fontWeight = FontWeight.Medium,
        textAlign = androidx.compose.ui.text.style.TextAlign.Center, fontSize = 13.sp, lineHeight = 17.sp)
}
