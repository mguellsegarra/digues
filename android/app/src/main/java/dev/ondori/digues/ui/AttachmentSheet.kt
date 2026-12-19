package dev.ondori.digues.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import dev.ondori.digues.R
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import dev.ondori.digues.media.*

internal data class AttachmentTab(val id: String, val label: Int, val icon: ImageVector, val pin: AppPin? = null)

private val attachmentTabs = listOf(
    AttachmentTab("photo", R.string.d_gallery, Icons.Outlined.Image),
    AttachmentTab("file", R.string.d_file, Icons.Outlined.Description),
    AttachmentTab("contact", R.string.d_contact, Icons.Outlined.PersonOutline),
    AttachmentTab("location", R.string.d_location, Icons.Outlined.Place),
    AttachmentTab("app", R.string.d_app, Icons.Outlined.Widgets)
)

internal fun attachmentTabs(pins: List<AppPin>, polling: Boolean = false): List<AttachmentTab> {
    val pinned = pins.filter(AppPin::valid).toMutableList()
    if (polling && pinned.none { it.isPoll }) pinned.add(AppPin.poll)
    val tabs = attachmentTabs.toMutableList()
    for ((i, pin) in pinned.withIndex()) {
        val item = if (pin.isPoll) AttachmentTab("poll", R.string.d_poll, Icons.Outlined.Poll, pin)
            else AttachmentTab(pin.tab, R.string.d_app, Icons.Outlined.Widgets, pin)
        if (i == 0) tabs.add(tabs.indexOfFirst { it.id == "contact" } + 1, item) else tabs.add(item)
    }
    return tabs
}

@Composable
internal fun AttachmentTab.title() = pin?.takeUnless { it.isPoll }?.name ?: s(label)

@Composable
internal fun AttachmentSheet(draft: AttachmentDraft) {
    val c = draft.c
    DisposableEffect(draft) { onDispose { draft.close() } }
    if (draft.pasted && draft.extras.isEmpty() && draft.busy) {
        BackHandler(onBack = draft::close)
        return
    }
    val (gallery, askForGallery) = rememberGallery(draft)
    val pins = c.store.options.profile(c.account).pins
    val entries = remember(pins, draft.tab == "poll") { attachmentTabs(pins, draft.tab == "poll") }
    val combined = remember(gallery.page, gallery.album, draft.extras.toList()) {
        val photos = gallery.page?.items.orEmpty()
        if (gallery.album == null) (draft.extras + photos).distinctBy { it.uri } else photos
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia()) { list ->
        draft.import(list, draft.tab == "file", false)
    }
    val files = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { list ->
        draft.import(list, true, false)
    }
    val preview = draft.preview
    if (draft.camera) {
        Box(Modifier.fillMaxSize().overlayInput()) {
            CameraCapture(c.account, { draft.camera = false }) {
                draft.add(it)
                draft.camera = false
                draft.preview = it
            }
        }
        return
    }
    if (preview != null) {
        val candidates = if (draft.onlySelected || draft.tab == "file") draft.selected.toList() else combined
        val pages = if (candidates.any { it.uri == preview.uri }) candidates else listOf(preview)
        Box(Modifier.fillMaxSize().overlayInput()) { AttachmentPreview(draft, preview, pages) }
        return
    }
    val current = entries.firstOrNull { it.id == draft.tab } ?: entries.first()
    val count = draft.selected.size
    if (gallery.access != GalleryAccess.None && gallery.page == null && !gallery.failure && current.id == "photo" && combined.isEmpty()) return
    AttachmentWindow(current.title(), draft::close) { dismiss ->
        AttachmentHeader(draft, current.id, current.title(), gallery, dismiss,
            choosePhoto = { picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo)) },
            chooseFile = { files.launch(arrayOf("*/*")) })
        val viewport = viewportSize()
        val density = LocalDensity.current
        val width = with(density) { viewport.width.coerceAtMost(640.dp).roundToPx() }
        val showCamera = current.id == "photo" && !draft.onlySelected && gallery.album == null
        val selectionOnly = draft.onlySelected || current.id == "file"
        val limited = !selectionOnly && current.id == "photo" && gallery.access == GalleryAccess.Selected
        val list = if (selectionOnly) draft.selected.toList() else combined
        val layout = remember(width, density, viewport, list.size, showCamera) {
            GalleryLayout(width, density.density, viewport.width > viewport.height, list.size, showCamera)
        }
        val tall = viewport.height * .62f
        val standard = viewport.height * .47f
        val height = when {
            current.id in listOf("poll", "app", "location") -> tall
            current.id == "file" && count == 0 -> 130.dp
            current.id == "photo" || current.id == "file" ->
                minOf(standard, with(density) { layout.height.toDp() } + if (limited) 64.dp else 0.dp)
            else -> standard
        }
        val panelHeight by animateDpAsState(height,
            if (c.store.power.reduceMotion) snap() else tween(235, easing = EaseOut), label = "attachments")
        Box(Modifier.fillMaxWidth().height(panelHeight).weight(1f, fill = false)) {
            when {
                current.id == "poll" -> PollCreator(draft)
                current.id == "location" -> LocationPicker(draft)
                current.id == "app" -> AppPicker(draft)
                current.pin != null -> PinnedApp(draft, current.pin)
                current.id == "contact" -> AttachmentContacts(draft)
                current.id == "file" && count == 0 -> Column(Modifier.fillMaxSize()) {
                    ActionRow(s(R.string.d_choose_file), Icons.Outlined.FolderOpen) { files.launch(arrayOf("*/*")) }
                    ActionRow(s(R.string.d_select_from_gallery), Icons.Outlined.PhotoLibrary, s(R.string.d_send_as_files)) {
                        picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo))
                    }
                }
                else -> {
                    val next = gallery.next()?.takeUnless { selectionOnly }
                    key(gallery.album?.id, selectionOnly) {
                        GalleryGrid(draft, list, layout, next, { gallery.before = it },
                            manage = if (limited) askForGallery else null) {
                            if (gallery.access == GalleryAccess.None && !gallery.denied) askForGallery()
                            else picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo))
                        }
                    }
                }
            }
            if (draft.busy && count == 0) LinearProgressIndicator(Modifier.fillMaxWidth().align(Alignment.BottomCenter))
        }
        if (count > 0) {
            CaptionRow(draft)
        } else {
            AttachmentBar(c.account, entries, entries.indexOf(current)) { entry ->
                draft.tab = entry.id
                draft.asFiles = entry.id == "file"
            }
        }
    }
}


@Composable
private fun AttachmentContacts(draft: AttachmentDraft) {
    val users = contacts(draft.c.account)
    val me = draft.store.profile
    var query by remember { mutableStateOf("") }
    Column(Modifier.fillMaxSize()) {
        SearchInput(query, { query = it })
        if (users == null) Busy() else LazyColumn {
            if (me != null && query.isBlank()) item {
                ActionRow(s(R.string.d_share_my_contact), Icons.Outlined.Badge, me.name) { draft.contact(1L) }
            }
            items(users.filter { it.id > 9 && (it.displayName.contains(query, true) || it.address.contains(query, true)) },
                key = { it.id }) { person -> ContactRow(person, query) { draft.contact(person.id) } }
        }
    }
}
