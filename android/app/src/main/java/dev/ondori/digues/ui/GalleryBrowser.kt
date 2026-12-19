package dev.ondori.digues.ui

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import dev.ondori.digues.R
import dev.ondori.digues.media.*
import dev.ondori.digues.optional
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.collectLatest

internal enum class GalleryAccess { None, Selected, Full }

internal fun galleryAccess(sdk: Int, granted: (String) -> Boolean): GalleryAccess = when {
    sdk >= 33 && (granted(Manifest.permission.READ_MEDIA_IMAGES) || granted(Manifest.permission.READ_MEDIA_VIDEO)) ->
        GalleryAccess.Full
    sdk >= 34 && granted(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED) -> GalleryAccess.Selected
    sdk < 33 && granted(Manifest.permission.READ_EXTERNAL_STORAGE) -> GalleryAccess.Full
    else -> GalleryAccess.None
}

internal class GalleryBrowser {
    var page by mutableStateOf<LibraryPage?>(null)
    var showingAlbums by mutableStateOf(false)
    var albums by mutableStateOf<List<LibraryAlbum>?>(null)
    var album by mutableStateOf<LibraryAlbum?>(null)
    var requested by mutableStateOf<LibraryAlbum?>(null)
    var before by mutableStateOf<LibraryCursor?>(null)
    var revision by mutableIntStateOf(0)
    var failure by mutableStateOf(false)
    var access by mutableStateOf<GalleryAccess?>(null)
    var denied by mutableStateOf(false)

    fun choose(value: LibraryAlbum?) {
        requested = value?.takeIf { it.id != null }
        before = null
    }

    fun reload() {
        before = null
        revision++
    }

    fun next(): LibraryCursor? = page?.next?.takeIf { !failure && requested?.id == album?.id }
}

@Composable
internal fun rememberGallery(draft: AttachmentDraft): Pair<GalleryBrowser, () -> Unit> {
    val context = LocalContext.current
    val gallery = remember(draft) { GalleryBrowser() }
    val permissions = remember {
        when {
            Build.VERSION.SDK_INT >= 34 -> arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO,
                Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
            Build.VERSION.SDK_INT >= 33 -> arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)
            else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        }
    }
    val request = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { results ->
        gallery.denied = results.values.none { it }
        gallery.reload()
    }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { gallery.reload() }
    val access = remember(gallery.revision) {
        galleryAccess(Build.VERSION.SDK_INT) { context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }
    }
    val authorized = access != GalleryAccess.None
    SideEffect { gallery.access = access }
    LaunchedEffect(gallery, authorized) {
        if (authorized) optional {
            context.galleryChanges().collectLatest {
                delay(160)
                gallery.reload()
            }
        }
    }
    LaunchedEffect(gallery, authorized, gallery.revision, gallery.requested, gallery.before) {
        if (!authorized) {
            gallery.page = null
            gallery.showingAlbums = false
            gallery.albums = null
            gallery.album = null
            gallery.choose(null)
            draft.forget(draft.selected.filter { it.owned == null }.map { it.uri }.toSet())
            return@LaunchedEffect
        }
        val cursor = gallery.before
        val target = gallery.requested
        val size = if (cursor == null && target?.id == gallery.album?.id)
            gallery.page?.items.orEmpty().size.coerceIn(60, 300) else 60
        val page = optional { context.library(cursor, size, target?.id) }
        ensureActive()
        if (target?.id != gallery.requested?.id || cursor != gallery.before) return@LaunchedEffect
        gallery.failure = page == null
        if (page == null) {
            draft.store.error = R.string.d_couldn_t_load_items
        } else if (cursor == null) {
            gallery.album = target
            gallery.page = page
        } else if (cursor == gallery.page?.next) {
            gallery.page = page.copy(items = (gallery.page?.items.orEmpty() + page.items).distinctBy { it.uri })
        }
    }
    LaunchedEffect(gallery, authorized, gallery.revision, gallery.page != null) {
        if (!authorized || gallery.page == null) return@LaunchedEffect
        val selection = draft.selected.toList()
        if (selection.isNotEmpty()) {
            val missing = optional { context.missingGalleryItems(selection) }
            ensureActive()
            if (missing != null) draft.forget(missing)
        }
        val albums = optional { context.galleryAlbums() } ?: return@LaunchedEffect
        ensureActive()
        gallery.albums = albums
        if (albums.size <= 1) gallery.showingAlbums = false
        val chosen = gallery.requested?.id
        if (chosen != null && albums.none { it.id == chosen }) gallery.choose(null)
    }
    return gallery to { request.launch(permissions) }
}
