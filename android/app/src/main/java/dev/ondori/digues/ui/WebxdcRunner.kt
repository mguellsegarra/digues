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
import android.view.View
import android.webkit.WebView
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.*
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import coil3.compose.AsyncImage
import dev.ondori.digues.webxdc.AppPage
import dev.ondori.digues.webxdc.AppWebView
import java.io.File
import kotlin.math.roundToInt

internal class MiniWindow(val message: ChatMessage, val content: WebxdcContent, href: String?) {
    var location by mutableStateOf(AppLocation(href))
    val key get() = content.key
    var revision by mutableIntStateOf(0)
}

internal class MiniApps(val account: Long) {
    val tabs = mutableStateListOf<MiniWindow>()
    var active by mutableStateOf<MessageKey?>(null)
    fun open(m: ChatMessage, app: WebxdcContent, href: String? = null) {
        if (app.key.accountId != account || m.id != app.key.messageId || m.file == null) return
        val old = tabs.firstOrNull { it.key == app.key }
        if (old == null) tabs.add(MiniWindow(m, app, href))
        else if (!href.isNullOrBlank()) old.location = AppLocation(href.trim())
        active = app.key
    }
    fun close(key: MessageKey) {
        if (active == key) active = null
        tabs.removeAll { it.key == key }
    }
}

@Composable
internal fun OpenChatApp(c: ChatController, current: Boolean) {
    val request = c.openingApp ?: return
    val apps = LocalMiniApps.current
    val nav = LocalNav.current
    LaunchedEffect(c, request, current) {
        fun stillHere() = current && isActive && c.openingApp === request && request.chat == c.key &&
            c.account == c.store.accountId && nav.current.screen == Screen.Chat && nav.current.chatId == c.chat &&
            apps.active == null && !c.preview
        try {
            if (!stillHere()) return@LaunchedEffect
            val target = c.client.resolveApp(request)
            if (!stillHere()) return@LaunchedEffect
            when {
                target.message.canDownload -> c.store.download(c.key, target.message, c::reload)
                target.message.downloading -> return@LaunchedEffect
                else -> {
                    require(target.message.file != null && !target.message.needsDownload)
                    val content = c.store.webxdc.load(target.key)
                    if (stillHere()) apps.open(target.message, content, target.href)
                }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (stillHere()) c.store.error = e.userMessage(R.string.d_couldn_t_load_apps)
        } finally {
            if (c.openingApp === request) c.openingApp = null
        }
    }
}

internal val LocalMiniApps = staticCompositionLocalOf<MiniApps> { error("No active profile") }

@Composable
internal fun MiniAppHost() {
    val apps = LocalMiniApps.current
    val store = LocalStore.current
    val focus = LocalFocusManager.current
    val nav = LocalNav.current
    val active = apps.active
    LaunchedEffect(active) { if (active != null) focus.clearFocus(true) }
    LaunchedEffect(apps) {
        store.events.collect { event ->
            if (apps.tabs.isEmpty() || !event.overflow && event.contextId != apps.account) return@collect
            val msgId = event.msgId
            when {
                event.overflow -> {
                    val ids = apps.tabs.map { it.key.messageId }
                    val kept = optional { store.client.existingMessages(apps.account, ids) } ?: return@collect
                    for (id in ids - kept.toSet()) apps.close(MessageKey(apps.account, id))
                }
                event.kind == "ChatDeleted" -> {
                    val removed = apps.tabs.filter { it.message.chatId == event.chatId }
                    for (item in removed) apps.close(item.key)
                }
                msgId != null && (event.kind == "WebxdcInstanceDeleted" || event.kind == "MsgDeleted") ->
                    apps.close(MessageKey(apps.account, msgId))
            }
        }
    }
    for (window in apps.tabs) key(window) {
        AppWindow(window, active == window.key)
    }
    if (nav.current.screen != Screen.Chat) {
        AppDock(Modifier.fillMaxSize().systemBarsPadding().imePadding()
            .padding(bottom = if (nav.current.screen == Screen.Home) 90.dp else 0.dp))
    }
}

@Composable
internal fun AppDock(modifier: Modifier) {
    val apps = LocalMiniApps.current
    if (apps.tabs.isNotEmpty() && apps.active == null) {
        var choose by remember { mutableStateOf(false) }
        val main = apps.tabs.last()
        var y by remember { mutableFloatStateOf(0f) }
        BoxWithConstraints(modifier.padding(horizontal = 10.dp, vertical = 7.dp)) {
            val max = (constraints.maxHeight - with(androidx.compose.ui.platform.LocalDensity.current) { 48.dp.toPx() }).coerceAtLeast(0f)
            Surface(modifier = Modifier.align(Alignment.BottomEnd).widthIn(max = 320.dp)
                .offset { IntOffset(0, y.coerceIn(-max, 0f).roundToInt()) }
                .pointerInput(max) { detectDragGestures { change, delta -> change.consume(); y = (y + delta.y).coerceIn(-max, 0f) } },
                shape = CircleShape, shadowElevation = 6.dp, color = colors.surface) {
                Row(Modifier.heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                    Row(Modifier.weight(1f, fill = false).clip(CircleShape).clickable {
                        if (apps.tabs.size > 1) choose = true else apps.active = main.key
                    }.padding(start = 7.dp, top = 7.dp, bottom = 7.dp, end = 5.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                        AppIcon(main.content.icon, Modifier.size(34.dp))
                        Text(main.content.info.title, Modifier.weight(1f, fill = false), maxLines = 1, overflow = TextOverflow.Ellipsis,
                            fontWeight = FontWeight.Medium, color = ink, fontSize = 15.sp, letterSpacing = 0.sp)
                        if (apps.tabs.size > 1) Counter(apps.tabs.size, small = true, spoken = null)
                    }
                    Tool(Icons.Outlined.Close, R.string.d_close, tint = secondary) { apps.close(main.key) }
                }
            }
        }
        if (choose) Sheet({ choose = false }) {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                for (window in apps.tabs) key(window) {
                    ActionRow(window.content.info.title, Icons.Outlined.Widgets, trailing = {
                        Tool(Icons.Outlined.Close, R.string.d_close) { apps.close(window.key) }
                    }) { apps.active = window.key }
                }
            }
        }
    }
}

@Composable
private fun AppWindow(window: MiniWindow, visible: Boolean) {
    val apps = LocalMiniApps.current
    val store = LocalStore.current
    val nav = LocalNav.current
    val activity = LocalActivity.current ?: return
    val id = window.key
    val info = window.content.info
    val revision = window.revision
    var page by remember(revision) { mutableStateOf<AppPage?>(null) }
    var menu by remember { mutableStateOf(false) }
    var error by remember(revision) { mutableStateOf<Int?>(null) }
    var ready by remember(revision) { mutableStateOf(false) }
    var link by remember(revision) { mutableStateOf<String?>(null) }
    var sharing by remember(revision) { mutableStateOf<MiniAppShare?>(null) }
    var picking by remember { mutableStateOf<AppPage?>(null) }
    val single = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        picking?.files(listOfNotNull(uri))
        picking = null
    }
    val multiple = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { files ->
        picking?.files(files)
        picking = null
    }
    fun minimize() {
        menu = false
        apps.active = null
    }
    LaunchedEffect(revision) {
        try {
            val file = requireNotNull(window.message.file)
            val web = AppPage.create(store, window.content, file)
            page = web
            try {
                web.process { if (sharing == null) sharing = it }
            } finally { web.close() }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = e.userMessage(R.string.d_couldn_t_load_apps)
        }
    }
    BackHandler(visible) { minimize() }
    val progress by animateFloatAsState(if (visible) 1f else 0f,
        if (store.power.reduceMotion) snap() else tween(240, easing = EaseOut), label = "app")
    val web = page
    val failure = error
    val conceal = !visible && progress == 0f
    Column(Modifier.fillMaxSize().then(if (visible) Modifier.overlayInput() else Modifier.clearAndSetSemantics {})
        .graphicsLayer {
            alpha = progress
            translationY = size.height * (1f - progress)
            scaleX = .72f + .28f * progress
            scaleY = scaleX
        }.background(colors.surface).navigationBarsPadding().imePadding()) {
        if (visible) Header(info.title, leading = {
            Tool(Icons.Outlined.KeyboardArrowDown, R.string.d_minimize, onClick = ::minimize)
        }, subtitle = info.name.takeIf { it != info.title }) {
            Box {
                Tool(Icons.Outlined.MoreVert, R.string.d_more) { menu = true }
                DropdownMenu(menu, { menu = false }) {
                    DropdownMenuItem(text = { Text(s(R.string.d_reload)) }, onClick = { menu = false; window.revision++ })
                    DropdownMenuItem(text = { Text(s(R.string.d_jump_to_chat)) }, onClick = {
                        minimize()
                        nav.chat(window.message.chatId, window.message.id)
                    })
                    info.sourceCodeUrl?.takeIf(MessageLinks::isWeb)?.let { url ->
                        DropdownMenuItem(text = { Text(s(R.string.d_source_code)) }, onClick = {
                            menu = false
                            openExternal(store, activity, url)
                        })
                    }
                }
            }
            Tool(Icons.Outlined.Close, R.string.d_close) { apps.close(id) }
        }
        Box(Modifier.fillMaxSize()) {
            if (web != null && failure == null) key(web) {
                var view by remember { mutableStateOf<WebView?>(null) }
                LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { view?.onPause() }
                LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { if (visible) view?.onResume() }
                val night = dark
                AndroidView(factory = {
                    AppWebView(activity, night).also { browser ->
                        browser.layoutParams = android.widget.FrameLayout.LayoutParams(-1, -1)
                        view = browser
                        web.bind(browser, window.location, { types, multi ->
                            if (picking == null) {
                                picking = web
                                try {
                                    if (multi) multiple.launch(types) else single.launch(types)
                                } catch (_: android.content.ActivityNotFoundException) {
                                    picking = null
                                    web.files(emptyList())
                                    store.error = R.string.d_couldn_t_load_items
                                }
                            } else web.files(emptyList())
                        }, { link = it }, { ready = true }, { error = R.string.d_couldn_t_load_apps })
                    }
                }, modifier = Modifier.fillMaxSize(), onRelease = {
                    web.close()
                    view = null
                    it.destroy()
                }, update = {
                    it.setAppearance(night)
                    web.visible = visible
                    it.visibility = if (conceal) View.INVISIBLE else View.VISIBLE
                    if (visible) {
                        it.onResume()
                        web.navigate(window.location)
                    } else { it.clearFocus(); it.onPause() }
                })
            }
            if (visible && failure != null) Column(Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(s(failure), color = secondary)
                TextButton({ window.revision++ }) { Text(s(R.string.d_retry)) }
            } else if (visible && !ready) LinearProgressIndicator(Modifier.fillMaxWidth().height(2.dp))
        }
    }
    if (visible) {
        link?.let { url ->
            Confirm(s(R.string.d_open_link), s(R.string.d_open), { link = null }, url.take(2048)) {
                openExternal(store, activity, url)
            }
        }
        sharing?.let { AppShareSheet(id.accountId, it) { sharing = null } }
    }
}

@Composable
private fun AppShareSheet(account: Long, share: MiniAppShare, close: () -> Unit) {
    val store = LocalStore.current
    var destination by remember { mutableStateOf<ChatKey?>(null) }
    val target = destination
    if (target == null) {
        ChatPicker(account, s(R.string.d_send_to_another_chat), { if (destination == null) close() }) { destination = it }
    } else {
        val chat = store.dialogs?.takeIf { it.accountId == account }?.byId?.get(target.chatId) ?: return
        val summary = listOfNotNull(share.filename, share.text).joinToString("\n").take(1000)
        Confirm(s(R.string.d_send_to_arg, chat.name), s(R.string.d_send), close, summary) {
            store.action(R.string.d_couldn_t_send) {
                val file = withContext(Dispatchers.IO) {
                    share.bytes()?.let { data ->
                        val file = File.createTempFile("share-$account-", ".data", store.app.cacheDir)
                        try { file.writeBytes(data); file } catch (e: Exception) { file.delete(); throw e }
                    }
                }
                try {
                    check(store.accountId == account && store.client.getFullChatById(target).allowsReply && store.accountId == account)
                    store.client.sendMsg(target, MessageData(text = share.text, file = file?.path, filename = share.filename,
                        viewtype = if (file != null) "File" else "Text"))
                    store.refresh()
                } finally { withContext(NonCancellable + Dispatchers.IO) { file?.delete() } }
            }
        }
    }
}

@Composable
internal fun AppIcon(image: ByteArray?, modifier: Modifier) {
    Box(modifier.clip(RoundedCornerShape(11.dp)).background(accent.copy(.1f)), contentAlignment = Alignment.Center) {
        if (image != null) AsyncImage(image, null, Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
        else Icon(Icons.Outlined.Widgets, null, tint = accent)
    }
}

internal fun Modifier.appMessageAction(c: ChatController, m: ChatMessage, launch: () -> Unit): Modifier =
    if (c.preview || c.selected.isNotEmpty()) this else combinedClickable(
        onLongClick = { c.focused = m },
        onDoubleClick = { if (c.canReact) c.react(m, "❤️") },
        onClick = launch
    )

@Composable
internal fun WebxdcBubble(c: ChatController, m: ChatMessage, content: WebxdcContent, color: Color) {
    val apps = LocalMiniApps.current
    val info = content.info
    Column(Modifier.width(262.dp).padding(vertical = 3.dp).clip(RoundedCornerShape(10.dp))
        .appMessageAction(c, m) { apps.open(m, content) }) {
        Row(Modifier.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            AppIcon(content.icon, Modifier.size(48.dp))
            Column(Modifier.weight(1f)) {
                Text(info.title, fontWeight = FontWeight.SemiBold, fontSize = 16.sp, color = color, maxLines = 3,
                    overflow = TextOverflow.Ellipsis)
                val details = info.summary?.takeIf { it.isNotBlank() } ?: info.name.takeIf { it != info.title }
                if (details != null) Text(details, fontSize = 14.sp, color = color.copy(.72f), maxLines = 4,
                    overflow = TextOverflow.Ellipsis)
            }
        }
        Text(s(R.string.d_open), Modifier.fillMaxWidth().background(accent.copy(.12f), RoundedCornerShape(9.dp))
            .padding(vertical = 9.dp), color = messageAction, fontSize = 15.sp, fontWeight = FontWeight.Medium,
            textAlign = androidx.compose.ui.text.style.TextAlign.Center)
    }
}
