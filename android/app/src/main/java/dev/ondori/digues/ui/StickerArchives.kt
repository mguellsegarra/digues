package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.*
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
import kotlinx.coroutines.flow.firstOrNull
import dev.ondori.digues.R
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.ui.res.pluralStringResource
import dev.ondori.digues.media.*
import java.io.File

@Composable
internal fun InspectSticker(c: ChatController, m: ChatMessage, clip: ChatClip? = null, close: () -> Unit) {
    val file = (clip?.file ?: c.media[m.id])?.takeIf { it.account == c.account }
    key(c.key, m.id, file) { StickerDetails(c, m, file, clip, close) }
}

@Composable
private fun StickerDetails(c: ChatController, m: ChatMessage, file: MediaFile?, clip: ChatClip?, close: () -> Unit) {
    val store = c.store
    val index = store.stickers.index(c.account)
    val title = remember(m.fileName) {
        m.fileName?.split("__", limit = 3)?.takeIf { it.size == 3 }?.firstOrNull()?.let(StickerFiles::title)
    }
    var selecting by remember { mutableStateOf(false) }
    var owner by remember { mutableStateOf<Sticker?>(null) }
    var ref by remember { mutableStateOf<StickerRef?>(null) }
    var archive by remember { mutableStateOf<ChatMessage?>(null) }
    var open by remember { mutableStateOf(false) }
    var request by remember { mutableStateOf(false) }
    var attempt by remember { mutableIntStateOf(0) }
    var progress by remember { mutableStateOf<PackProgress?>(null) }
    var checking by remember { mutableStateOf(file != null) }
    LaunchedEffect(Unit) {
        if (file == null) return@LaunchedEffect
        val owned = optional { store.stickers.owned(c.account, file) }
        if (owned != null) {
            owner = owned
            checking = false
            return@LaunchedEffect
        }
        val origin = if (file.tgs) withContext(Dispatchers.IO) { optional {
            StickerRef.parse(AnimatedStickers.read(file.path))
        } } else null
        if (origin != null || title != null) archive = optional {
            store.stickers.archiveMessages(c.account, StickerFiles::pack).firstOrNull { entry ->
                val manifest = optional { store.stickers.archives.read(StickerSource(c.account, entry)).manifest }
                manifest?.matches(origin, title) == true
            }
        }
        ensureActive()
        ref = origin
        checking = false
    }
    val held = owner
    val bot = ref?.bot
    val state = progress
    val pack = (state as? PackProgress.Ready)?.message ?: archive
    LaunchedEffect(attempt) {
        val origin = ref ?: return@LaunchedEffect
        if (attempt == 0 || origin.bot == null || selecting) return@LaunchedEffect
        RemoteStickerPack(c.account, origin, title).receive(store.client, store.events,
            active = { store.accountId == c.account && !selecting },
            manifest = { store.stickers.archives.read(StickerSource(c.account, it)).manifest }) {
            progress = it
        }
    }
    when {
        selecting -> PackDestination(c.account, title, { selecting = false }) { name ->
            if (file != null) store.action(R.string.d_can_t_add_stickers) {
                store.stickers.add(c.account, name, listOf((m.fileName ?: File(file.path).name) to File(file.path)))
                close()
            }
        }
        (open || state is PackProgress.Ready) && pack != null -> StickerArchiveSheet(c.account, pack, close, c)
        else -> Sheet(close) {
            val name = held?.pack ?: title ?: ref?.pack ?: s(R.string.d_sticker)
            Text(name, Modifier.align(Alignment.CenterHorizontally).padding(horizontal = 16.dp, vertical = 5.dp),
                fontSize = 20.sp, fontWeight = FontWeight.SemiBold, color = ink)
            if (held != null) {
                var peek by remember { mutableStateOf<Sticker?>(null) }
                StickerGrid(index?.packs?.get(held.pack).orEmpty(), Modifier.fillMaxWidth().heightIn(max = 360.dp),
                    select = { if (c.canCompose) { c.sendSticker(it); close() } else peek = it },
                    preview = { peek = it })
                peek?.let { StickerPeek(it, { peek = null }, if (c.canCompose) ({ item ->
                    c.sendSticker(item); close()
                }) else null, editable = true) }
            } else if (file != null) Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())) {
                MediaImage(file, Modifier.align(Alignment.CenterHorizontally).size(192.dp), crop = false)
                if (checking) {
                    PackLoading(R.string.d_loading_pack)
                    return@Column
                }
                if (clip != null && c.canCompose) ActionRow(s(R.string.d_send), Icons.AutoMirrored.Outlined.Send) {
                    c.sendFromChats(clip)
                    close()
                }
                when (state) {
                    is PackProgress.Waiting -> if (state.late) {
                        Hint(s(R.string.d_this_is_taking_a_while_the_pack_will_arrive_in_your_chat_with_arg, state.name))
                        ActionRow(s(R.string.d_open_bot_chat), Icons.Outlined.ChatBubbleOutline) {
                            if (store.accountId == state.key.accountId) store.pendingChat = state.key
                            close()
                        }
                    } else PackLoading(R.string.d_loading_pack)
                    PackProgress.Connecting -> PackLoading(R.string.d_connecting)
                    is PackProgress.Failed -> {
                        Hint(s(state.message))
                        ActionRow(s(R.string.d_try_again), Icons.Outlined.Refresh, bot?.address) { attempt++ }
                    }
                    else -> if (pack != null || bot != null) ActionRow(s(R.string.d_get_full_pack), Icons.Outlined.Collections,
                        if (pack == null) bot?.address else pack.senderName) {
                        if (pack != null) open = true else request = true
                    }
                }
                ActionRow(s(R.string.d_add_this_sticker), Icons.Outlined.AddCircleOutline) {
                    progress = null
                    attempt = 0
                    selecting = true
                }
            } else Hint(s(R.string.d_couldn_t_load_these_stickers_the_pack_may_be_damaged))
        }
    }
    if (request && bot != null) Confirm(s(R.string.android_bot_request, bot.address), s(R.string.d_request),
        { request = false }, s(R.string.d_to_load_the_full_pack_digues_will_connect_to_arg, bot.address)) {
        request = false
        attempt++
    }
}

@Composable
private fun PackLoading(label: Int) {
    Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        CircularProgressIndicator(Modifier.size(24.dp), color = accent, strokeWidth = 2.dp)
        Text(s(label), fontSize = 16.sp, color = ink)
    }
}

@Composable
internal fun StickerArchiveSheet(account: Long, m: ChatMessage, close: () -> Unit, chat: ChatController? = null) {
    val library = LocalStore.current.stickers
    val source = StickerSource(account, m)
    var data by remember(source) { mutableStateOf(library.archives.warm(source)) }
    var failed by remember(source) { mutableStateOf(false) }
    LaunchedEffect(source) {
        data = optional {
            library.load(account)
            library.archives.read(source)
        }
        failed = data == null
    }
    Sheet(close) {
        val catalog = data?.catalog
        val manifest = data?.manifest
        when {
            manifest != null -> InstallPack(account, m, manifest, chat, close)
            catalog != null -> CatalogRows(account, m, catalog, chat)
            failed -> Hint(s(R.string.d_couldn_t_load_these_stickers_the_pack_may_be_damaged))
            else -> Box(Modifier.fillMaxWidth().then(if (StickerFiles.catalog(m.fileName))
                Modifier.fillMaxHeight(.82f) else Modifier.height(220.dp))) { Busy() }
        }
    }
}

@Composable
internal fun InstallPack(account: Long, m: ChatMessage, pack: PackManifest, chat: ChatController?, close: () -> Unit) {
    val store = LocalStore.current
    val prefs = store.options.profile(account)
    val installed = store.stickers.index(account)?.ready(pack) == true
    val update = pack.update(prefs, m.chatId)
    var installing by remember { mutableStateOf(false) }
    var selected by remember { mutableStateOf<Sticker?>(null) }
    val size = pack.entries.size
    Text(pack.name, Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp), fontSize = 20.sp,
        fontWeight = FontWeight.SemiBold, color = ink)
    LazyVerticalGrid(GridCells.Adaptive(74.dp), Modifier.heightIn(max = 340.dp).fillMaxWidth(), contentPadding = PaddingValues(8.dp)) {
        items(pack.entries, key = { it.name }) { item ->
            PreviewSticker(account, m, item.path, Modifier.aspectRatio(1f).padding(5.dp), name = item.name) { media ->
                selected = Sticker(pack.name, item.emoji, item.name, media)
            }
        }
    }
    val label = when {
        update -> pluralStringResource(R.plurals.d_update_count_stickers, size, size)
        installed -> s(R.string.d_stickers_added)
        else -> pluralStringResource(R.plurals.d_add_count_stickers, size, size)
    }
    Primary(label, Modifier.padding(horizontal = 16.dp, vertical = 10.dp).fillMaxWidth(), busy = installing,
        enabled = !installing && (update || !installed)) {
        installing = true
        store.action(R.string.d_can_t_add_stickers) {
            try {
                store.stickers.install(account, m.chatId, requireNotNull(m.file), pack)
                close()
            } finally { installing = false }
        }
    }
    selected?.let { item ->
        val existing = store.stickers.index(account)?.lookup?.get(item.key)
        if (existing != null) StickerPeek(existing, { selected = null },
            send = if (chat?.canCompose == true) ({ value -> chat.sendSticker(value); close() }) else null)
        else Sheet({ selected = null }) {
            MediaImage(item.file, Modifier.align(Alignment.CenterHorizontally).size(212.dp), crop = false)
            if (chat?.canCompose == true) ActionRow(s(R.string.d_send_sticker), Icons.Outlined.NearMe) {
                chat.sendSticker(item)
                close()
            }
            ActionRow(s(R.string.d_add_this_sticker), Icons.Outlined.AddCircleOutline) {
                store.action(R.string.d_can_t_add_stickers) {
                    store.stickers.add(account, item.pack, listOf(item.filename to File(item.file.path)))
                    selected = null
                }
            }
        }
    }
}

@Composable
internal fun PreviewSticker(
    account: Long, message: ChatMessage, path: String, modifier: Modifier,
    peek: ((MediaFile) -> Unit)? = null, name: String = path, select: ((MediaFile) -> Unit)? = null
) {
    val archives = LocalStore.current.stickers.archives
    val asset = StickerAsset(StickerSource(account, message), path, name)
    key(asset) {
        var file by remember { mutableStateOf(archives.warm(asset)) }
        var failed by remember { mutableStateOf(false) }
        LaunchedEffect(asset) {
            file = optional { archives.image(asset) }
            failed = file == null
        }
        val sticker = file
        if (sticker == null) Box(modifier, contentAlignment = Alignment.Center) {
            if (failed) Icon(Icons.Outlined.BrokenImage, s(R.string.d_couldn_t_load_these_stickers_the_pack_may_be_damaged),
                Modifier.size(24.dp), tint = secondary)
            else Spacer(Modifier.fillMaxSize(.78f).clip(RoundedCornerShape(14.dp)).background(secondary.copy(.08f)))
        } else MediaImage(sticker, modifier.then(when {
            select == null -> Modifier
            peek == null -> Modifier.combinedClickable(onClick = { select(sticker) }, onLongClick = { select(sticker) })
            else -> Modifier.combinedClickable(onClick = { select(sticker) }, onLongClick = { peek(sticker) })
        }), max = 320, crop = false, label = s(R.string.d_sticker))
    }
}

internal fun MiniApps.openArchive(nav: Navigator, chat: ChatController, message: ChatMessage) {
    val source = nav.current
    chat.store.action(R.string.d_couldn_t_load_apps) {
        val content = chat.store.webxdc.load(chat.message(message.id))
        if (chat.store.accountId == chat.account && source == nav.current) open(message, content)
    }
}

@Composable
internal fun StickerArchiveBubble(c: ChatController, m: ChatMessage, ink: Color) {
    val catalog = StickerFiles.catalog(m.fileName)
    val source = StickerSource(c.account, m)
    val archives = c.store.stickers.archives
    val nav = LocalNav.current
    val apps = LocalMiniApps.current
    val stamp = c.media[m.id]?.modified
    var data by remember(source, stamp) { mutableStateOf(archives.warm(source)?.takeIf { stamp == null || stamp == it.modified }) }
    var failed by remember(source, stamp) { mutableStateOf(false) }
    LaunchedEffect(source, stamp) {
        data = optional { archives.read(source) }
        failed = data == null
    }
    val pack = data?.manifest
    val cover = pack?.cover
    val asset = cover?.let { StickerAsset(source, it.path, it.name) }
    val image by key(asset) {
        produceState(asset?.let(archives::warm)) {
            if (asset != null) value = optional { archives.image(asset).takeIf { MediaCache.animation(it) != null } }
        }
    }
    val checked = pack != null && c.store.stickers.index(c.account)?.ready(pack) == true
    val update = pack?.update(c.store.options.profile(c.account), m.chatId) == true
    val open = catalog || failed
    val subtitle = when {
        pack != null -> pluralStringResource(R.plurals.d_count_stickers, pack.entries.size, pack.entries.size)
        data?.catalog != null -> s(R.string.d_count_packs, requireNotNull(data?.catalog).entries.size)
        catalog -> s(R.string.d_catalog)
        else -> s(R.string.d_sticker_pack)
    }
    val label = when {
        open -> R.string.d_open
        update -> R.string.d_update
        checked -> R.string.d_added
        else -> R.string.d_add_stickers
    }
    Column(Modifier.width(262.dp).clip(RoundedCornerShape(10.dp)).appMessageAction(c, m) {
        if (failed) apps.openArchive(nav, c, m) else c.inspectingSticker = m
    }.padding(vertical = 3.dp)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 66.dp).padding(vertical = 5.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            val animated = image
            if (animated != null) MediaImage(animated, Modifier.size(56.dp), max = 320, crop = false)
            else Icon(if (catalog) Icons.Outlined.Storefront else Icons.AutoMirrored.Outlined.StickyNote2, null,
                Modifier.size(56.dp).background(messageAction.copy(.13f), CircleShape).padding(13.dp), tint = messageAction)
            Column(Modifier.weight(1f)) {
                Text(m.fileName.orEmpty().substringBeforeLast('.').substringBeforeLast(".stickers").substringBeforeLast(".catalog"),
                    color = ink, fontWeight = FontWeight.Medium, fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(subtitle, fontSize = 14.sp, color = ink.copy(.72f), maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        Text(s(label), Modifier.fillMaxWidth().background(messageAction.copy(.12f), RoundedCornerShape(9.dp))
            .padding(vertical = 9.dp), color = messageAction, fontSize = 15.sp, fontWeight = FontWeight.Medium,
            textAlign = androidx.compose.ui.text.style.TextAlign.Center)
    }
}
