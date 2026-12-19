package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.animation.core.tween
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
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
import kotlinx.coroutines.flow.toList
import dev.ondori.digues.R
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import dev.ondori.digues.media.*
import androidx.compose.runtime.saveable.rememberSaveable

@Composable
internal fun StickerSettings(showGifSettings: Boolean) {
    val nav = LocalNav.current
    val store = LocalStore.current
    val id = nav.accountId
    val library = store.stickers.index(id)
    val profile = store.options.profile(id)
    val order = library?.order(profile).orEmpty()
    var active by rememberSaveable(id) { mutableStateOf<String?>(null) }
    var editing by rememberSaveable(id) { mutableStateOf(false) }
    var chosen by rememberSaveable(id) { mutableStateOf(emptyList<String>()) }
    var removing by remember(id) { mutableStateOf<StickerBatch?>(null) }
    val scope = rememberCoroutineScope()
    var processing by remember(id) { mutableStateOf(false) }
    val selection = order.filter { it in chosen }
    fun finishSelection() {
        editing = false
        chosen = emptyList()
    }
    fun select(title: String) {
        editing = true
        chosen = if (title in chosen) chosen - title else chosen + title
    }
    BackHandler(enabled = editing) { if (!processing) finishSelection() }
    var sources by remember(id) { mutableStateOf(false) }
    var naming by remember(id) { mutableStateOf<List<StickerInput>?>(null) }
    var summary by remember(id) { mutableStateOf<StickerImport?>(null) }
    var picking by rememberSaveable { mutableStateOf<Long?>(null) }
    var pickedPack by rememberSaveable { mutableStateOf<String?>(null) }
    var installing by remember { mutableStateOf(false) }
    var showEmoji by remember { mutableStateOf(false) }
    var catalog by remember { mutableStateOf<ChatMessage?>(null) }
    var catalogs by remember { mutableStateOf<List<ChatMessage>?>(null) }
    var failure by remember { mutableStateOf(false) }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(id, retry) {
        failure = false
        failure = optional { store.stickers.load(id) } == null
        catalogs = optional { store.stickers.archiveMessages(id, StickerFiles::catalog).toList() }
    }
    val imported = s(R.string.d_imported)
    fun runImport(block: suspend () -> Unit) {
        if (installing || id != store.accountId || store.changing) return
        installing = true
        store.action(R.string.d_can_t_add_stickers) {
            try {
                block()
            } finally { installing = false }
        }
    }
    suspend fun add(files: List<StickerInput>, pack: String, keepPacks: Boolean) {
        val result = store.stickers.importFiles(id, files, pack, keepPacks)
        if (store.accountId != id) return
        if (result.added + result.existing == 0) throw UserError(R.string.d_can_t_add_stickers)
        summary = result
    }
    fun receive(folder: Uri? = null, files: List<Uri> = emptyList()) {
        val owner = picking
        val destination = pickedPack
        picking = null
        pickedPack = null
        if (owner != id || (folder == null && files.isEmpty())) return
        runImport {
            val resolver = store.app.contentResolver
            val inputs = if (folder != null) resolver.stickerFolder(folder) else resolver.stickerFiles(files)
            if (store.accountId != id || store.changing) return@runImport
            val archive = inputs.singleOrNull()?.takeIf { it.name.endsWith(".xdc", true) || it.name.endsWith(".zip", true) }
            when {
                archive != null -> {
                    val file = store.app.copyFile(archive.uri, 32L shl 20).file
                    try {
                        val manifest = withContext(Dispatchers.IO) { AppArchive.open(file.path, PackManifest::read) }
                        store.stickers.install(id, 0, file.path, manifest)
                        if (store.accountId == id) active = manifest.name
                    } finally { withContext(NonCancellable + Dispatchers.IO) { file.delete() } }
                }
                destination != null -> add(inputs, destination, false)
                folder != null || inputs.all { it.name.split("__", limit = 3).size == 3 } -> add(inputs, imported, true)
                else -> naming = inputs
            }
        }
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { receive(files = it) }
    val folderPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { receive(folder = it) }
    fun pick() {
        if (!installing && picking == null) sources = true
    }
    fun launch(folder: Boolean) {
        sources = false
        picking = id
        pickedPack = active
        try {
            if (folder) folderPicker.launch(null) else picker.launch(arrayOf("*/*"))
        } catch (_: android.content.ActivityNotFoundException) {
            picking = null
            pickedPack = null
            store.error = R.string.d_can_t_add_stickers
        }
    }
    Column(Modifier.fillMaxSize().background(colors.background)) {
        if (editing) {
            val count = selection.size
            val title = if (count > 0) pluralStringResource(R.plurals.d_count_selected, count, count) else s(R.string.d_my_stickers)
            Header(title, { if (!processing) finishSelection() }) {
                Tool(Icons.Outlined.Share, R.string.d_share, Modifier.width(54.dp), enabled = !processing && count > 0) {
                    val batch = StickerBatch(requireNotNull(library), selection)
                    processing = true
                    scope.launch {
                        try {
                            val intent = store.stickers.prepareShare(batch)
                            if (store.accountId == id && !store.changing) store.launchFileIntent(intent)
                        } catch (e: CancellationException) {
                            throw e
                        } catch (e: Exception) {
                            if (store.accountId == id) store.alert = e.errorText(R.string.d_can_t_share)
                        } finally { processing = false }
                    }
                }
                Tool(Icons.Outlined.DeleteOutline, R.string.d_delete, Modifier.width(54.dp), tint = colors.error,
                    enabled = !processing && count > 0) { removing = StickerBatch(requireNotNull(library), selection) }
            }
        } else Header(s(R.string.d_stickers_and_gifs), nav::back) {
            if (order.isNotEmpty()) Tool(Icons.Outlined.Edit, R.string.d_edit, enabled = !installing) { editing = true }
            Tool(Icons.Outlined.Add, R.string.d_import_stickers, enabled = !installing) { pick() }
        }
        val scroll = rememberLazyListState(if (showGifSettings) Int.MAX_VALUE else 0)
        val list = if (editing) rememberLazyListState(order.indexOf(selection.firstOrNull()).coerceAtLeast(0)) else scroll
        val haptic = LocalHapticFeedback.current
        val drag = if (!editing || order.size < 2 || processing) null else remember(id, list, order, haptic) {
            RowOrder(id, list, order, 0, { haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove) }) { after ->
                val latest = store.stickers.index(id)
                val prefs = store.options.profile(id)
                if (latest == null || latest.order(prefs) != order || store.accountId != id || store.changing) false
                else {
                    store.updateProfile(id) { latest.reordered(it, after) }
                    true
                }
            }
        }
        LaunchedEffect(drag, drag?.moving) { if (drag?.moving != null) drag.autoScroll() }
        val motion = !store.power.reduceMotion
        if (processing) LinearProgressIndicator(Modifier.fillMaxWidth())
        LazyColumn(Modifier.fillMaxSize().navigationBarsPadding(), list, contentPadding = PaddingValues(bottom = 24.dp)) {
            if (!editing) item(0) {
                Column {
                    Section {
                        ToggleRow(s(R.string.d_autoplay_gifs), store.power.gifs, Icons.Outlined.GifBox, enabled = !store.power.active) { v -> store.update { it.copy(autoPlay = v) } }
                        ToggleRow(s(R.string.d_sticker_animations), store.power.stickers, Icons.Outlined.Animation, enabled = !store.power.active) { v ->
                            store.update { it.copy(animateStickers = v) }
                        }
                        val large = store.options.largeEmoji
                        ToggleRow(s(R.string.d_large_emoji), large, Icons.Outlined.SentimentSatisfiedAlt,
                            s(R.string.d_show_emoji_only_messages_bigger)) { value -> store.update { it.copy(largeEmoji = value) } }
                        ActionRow(s(R.string.d_animated_emoji), Icons.Outlined.Mood,
                            profile.animatedEmoji?.takeIf { large } ?: s(R.string.d_off),
                            modifier = Modifier.alpha(if (large) 1f else .5f).clickable(enabled = large) { showEmoji = true })
                    }
                    Section(s(R.string.d_my_stickers)) {
                        if (failure) ActionRow(s(R.string.d_try_again), Icons.Outlined.Refresh) { retry++ }
                        if (installing) LinearProgressIndicator(Modifier.fillMaxWidth())
                    }
                }
            }
            itemsIndexed(drag?.preview ?: order, key = { _, title -> title }) { i, title ->
                val modifier = when {
                    drag?.moving?.id == title -> Modifier.draggedRow(drag, title)
                    !motion -> Modifier
                    else -> Modifier.animateItem(placementSpec = tween(180, easing = EaseOut))
                }
                PackLine(title, library?.packs?.get(title).orEmpty(), modifier.moveRow(drag, title),
                    editing, title in selection, drag != null, i > 0, !processing && !installing,
                    open = { active = title }, toggle = { select(title) })
            }
            if (!editing) item(1) {
                Column {
                    Column(Modifier.fillMaxWidth().background(colors.surface)) {
                        ActionRow(s(R.string.d_import_stickers), Icons.Outlined.AddCircleOutline) { pick() }
                        if (profile.recentStickers.isNotEmpty()) ActionRow(s(R.string.d_clear_recently_used), Icons.Outlined.History) {
                            store.updateProfile(id) { it.copy(recentStickers = emptyList()) }
                        }
                    }
                    Hint(s(R.string.d_to_keep_a_sticker_touch_and_hold_it_in_a_chat_and_choose_add_to_sticke_6ae3743e))
                    if (!catalogs.isNullOrEmpty()) Section(s(R.string.d_catalog)) {
                        for (message in catalogs.orEmpty().distinctBy { it.chatId }) {
                            ActionRow(message.senderName, Icons.Outlined.Storefront, message.fileName) { catalog = message }
                        }
                    }
                    Section(s(R.string.d_gif_search)) {
                        SecretSetting("klipy", s(R.string.d_klipy_api_key))
                        SecretSetting("giphy", s(R.string.d_giphy_api_key))
                    }
                    Hint(s(R.string.android_inline_search))
                }
            }
        }
    }
    removing?.let { batch ->
        val title = if (batch.packs.size == 1) s(R.string.d_delete_sticker_pack)
            else s(R.string.d_delete_count_sticker_packs, batch.packs.size)
        Confirm(title, s(R.string.d_delete), { removing = null }, batch.packs.joinToString("\n"), true) {
            processing = true
            store.action {
                try {
                    store.stickers.remove(batch)
                    finishSelection()
                } finally { processing = false }
            }
        }
    }
    if (showEmoji) Sheet({ showEmoji = false }) {
        val supported = library?.animationPacks(profile.animatedEmoji).orEmpty()
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())) {
            for (name in listOf<String?>(null) + supported) {
                val picked = name == profile.animatedEmoji
                ActionRow(name ?: s(R.string.d_off), if (picked) Icons.Outlined.Check else null,
                    modifier = Modifier.semantics { selected = picked }) {
                    store.updateProfile(id) { it.copy(animatedEmoji = name) }
                    showEmoji = false
                }
            }
            Hint(s(if (supported.isEmpty()) R.string.d_no_sticker_pack_supports_animated_emoji_yet_compatible_packs_appear_he_ebfa73dc
                else R.string.d_single_emoji_messages_show_as_a_sticker_from_the_pack_you_choose_other_e29e6cd4))
        }
    }
    active?.let { name ->
        PackEditor(id, name, { active = null }, { active = it }, { pick() })
    }
    if (sources) Sheet({ sources = false }) {
        Text(s(R.string.d_import_stickers), Modifier.padding(horizontal = 18.dp, vertical = 10.dp), fontSize = 20.sp,
            color = ink, fontWeight = FontWeight.SemiBold)
        Section {
            ActionRow(s(R.string.d_files), Icons.AutoMirrored.Outlined.InsertDriveFile) { launch(false) }
            ActionRow(s(R.string.d_folders), Icons.Outlined.FolderOpen) { launch(true) }
        }
    }
    naming?.let { files ->
        PackDestination(id, imported, { naming = null }) { name ->
            naming = null
            runImport { add(files, name, true) }
        }
    }
    summary?.let { result ->
        val count = pluralStringResource(R.plurals.d_count_sticker_inflect_true_added, result.added, result.added)
        AlertDialog(onDismissRequest = { summary = null }, containerColor = colors.surface,
            title = { Text(s(R.string.d_import_stickers), fontSize = 20.sp, fontWeight = FontWeight.SemiBold) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(count, color = ink)
                    for ((key, number) in listOf(R.string.android_stickers_present to result.existing,
                        R.string.android_stickers_skipped to result.skipped)) if (number > 0) {
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text(s(key), Modifier.weight(1f), color = secondary)
                            Text(number.toString(), color = ink, fontWeight = FontWeight.Medium)
                        }
                    }
                }
            },
            confirmButton = { TextButton(onClick = { summary = null }) { Text(s(R.string.d_ok)) } })
    }
    catalog?.let { StickerArchiveSheet(id, it, { catalog = null }) }
}

@Composable
private fun PackLine(
    title: String, entries: List<Sticker>, modifier: Modifier, editing: Boolean, checked: Boolean,
    grip: Boolean, divider: Boolean, enabled: Boolean, open: () -> Unit, toggle: () -> Unit
) {
    Column(modifier.fillMaxWidth().background(colors.surface)) {
        if (divider) HorizontalDivider(Modifier.padding(start = 71.dp), thickness = Dp.Hairline, color = colors.outlineVariant)
        Row(Modifier.fillMaxWidth()
            .background(if (checked) accent.copy(.08f) else Color.Transparent)
            .semantics { if (editing) selected = checked }
            .combinedClickable(enabled = enabled, onLongClick = toggle, onClick = if (editing) toggle else open)
            .heightIn(min = 58.dp).padding(start = 13.dp, end = 5.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(40.dp)) {
                entries.firstOrNull()?.let { MediaImage(it.file, Modifier.fillMaxSize(), 148, crop = false, animate = false) }
                if (editing) MessageCheck(checked, Modifier.align(Alignment.BottomEnd).offset(5.dp, 4.dp))
            }
            Column(Modifier.weight(1f).padding(start = 18.dp, end = 12.dp, top = 8.dp, bottom = 8.dp)) {
                Text(title, fontSize = 16.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold,
                    color = ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(pluralStringResource(R.plurals.d_count_stickers, entries.size, entries.size),
                    fontSize = 13.sp, lineHeight = 18.sp, color = secondary)
            }
            if (grip) Icon(painterResource(R.drawable.list_reorder), s(R.string.d_reorder),
                Modifier.padding(horizontal = 12.dp).size(23.dp), tint = secondary)
        }
    }
}

@Composable
internal fun SecretSetting(key: String, title: String, onSaved: () -> Unit = {}) {
    val store = LocalStore.current
    var showing by remember(key) { mutableStateOf<String?>(null) }
    var hasKey by remember(key) { mutableStateOf<Boolean?>(null) }
    var attempt by remember(key) { mutableIntStateOf(0) }
    var failed by remember(key, attempt) { mutableStateOf(false) }
    LaunchedEffect(key, attempt) {
        hasKey = optional { !store.secrets.get(key).isNullOrEmpty() }
        failed = hasKey == null
    }
    val scope = rememberCoroutineScope()
    var opening by remember(key) { mutableStateOf(false) }
    val detail = when {
        failed -> s(R.string.d_retry)
        hasKey == true -> "••••••••"
        else -> null
    }
    ActionRow(title, Icons.Outlined.Key, detail) {
        if (failed) attempt++
        else if (!opening && showing == null) scope.launch {
            opening = true
            try {
                val value = optional { store.secrets.get(key).orEmpty() }
                if (value == null) { hasKey = null; failed = true } else showing = value
            } finally { opening = false }
        }
    }
    showing?.let { current ->
        var saving by remember(current) { mutableStateOf(false) }
        StringPrompt(title, current, { if (!saving) showing = null }, secret = true,
            valid = { !saving && it != current && it.all { c -> c.code in 32..126 } }) { text ->
            if (!saving) {
                saving = true
                store.action(R.string.d_couldn_t_save) {
                    try {
                        store.secrets.replaceSecret(key, current, text)
                        hasKey = text.isNotEmpty()
                        showing = null
                        onSaved()
                    } finally { saving = false }
                }
            }
        }
    }
}

@Composable
internal fun PackEditor(account: Long, pack: String, close: () -> Unit, rename: (String) -> Unit, add: () -> Unit) {
    val store = LocalStore.current
    val index = store.stickers.index(account)
    val items = index?.packs?.get(pack).orEmpty()
    var removing by remember { mutableStateOf(false) }
    var naming by remember { mutableStateOf(false) }
    var peek by remember { mutableStateOf<Sticker?>(null) }
    LaunchedEffect(index) { if (index != null && items.isEmpty()) close() }
    Sheet(close) {
        Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(pack, Modifier.weight(1f), fontSize = 20.sp, color = ink, fontWeight = FontWeight.SemiBold)
            Tool(Icons.Outlined.Add, R.string.d_add_stickers, onClick = add)
            Tool(Icons.Outlined.Edit, R.string.d_rename_pack) { naming = true }
            Tool(Icons.Outlined.DeleteOutline, R.string.d_delete, tint = colors.error) { removing = true }
        }
        val chosen = store.options.profile(account).animatedEmoji
        if (pack in index?.animationPacks(chosen).orEmpty()) {
            ToggleRow(s(R.string.d_use_for_animated_emoji), chosen == pack, enabled = store.options.largeEmoji) { use ->
                store.updateProfile(account) { it.copy(animatedEmoji = pack.takeIf { use }) }
            }
        }
        StickerGrid(items, Modifier.heightIn(max = 410.dp).fillMaxWidth(), { peek = it }, { peek = it }, editor = true)
    }
    peek?.let { StickerPeek(it, { peek = null }, editable = true) }
    if (naming) StringPrompt(s(R.string.d_rename_pack), pack, { naming = false }, valid = {
        StickerFiles.title(it) != null && it !in index?.packs.orEmpty()
    }) { title ->
        store.action { store.stickers.rename(account, pack, title); naming = false; rename(title) }
    }
    if (removing) Confirm(s(R.string.d_delete_sticker_pack), s(R.string.d_delete), { removing = false }, pack, true) {
        store.action { store.stickers.rename(account, pack, null); close() }
    }
}

@Composable
internal fun PackDestination(account: Long, suggested: String?, close: () -> Unit, choose: (String) -> Unit) {
    val store = LocalStore.current
    val library = store.stickers.index(account)
    val prefs = store.options.profile(account)
    var title by remember { mutableStateOf<String?>(null) }
    Sheet(close) {
        Text(s(R.string.d_add_to_stickers), Modifier.padding(horizontal = 18.dp, vertical = 10.dp), fontSize = 20.sp,
            color = ink, fontWeight = FontWeight.SemiBold)
        Column(Modifier.heightIn(max = 400.dp).verticalScroll(rememberScrollState())) {
            ActionRow(s(R.string.d_new_pack), Icons.Outlined.AddCircleOutline) { title = suggested.orEmpty() }
            for (pack in library?.order(prefs).orEmpty()) {
                ActionRow(pack, Icons.AutoMirrored.Outlined.StickyNote2) { choose(pack) }
            }
        }
    }
    title?.let { current ->
        StringPrompt(s(R.string.d_create_pack), current, { title = null }, s(R.string.d_pack_name),
            valid = { StickerFiles.title(it) != null && it !in library?.packs.orEmpty() }, save = choose)
    }
}
