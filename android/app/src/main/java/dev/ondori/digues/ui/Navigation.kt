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
import dev.ondori.digues.media.ContactCard
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import dev.ondori.digues.R
import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.compose.animation.*
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.Easing
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import kotlinx.serialization.Serializable

@Serializable
internal enum class Screen { Home, Archive, Search, Contacts, Contact, Group, Broadcast, Profiles, Welcome, Folders, Chat, Peer, Appearance, Themes, AutoNight, Wallpaper, Settings, Data, Storage, Power, Voice, Privacy, Blocked, Relays, Proxy, Advanced, LinkDevice, Backup, Notifications, Stickers, Catalog, AttachmentBar }

@Serializable
internal data class Route(
    val accountId: Long,
    val index: Long,
    val screen: Screen,
    val chatId: Long? = null,
    val messageId: Long? = null,
    val argument: String? = null
) {
    val key get() = ChatKey(accountId, requireNotNull(chatId))
}

internal class Navigator(private val store: AppStore, val accountId: Long, restored: List<Route> = emptyList()) {
    private val chats = mutableMapOf<Long, ChatController>()
    private val peers = mutableMapOf<Long, PeerController>()
    private var opening: Job? = null
    var isNight = false
    var loading by mutableStateOf(false)
        private set

    fun chatController(route: Route) = chats.getOrPut(route.index) { ChatController(store, route.key, route.messageId) }
    fun peerController(route: Route) = peers.getOrPut(route.index) { PeerController(store, route.key) }

    private val deciding = mutableStateSetOf<ChatKey>()

    fun requestPending(key: ChatKey) = key in deciding

    fun decideRequest(key: ChatKey, decision: RequestDecision, source: Route) {
        fun currentRequest() = store.accountId == accountId && key.accountId == accountId && current == source &&
            (source.screen == Screen.Home || source.screen == Screen.Archive || source.screen == Screen.Chat && source.key == key)
        if (!currentRequest() || !deciding.add(key)) return
        store.action {
            try {
                val applied = store.client.resolveRequest(key, decision, ::currentRequest)
                store.refresh()
                if (currentRequest() && source.screen == Screen.Chat) {
                    if (applied && decision != RequestDecision.Accept) back()
                    else chats[source.index]?.reload()
                }
            } finally { deciding.remove(key) }
        }
    }

    fun released(index: Long) {
        chats.remove(index)
        peers.remove(index)
    }

    fun cancelOpening() {
        opening?.cancel()
        opening = null
        loading = false
    }

    private fun prepare(route: Route, block: suspend () -> Unit) {
        cancelOpening()
        val source = current
        opening = store.action {
            val indicator = store.scope.launch { delay(190); loading = true }
            var presented = false
            try {
                block()
                currentCoroutineContext().ensureActive()
                if (current == source && store.accountId == accountId) {
                    stack.add(route)
                    presented = true
                }
            } finally {
                indicator.cancel()
                if (!presented) released(route.index)
                if (currentCoroutineContext().isActive) loading = false
            }
        }
    }

    fun openSender(c: ChatController, message: ChatMessage, reply: Boolean) {
        if (c.key.accountId != accountId || current.chatId != c.chat || message.chatId != c.chat || message.fromId <= 9) return
        if (reply && !message.canReplyPrivately(c.info?.chatType.orEmpty())) return
        cancelOpening()
        val source = current
        opening = store.action {
            val chatId = store.client.chatByPerson(accountId, message.fromId) ?: throw UserError(R.string.d_blocked_contact)
            if (source != current || accountId != store.accountId) return@action
            val target = ChatKey(accountId, chatId)
            if (reply) store.client.preparePrivateReply(target, message)
            currentCoroutineContext().ensureActive()
            if (source != current || accountId != store.accountId) return@action
            opening = null
            if (reply) chat(chatId) else peer(target)
        }
    }

    fun openCard(c: ChatController, card: ContactCard, profile: Boolean, entry: Int = 0, id: Long? = null) {
        if (c.account != accountId || current.chatId != c.chat || card.message.accountId != accountId) return
        cancelOpening()
        val source = current
        opening = store.action(R.string.d_couldn_t_import_contact) {
            card.validate(c)
            val contact = id ?: card.resolve(c)
            check(contact > 9)
            val person = c.client.getContact(accountId, contact)
            val expected = card.entries[entry]
            check(person.address.equals(expected.addr, true) && (expected.key == null || person.isKeyContact))
            if (person.isBlocked) throw UserError(R.string.d_blocked_contact)
            currentCoroutineContext().ensureActive()
            if (source != current || accountId != store.accountId) return@action
            val chat = c.client.rpc<Long>("create_chat_by_contact_id", accountId, contact)
            currentCoroutineContext().ensureActive()
            if (source != current || accountId != store.accountId) return@action
            opening = null
            if (profile) peer(ChatKey(accountId, chat)) else if (chat != c.chat) chat(chat)
        }
    }

    fun followQuote(c: ChatController, id: Long, chatId: Long? = null) {
        if (c.account != accountId || current.chatId != c.chat || id <= 0) return
        if (chatId == c.chat) {
            c.reveal(id)
            return
        }
        cancelOpening()
        val source = current
        opening = store.action {
            val original = store.client.getMessage(MessageKey(accountId, id))
            check(original.id == id && (chatId == null || chatId == original.chatId))
            currentCoroutineContext().ensureActive()
            if (source != current || accountId != store.accountId) return@action
            opening = null
            if (c.chat == original.chatId) c.reveal(id) else chat(original.chatId, id)
        }
    }

    fun peer(key: ChatKey) {
        if (key.accountId != accountId) return
        val route = Route(accountId, ++next, Screen.Peer, key.chatId)
        prepare(route) { peerController(route).load() }
    }

    fun searchChat(key: ChatKey) {
        if (key.accountId != accountId) return
        val source = stack.getOrNull(stack.lastIndex - 1)
        if (source?.screen == Screen.Chat && source.key == key) {
            chatController(source).searching = true
            back()
        } else chat(key.chatId, search = true)
    }
    private var next = restored.maxOfOrNull { it.index } ?: 0L
    private val stack = mutableStateListOf<Route>().apply { addAll(restored.ifEmpty { listOf(Route(accountId, 0, Screen.Home)) }) }
    val current get() = stack.last()
    val canBack get() = stack.size > 1
    fun present(index: Long) = stack.any { it.index == index }

    fun go(screen: Screen, chatId: Long? = null, messageId: Long? = null, argument: String? = null) {
        cancelOpening()
        stack.add(Route(accountId, ++next, screen, chatId, messageId, argument))
    }

    fun chat(chatId: Long, messageId: Long? = null, search: Boolean = false, app: MessageRoute? = null) {
        if (current.screen == Screen.Chat && current.chatId == chatId && messageId == null) return
        val route = Route(accountId, ++next, Screen.Chat, chatId, messageId)
        prepare(route) {
            val c = chatController(route)
            c.searching = search
            c.openingApp = app?.takeIf { it.chat == c.key && it.webxdc != null }
            coroutineScope {
                launch { warmBackdrop(store.app, accountId, store.options.resolve(isNight, route.key), isNight) }
                c.prepare()
            }
        }
    }

    fun back() {
        cancelOpening()
        if (canBack) released(stack.removeAt(stack.lastIndex).index)
    }

    fun home() {
        cancelOpening()
        while (canBack) back()
    }

    companion object {
        fun saver(store: AppStore, id: Long) = Saver<Navigator, String>(
            save = { wire.encodeToString(it.stack.toList()) },
            restore = { Navigator(store, id, wire.decodeFromString<List<Route>>(it).filter { row -> row.accountId == id }) }
        )
    }
}

internal val LocalNav = staticCompositionLocalOf<Navigator> { error("Missing profile navigation") }

private val pageEasing = Easing { t -> 1f - (1f - t) * (1f - t) * (1f - t) }

@Composable
internal fun DiguesRoot(id: Long, intent: Intent?, consumed: () -> Unit) {
    val store = LocalStore.current
    val nav = rememberSaveable(id, saver = Navigator.saver(store, id)) { Navigator(store, id) }
    val night = dark
    SideEffect { nav.isNight = night }
    DisposableEffect(nav) { onDispose(nav::cancelOpening) }
    val holder = rememberSaveableStateHolder()
    val motion = !store.power.reduceMotion
    val shift = with(LocalDensity.current) { 48.dp.roundToPx() }
    var external by remember { mutableStateOf<DeepLink?>(null) }
    LaunchedEffect(intent) {
        if (intent != null && intent.action == Intent.ACTION_VIEW) {
            external = intent.dataString?.let(DeepLink::parse)
            if (external == null) store.error = R.string.d_this_link_doesn_t_work_in_digues
            consumed()
        }
    }
    LaunchedEffect(store.pendingChat) {
        store.pendingChat?.takeIf { it.accountId == id }?.let {
            store.pendingChat = null
            nav.home()
            nav.chat(it.chatId)
        }
    }
    BackHandler(nav.canBack || nav.loading) { if (nav.loading) nav.cancelOpening() else nav.back() }
    val miniApps = remember(id) { MiniApps(id) }
    RequestNotifications()
    LaunchedEffect(store.pendingNotice) {
        val route = store.pendingNotice?.takeIf { it.account == id } ?: return@LaunchedEffect
        nav.home()
        nav.chat(route.chat.chatId, route.webxdc ?: route.messageId, app = route)
        store.pendingNotice = null
    }
    CompositionLocalProvider(LocalNav provides nav, LocalMiniApps provides miniApps) {
        AnimatedContent(nav.current, modifier = Modifier.behindOverlay(miniApps.active != null), transitionSpec = {
            if (!motion) EnterTransition.None togetherWith ExitTransition.None
            else {
                val forward = targetState.index > initialState.index
                val enter = if (forward) slideInHorizontally(tween(150, easing = pageEasing)) { shift } +
                    fadeIn(tween(150, easing = pageEasing)) else EnterTransition.None
                val exit = if (forward) ExitTransition.KeepUntilTransitionsFinished else
                    slideOutHorizontally(tween(150, easing = pageEasing)) { shift } + fadeOut(tween(150, easing = pageEasing))
                (enter togetherWith exit).apply { targetContentZIndex = targetState.index.toFloat() }
            }
        }, label = "navigation") { route ->
            DisposableEffect(route.index) {
                onDispose { if (!nav.present(route.index)) holder.removeState(route.index) }
            }
            holder.SaveableStateProvider(route.index) {
                Surface(Modifier.fillMaxSize(), color = colors.surface) {
                    when (route.screen) {
                        Screen.Home -> Home()
                        Screen.Archive -> DialogList(archived = true)
                        Screen.Search -> GlobalSearch()
                        Screen.Contacts -> ContactsScreen()
                        Screen.Contact -> AddContact()
                        Screen.Group, Screen.Broadcast -> NewGroup(route.screen == Screen.Broadcast, route.chatId)
                        Screen.Profiles -> ProfilesScreen()
                        Screen.Welcome -> Welcome(nav::back)
                        Screen.Folders -> FoldersScreen()
                        Screen.Chat -> Conversation(remember(route.index) { nav.chatController(route) }, route == nav.current)
                        Screen.Peer -> PeerInfo(remember(route.index) { nav.peerController(route) })
                        Screen.Appearance -> AppearanceScreen(route.chatId)
                        Screen.Themes -> ThemesScreen(route.chatId)
                        Screen.AutoNight -> AutoNightScreen()
                        Screen.Wallpaper -> WallpaperScreen(route.chatId)
                        Screen.Settings -> SettingsScreen()
                        Screen.Notifications -> NotificationSettings()
                        Screen.Data -> DataSettings()
                        Screen.Power -> PowerSettings()
                        Screen.Voice -> VoiceSettings()
                        Screen.Storage -> StorageScreen()
                        Screen.Privacy -> PrivacySettings()
                        Screen.Blocked -> BlockedContacts()
                        Screen.Relays -> RelaySettings()
                        Screen.Proxy -> ProxySettings()
                        Screen.Advanced -> AdvancedSettings()
                        Screen.LinkDevice -> LinkDevice()
                        Screen.Backup -> BackupSettings()
                        Screen.Stickers -> StickerSettings(route.argument == "gif")
                        Screen.Catalog -> CatalogSettings()
                        Screen.AttachmentBar -> BarSettings()
                    }
                }
            }
        }
        if (nav.loading || store.changing && nav.current.screen !in setOf(Screen.Welcome, Screen.LinkDevice, Screen.Backup)) LinearProgressIndicator(Modifier.fillMaxWidth().statusBarsPadding(), color = accent)
        MiniAppHost()
        store.failedInvitation?.takeIf { it.accountId == id }?.let { invitation ->
            Confirm(s(R.string.d_can_t_open_link), s(R.string.d_retry),
                dismiss = { if (store.failedInvitation === invitation) store.failedInvitation = null },
                detail = s(R.string.android_invite_open_failed)) {
                store.action { store.openInvitation(invitation) }
            }
        }
        when (val target = external) {
            is DeepLink.Chat -> ChatLinkPrompt(target.key) { external = null }
            is DeepLink.Qr -> JoinPrompt(target.code) { external = null }
            null -> Unit
        }
    }
}
