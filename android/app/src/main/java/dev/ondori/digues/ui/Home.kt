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
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import dev.ondori.digues.R
import android.os.Build
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.nestedscroll.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp

@Composable
internal fun Home() {
    val store = LocalStore.current
    val options = store.options
    var tab by rememberSaveable { mutableIntStateOf(0) }
    val current = if (options.bottomBar && (tab != 1 || options.contactsTab)) tab else 0
    val space = if (options.bottomBar) 72 else 0
    val layer = rememberGraphicsLayer()
    val capture = options.bottomBar && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !store.power.reduceMotion
    val holder = rememberSaveableStateHolder()
    val preview = remember(LocalNav.current.accountId, current) { mutableStateOf<ChatListItem?>(null) }
    val blur = if (preview.value != null && !store.power.reduceMotion) Modifier.menuBlur(8.dp) else Modifier
    Box(Modifier.fillMaxSize().then(blur)) {
        Box(Modifier.fillMaxSize().drawWithContent {
            if (capture) {
                layer.record { this@drawWithContent.drawContent() }
                drawLayer(layer)
            } else drawContent()
        }) {
            holder.SaveableStateProvider(current) {
                when (current) {
                    1 -> ContactsScreen(tab = true, bottom = space)
                    2 -> SettingsScreen(tab = true, bottom = space)
                    else -> DialogList(bottom = space, preview = preview)
                }
            }
        }
        if (options.bottomBar) {
            val edge = if (current == 2) colors.background else colors.surface
            Spacer(Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(Brush.verticalGradient(
                0f to edge.copy(alpha = 0f), .38f to edge.copy(alpha = .72f), .84f to edge
            )).navigationBarsPadding().height(72.dp))
            GlassTabs(layer, current, options.contactsTab, Modifier.align(Alignment.BottomCenter)) { tab = it }
        }
    }
}

private data class ExposedRow(val account: Long, val chat: Long? = null)

@Composable
internal fun DialogList(
    archived: Boolean = false, bottom: Int = 0,
    preview: MutableState<ChatListItem?> = remember(LocalNav.current.accountId) { mutableStateOf(null) }
) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val data = store.dialogs?.takeIf { it.accountId == nav.accountId } ?: return
    val profile = store.profile
    val options = store.options.profile(nav.accountId)
    val folders = if (archived) emptyList() else options.folders
    val motion = !store.power.reduceMotion
    val order = remember(folders, options.allChatsPosition) { options.folderOrder }
    val pages = remember(data, order, archived, options.pinnedOrder) {
        when {
            archived -> listOf(FolderPage(null, data.archive))
            folders.isEmpty() -> listOf(FolderPage(null, data.main.orderedPins(options.pinnedOrder)))
            else -> data.folderPages(order, options.pinnedOrder)
        }
    }
    val state = rememberPagerState(initialPage = pages.indexOfFirst { it.folder == null }.coerceAtLeast(0),
        pageCount = { pages.size })
    val activePage = pages.getOrNull(state.currentPage) ?: pages.first()
    val selection = remember(nav.accountId, archived, activePage.id) { DialogSelection(store, nav.accountId) }
    val fling = remember(state, motion) { FolderFling(state, motion) }
    val haptic = LocalHapticFeedback.current
    val pull = remember(nav.accountId, motion, haptic) {
        ArchivePull({ haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove) }, motion)
    }
    val hidden = !archived && options.archiveHidden && data.archive.isNotEmpty() && data.main.isNotEmpty()
    val archiveVisibility = animateFloatAsState(if (hidden) 0f else 1f,
        if (motion) tween(200, easing = EaseOut) else snap(), label = "archive")
    val sliding by remember(pull, hidden, archiveVisibility) {
        derivedStateOf { hidden && !pull.revealed && (pull.ratio > 0f || archiveVisibility.value > 0f) }
    }
    SideEffect { pull.enabled = hidden && !selection.active }
    var archiveMenu by remember { mutableStateOf(false) }
    var notice by remember(nav.accountId) { mutableStateOf<ArchiveNotice?>(null) }
    var exposed by remember(nav.accountId) { mutableStateOf<ExposedRow?>(null) }
    fun selectChats() {
        exposed = null
        selection.start()
    }
    var addToFolder by remember { mutableStateOf<ChatListItem?>(null) }
    var blocking by remember { mutableStateOf<ChatListItem?>(null) }
    fun setArchiveHidden(value: Boolean) {
        if (value && data.main.isEmpty()) return
        exposed = null
        pull.reset()
        notice = ArchiveNotice.Position(value)
        store.updateProfile(nav.accountId) { it.copy(archiveHidden = value) }
    }
    var peek by preview
    var deleting by remember { mutableStateOf<ChatListItem?>(null) }
    var profiles by remember { mutableStateOf(false) }
    var buttonShown by remember { mutableStateOf(true) }
    LaunchedEffect(state.currentPage, hidden) {
        buttonShown = true
        exposed = null
        pull.reset()
    }
    var connection by remember { mutableIntStateOf(4000) }
    val other = store.profiles.sumOf { if (it.id != nav.accountId) it.unread else 0 }
    LaunchedEffect(nav.accountId) {
        suspend fun update() { optional { store.client.getConnectivity(nav.accountId) }?.let { connection = it } }
        update()
        store.events.collect { event ->
            if (event.kind == "ConnectivityChanged" && event.contextId == nav.accountId) update()
        }
    }
    fun perform(chat: ChatListItem, action: Int) {
        peek = null
        exposed = null
        when (action) {
            R.string.d_select -> { selection.toggle(ChatKey(nav.accountId, chat.id)); return }
            R.string.d_delete_chat -> { deleting = chat; return }
            R.string.d_block -> { blocking = chat; return }
            R.string.d_accept -> {
                nav.decideRequest(ChatKey(nav.accountId, chat.id), RequestDecision.Accept, nav.current)
                return
            }
            R.string.d_add_to_folder -> { addToFolder = chat; return }
            R.string.d_remove_from_folder -> {
                pages.getOrNull(state.currentPage)?.folder?.let { folder ->
                    store.updateProfile(nav.accountId) { it.toggleChatInFolder(chat, folder.id, remove = true) }
                }
                return
            }
            R.string.d_turn_sound_on, R.string.d_mute_sound -> {
                store.updateProfile(nav.accountId) {
                    it.copy(silentChats = if (action == R.string.d_mute_sound) it.silentChats + chat.id else it.silentChats - chat.id)
                }
                return
            }
        }
        store.action {
            val id = nav.accountId
            when (action) {
                R.string.d_mark_as_read -> store.client.marknoticedChat(ChatKey(id, chat.id))
                R.string.d_mark_as_unread -> store.client.command("markfresh_chat", id, chat.id)
                R.string.d_mute, R.string.d_unmute -> store.client.mute(ChatKey(id, chat.id), if (action == R.string.d_mute) null else 0L)
                R.string.d_archive, R.string.d_unarchive, R.string.d_pin, R.string.d_unpin ->
                    store.client.command("set_chat_visibility", id, chat.id, when (action) {
                        R.string.d_archive -> "Archived"
                        R.string.d_pin -> "Pinned"
                        else -> "Normal"
                    })
            }
            when (action) {
                R.string.d_pin -> savePinChanges(store, id, DialogOperation.Pin, listOf(chat.id))
                R.string.d_unpin -> savePinChanges(store, id, DialogOperation.Unpin, listOf(chat.id))
            }
            if (action == R.string.d_archive && store.accountId == id)
                notice = ArchiveNotice.Chat(ChatKey(id, chat.id), chat.name, chat.isPinned)
            store.refresh()
        }
    }
    Box(Modifier.fillMaxSize().navigationBarsPadding().then(if (archived && peek != null && motion) Modifier.menuBlur(8.dp) else Modifier)) {
        Column(Modifier.fillMaxSize()) {
            val title = when {
                archived -> R.string.d_archived_chats
                store.options.offline -> R.string.d_offline
                connection < 2000 -> R.string.d_waiting_for_network
                connection < 3000 -> R.string.d_connecting
                connection < 4000 -> R.string.d_updating
                else -> R.string.d_chats
            }
            if (selection.active) DialogSelectionHeader(selection, activePage, archived)
            else Header(s(title), if (archived) nav::back else null, leading = if (archived) null else ({
                val description = s(R.string.d_switch_profile)
                Box(Modifier.size(48.dp).semantics { contentDescription = description }.clickable { profiles = true },
                    contentAlignment = Alignment.Center) {
                    Avatar(profile?.name.orEmpty(), profile?.color, profile?.photo, 36.dp)
                    if (other > 0) Box(Modifier.align(Alignment.TopEnd)) { Counter(other, small = true, spoken = R.plurals.d_count_unread_in_other_profiles) }
                }
            })) {
                if (activePage.rows.isNotEmpty()) Tool(Icons.Outlined.Checklist, R.string.d_select_chats, onClick = ::selectChats)
                Tool(Icons.Outlined.Search, R.string.d_search) { nav.go(Screen.Search) }
                if (!archived && !store.options.bottomBar) Tool(Icons.Outlined.Settings, R.string.d_settings) { nav.go(Screen.Settings) }
            }
            if (folders.isNotEmpty()) FolderTabs(pages, state)
            HorizontalPager(state, key = { pages[it].id }, flingBehavior = fling, modifier = Modifier.fillMaxSize().then(fling.trackOrigin())) { page ->
                val tab = pages.getOrNull(page) ?: return@HorizontalPager
                val header = !archived && tab.folder == null && data.archive.isNotEmpty()
                val list = rememberChatListState()
                if (header) DisposableEffect(list, pull) {
                    pull.list = list
                    onDispose { if (pull.list === list) pull.list = null }
                }
                val drag = rememberPinnedDrag(nav.accountId, list, pages, tab, header,
                    !archived && selection.active && !selection.busy && state.currentPage == page)
                val previewPins = drag?.preview
                val rows = remember(tab, previewPins) {
                    if (previewPins == null) tab.rows else tab.rows.orderedPins(previewPins)
                }
                val head: Any? = if (header) "archive" else rows.firstOrNull()?.id
                var previousHead by remember(list) { mutableStateOf(head) }
                SideEffect {
                    // New chats should stay in view at the top. Elsewhere preserve the first visible key.
                    if (head != previousHead && !list.isScrollInProgress && !list.canScrollBackward) list.requestScrollToItem(0)
                    previousHead = head
                }
                val observe = remember(page, state) {
                    object : NestedScrollConnection {
                        override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
                            if (page == state.currentPage) {
                                if (consumed.y < -1f) buttonShown = false
                                else if (consumed.y > 1f && source == NestedScrollSource.UserInput) buttonShown = true
                                if (consumed.y != 0f) exposed = null
                            }
                            return Offset.Zero
                        }
                    }
                }
                LaunchedEffect(list, header, hidden) {
                    if (header && hidden) snapshotFlow { list.firstVisibleItemIndex }.collect { first ->
                        if (first > 0 && pull.revealed) pull.reset()
                    }
                }
                val archiveGesture = if (header && hidden) pull.trackTime().nestedScroll(pull) else Modifier
                LazyColumn(Modifier.fillMaxSize().behindOverlay(page != state.currentPage)
                    .nestedScroll(observe).then(archiveGesture), state = list,
                    contentPadding = PaddingValues(bottom = (bottom + 82).dp)) {
                    if (header) item(key = "archive") {
                        val row = ExposedRow(nav.accountId)
                        ArchiveRow(data, pull, hidden, archiveVisibility, !selection.active, folders.isNotEmpty(), exposed == row,
                            reveal = { exposed = if (it) row else null },
                            open = { if (exposed == null) nav.go(Screen.Archive) else exposed = null },
                            menu = { exposed = null; archiveMenu = true }, change = ::setArchiveHidden)
                    }
                    if (rows.isEmpty() && (archived || tab.folder != null || data.archive.isEmpty())) item {
                        Column(Modifier.fillParentMaxSize().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically)) {
                            Icon(Icons.AutoMirrored.Outlined.Chat, null, Modifier.size(58.dp), tint = secondary.copy(alpha = .48f))
                            Text(s(when { archived -> R.string.d_no_archived_chats; tab.folder != null -> R.string.d_no_chats_in_this_folder
                                else -> R.string.d_no_chats_yet }), fontSize = 19.sp, fontWeight = FontWeight.SemiBold)
                            if (tab.folder != null) {
                                Text(s(R.string.d_add_chats_to_this_folder_or_change_its_filters_in_chat_folders),
                                    color = secondary, textAlign = TextAlign.Center, fontSize = 16.sp)
                                TextButton(onClick = { nav.go(Screen.Folders, argument = tab.id) }) {
                                    Text(s(R.string.d_edit_folder))
                                }
                            } else if (!archived) {
                                Text(s(R.string.d_share_your_link_or_scan_someone_s_code_to_start_chatting),
                                    color = secondary, textAlign = TextAlign.Center, fontSize = 16.sp)
                                TextButton(onClick = { nav.go(Screen.Contact) }) { Text(s(R.string.d_add_contact)) }
                            }
                        }
                    }
                    items(rows, key = { it.id }, contentType = { "dialog" }) { chat ->
                        val tags = if (options.showTags) folders.filter { it.color != null && it.matches(chat) } else emptyList()
                        val key = ChatKey(nav.accountId, chat.id)
                        val move = when {
                            drag != null && drag.moving?.id == chat.id -> Modifier.draggedRow(drag, chat.id)
                            !motion || header && sliding -> Modifier
                            else -> Modifier.animateItem(fadeInSpec = tween(180),
                                placementSpec = tween(180, easing = EaseOut), fadeOutSpec = tween(180))
                        }
                        Box(move) {
                            val row = ExposedRow(nav.accountId, chat.id)
                            SwipeDialog(chat, tags, folders.isNotEmpty(), exposed == row, chat.id in options.silentChats,
                                checked = if (selection.active) key in selection.keys else null,
                                drag = if (chat.isPinned) drag else null,
                                reveal = { exposed = if (it) row else null },
                                open = {
                                    if (selection.active) selection.toggle(key)
                                    else if (exposed == null) nav.chat(chat.id)
                                    else exposed = null
                                },
                                hold = { exposed = null; peek = chat }) { perform(chat, it) }
                        }
                    }
                }
            }
        }
        ArchiveUndo(notice, Modifier.align(Alignment.BottomCenter).padding(bottom = bottom.dp)) { notice = null }
        if (!archived) ComposeButton(buttonShown && !selection.active && notice == null,
            Modifier.align(Alignment.BottomEnd).padding(end = 20.dp, bottom = (if (bottom > 0) 78 else 14).dp)
        ) { nav.go(Screen.Contacts) }
    }
    if (profiles) ProfileSheet(if (activePage.rows.isEmpty()) null else ::selectChats) { profiles = false }
    if (archiveMenu) ArchiveMenu(data, hidden, { archiveMenu = false }, ::setArchiveHidden)
    blocking?.let { active ->
        Confirm(s(R.string.d_block_arg, active.name), s(R.string.d_block), { blocking = null },
            s(R.string.d_blocked_contacts_can_t_message_or_call_you_and_they_aren_t_notified), danger = true) {
            nav.decideRequest(ChatKey(nav.accountId, active.id), RequestDecision.Block, nav.current)
        }
    }
    addToFolder?.let { active -> FolderPicker(nav.accountId, active) { addToFolder = null } }
    peek?.let { active ->
        val folderAction = if (folders.isEmpty()) null else if (pages.getOrNull(state.currentPage)?.folder == null)
            R.string.d_add_to_folder else R.string.d_remove_from_folder
        DialogPeek(active, folderAction, { peek = null }) { perform(active, it) }
    }
    deleting?.let { active ->
        Confirm(s(R.string.d_delete_chat), s(R.string.d_delete), { deleting = null },
            s(R.string.d_delete_this_chat_and_its_messages_from_all_your_devices), danger = true) {
            if (active.isContactRequest) nav.decideRequest(ChatKey(nav.accountId, active.id), RequestDecision.Delete, nav.current)
            else store.action {
                store.client.command("delete_chat", nav.accountId, active.id)
                savePinChanges(store, nav.accountId, DialogOperation.Delete, listOf(active.id))
                store.refresh()
            }
        }
    }
}

@Composable
internal fun DialogRow(chat: ChatListItem, query: String = "", tags: List<Folder> = emptyList(),
                       previewLines: Int = 1, checked: Boolean? = null, silent: Boolean = false, drag: RowOrder<Long>? = null,
                       preview: (@Composable () -> Unit)? = null, onHold: (() -> Unit)? = null, onClick: () -> Unit) {
    val locale = appLocale()
    val date = remember(chat.lastUpdated, locale) { chat.lastUpdated?.let { DisplayTime.dialog(it, locale = locale) }.orEmpty() }
    val draft = chat.summaryStatus == 19
    val subtitle = if (chat.lastPoll) s(R.string.d_poll) else if (chat.lastPlace) s(R.string.d_location) else chat.summaryText2.ifBlank {
        when (chat.lastMessageType) {
            "Image" -> s(R.string.d_photo)
            "Video" -> s(R.string.d_video)
            "Sticker" -> s(R.string.d_sticker)
            "Audio" -> s(R.string.d_audio)
            "Voice" -> s(R.string.d_voice_message)
            "Gif" -> s(R.string.d_gif)
            "File" -> s(R.string.d_file)
            "Webxdc" -> s(R.string.d_app)
            "Call" -> s(R.string.d_audio_call)
            else -> ""
        }
    }
    val divider = colors.outlineVariant
    Row(Modifier.fillMaxWidth().background(if (chat.isPinned) colors.surfaceVariant else colors.surface)
        .drawWithContent {
            drawContent()
            val inset = 72.dp.toPx()
            drawLine(divider, Offset(inset, size.height - .5f), Offset(size.width, size.height - .5f), 1f)
        }.then(if (checked == null) Modifier else Modifier.semantics { selected = checked })
        .moveRow(drag, chat.id).combinedClickable(onLongClick = onHold, onClick = onClick).heightIn(min = 70.dp).padding(start = 11.dp),
        verticalAlignment = Alignment.CenterVertically) {
        val special = when { chat.isSelfTalk -> Icons.Outlined.BookmarkBorder; chat.isDeviceTalk -> Icons.Outlined.Devices; else -> null }
        Box {
            Avatar(chat.name, if (special == null) chat.color else accentHex, chat.avatarPath, 52.dp, icon = special)
            DialogCheck(checked == true)
        }
        Spacer(Modifier.width(13.dp))
        Column(Modifier.weight(1f)) {
            Column(Modifier.heightIn(min = 70.dp).padding(end = 15.666.dp, top = 10.dp, bottom = 8.dp),
                verticalArrangement = Arrangement.spacedBy(5.dp, Alignment.CenterVertically)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically) {
                    if (chat.chatType == "OutBroadcast" || chat.chatType == "InBroadcast") {
                        Icon(Icons.Outlined.Campaign, s(R.string.android_channel), Modifier.padding(end = 4.dp).size(16.dp), tint = secondary)
                    } else if (chat.isGroup) {
                        Icon(Icons.Outlined.Group, s(R.string.android_group), Modifier.padding(end = 4.dp).size(16.dp), tint = secondary)
                    }
                    Text(matchText(chat.name, query), fontSize = 16.sp, lineHeight = 20.sp, fontWeight = FontWeight.Medium, color = ink,
                        maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                    if (chat.isDeviceTalk) SystemBadge(Modifier.padding(start = 4.dp))
                    else if (chat.isEncrypted && !chat.isSelfTalk)
                        Icon(Icons.Outlined.Lock, null, Modifier.padding(start = 4.dp).size(13.dp), tint = accent)
                    if (chat.isContactRequest) Text(s(R.string.d_request),
                        Modifier.padding(start = 4.dp).background(accent.copy(.12f), CircleShape).padding(horizontal = 6.dp),
                        fontSize = 12.sp, lineHeight = 16.sp, color = accent, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (chat.isMuted) Icon(Icons.Outlined.NotificationsOff, s(R.string.d_muted),
                        Modifier.padding(start = 5.dp).size(15.dp), tint = secondary)
                    else if (silent) Icon(Icons.AutoMirrored.Outlined.VolumeOff, s(R.string.d_silent),
                        Modifier.padding(start = 5.dp).size(15.dp), tint = secondary)
                    }
                    val classic = !dark && LocalStore.current.options.lightPalette == "classic"
                    if (chat.summaryStatus != 24 && (!chat.isSelfTalk || chat.summaryStatus == 20)) Delivery(chat.summaryStatus, if (classic) Color(0xFF21C004) else accent)
                    val fresh = chat.freshMessageCounter > 0 && !chat.isMuted
                    Text(date, Modifier.padding(start = 5.dp), fontSize = 12.sp, lineHeight = 16.sp,
                        fontWeight = if (fresh) FontWeight.Medium else FontWeight.Normal,
                        color = if (fresh) accent else secondary, maxLines = 1)
                }
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    if (preview != null) preview()
                    val prefix = if (draft) s(R.string.android_draft) else chat.summaryText1.trimEnd(':')
                    val prefixColor = if (draft) colors.error else accent
                    val summary = matchText(subtitle, query)
                    val line = remember(prefix, prefixColor, summary) {
                        if (prefix.isBlank()) summary else buildAnnotatedString {
                            append(prefix)
                            append(": ")
                            addStyle(SpanStyle(color = prefixColor), 0, length - 1)
                            append(summary)
                        }
                    }
                    Text(line, Modifier.weight(1f).padding(end = 7.dp), fontSize = 15.sp, lineHeight = 20.sp, color = secondary,
                        maxLines = previewLines, overflow = TextOverflow.Ellipsis)
                    if (chat.isPinned) PinGrip(drag != null) {
                        if (chat.summaryStatus == 24) DeliveryFailure()
                        else if (chat.freshMessageCounter > 0) ChatCounter(chat)
                        else Icon(Icons.Outlined.PushPin, s(R.string.d_pinned), Modifier.size(17.dp), tint = secondary)
                    } else if (chat.summaryStatus == 24) DeliveryFailure()
                    else if (chat.freshMessageCounter > 0) ChatCounter(chat)
                }
                if (tags.isNotEmpty()) FolderTags(tags, locale)
            }
            Spacer(Modifier.height(with(LocalDensity.current) { 1.toDp() }))
        }
    }
}

private fun dialogActions(chat: ChatListItem, tint: Color) = listOf(
    SwipeAction(if (chat.freshMessageCounter > 0) R.string.d_mark_as_read else R.string.d_mark_as_unread,
        Icons.Outlined.MarkEmailRead, tint),
    SwipeAction(if (chat.isArchived) R.string.d_unarchive else R.string.d_archive, Icons.Outlined.Archive, Color(0xFF5289B4)),
    SwipeAction(if (chat.isPinned) R.string.d_unpin else R.string.d_pin, Icons.Outlined.PushPin, Color(0xFF50AB88)),
    SwipeAction(if (chat.isMuted) R.string.d_unmute else R.string.d_mute, Icons.Outlined.NotificationsOff, Color(0xFFF29F46)),
    SwipeAction(R.string.d_delete_chat, Icons.Outlined.DeleteOutline, Color(0xFFDC5555))
)

@Composable
private fun SwipeDialog(
    chat: ChatListItem, tags: List<Folder>, folders: Boolean, expanded: Boolean, silent: Boolean,
    checked: Boolean?, drag: RowOrder<Long>?, reveal: (Boolean) -> Unit,
    open: () -> Unit, hold: () -> Unit, act: (Int) -> Unit
) {
    val tint = accent
    val actions = remember(chat, tint) { dialogActions(chat, tint) }
    SwipeRow(actions.first(), actions.drop(1), folders, expanded, reveal, act, enabled = checked == null) {
        DialogRow(chat, tags = tags, checked = checked, silent = silent, drag = drag, onHold = if (checked == null) hold else null) { if (expanded) reveal(false) else open() }
    }
}

@Composable
private fun DialogPeek(chat: ChatListItem, folderAction: Int?, dismiss: () -> Unit, action: (Int) -> Unit) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val key = ChatKey(nav.accountId, chat.id)
    val preview = remember(key) { ChatController(store, key, null, preview = true) }
    val style = store.options.resolve(dark, key)
    val motion = !store.power.reduceMotion
    var ready by remember(key) { mutableStateOf<Boolean?>(null) }
    LaunchedEffect(key) { ready = optional { preview.prepare() } != null }
    val silent = chat.id in store.options.profile(nav.accountId).silentChats
    val actions = buildList {
        add(SwipeAction(R.string.d_select, Icons.Outlined.CheckCircleOutline, accent))
        if (folderAction != null) add(SwipeAction(folderAction, Icons.Outlined.FolderOpen, accent))
        if (chat.isContactRequest) {
            add(SwipeAction(R.string.d_accept, Icons.Outlined.Done, accent))
            if (supportsRequestBlock(chat.chatType)) add(SwipeAction(R.string.d_block, Icons.Outlined.Block, colors.error))
        }
        if (!chat.isMuted && !chat.isSelfTalk && !chat.isDeviceTalk) {
            add(SwipeAction(if (silent) R.string.d_turn_sound_on else R.string.d_mute_sound,
                if (silent) Icons.AutoMirrored.Outlined.VolumeUp else Icons.AutoMirrored.Outlined.VolumeOff, accent))
        }
        addAll(dialogActions(chat, accent))
    }
    ChatPreviewLayout(actions, motion, dismiss, action) {
        val label = s(R.string.d_open_chat)
        Surface(Modifier.fillMaxSize(), shape = RoundedCornerShape(24.dp)) {
            Box {
                Column(Modifier.fillMaxSize().clearAndSetSemantics { }) {
                    Row(Modifier.fillMaxWidth().heightIn(min = 54.dp).padding(horizontal = 14.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(11.dp)) {
                        val special = when {
                            chat.isSelfTalk -> Icons.Outlined.BookmarkBorder
                            chat.isDeviceTalk -> Icons.Outlined.Devices
                            else -> null
                        }
                        Avatar(chat.name, if (special == null) chat.color else accentHex, chat.avatarPath, 40.dp, icon = special)
                        Text(chat.name, Modifier.weight(1f), fontSize = 17.sp, fontWeight = FontWeight.SemiBold,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                        ChatCounter(chat)
                    }
                    Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) {
                        ChatWallpaper(style)
                        when {
                            ready == null -> Busy()
                            ready == false -> ServicePill(s(R.string.d_couldn_t_load_items), Modifier)
                            preview.rows.isEmpty() -> ServicePill(chat.summaryText2, Modifier)
                            else -> LazyColumn(Modifier.fillMaxSize(), reverseLayout = true, userScrollEnabled = false,
                                contentPadding = PaddingValues(top = 7.dp, bottom = 12.dp)) {
                                items(preview.rows, key = { it.first.id }) { row ->
                                    if (row.service) Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                                        ServicePill(row.first.text, Modifier)
                                    } else MessageRow(preview, row, style)
                                }
                            }
                        }
                    }
                }
                Box(Modifier.matchParentSize().semantics { contentDescription = chat.name }.clickable(onClickLabel = label) {
                    dismiss()
                    nav.chat(chat.id)
                })
            }
        }
    }
}
