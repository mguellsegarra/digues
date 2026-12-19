package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.Manifest
import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.ChatKey
import dev.ondori.digues.media.galleryAlbums
import dev.ondori.digues.media.library
import java.io.File

@OptIn(ExperimentalTestApi::class)
internal class GalleryUiTest : DualProfileFlow() {
    private val permissions = listOf(Manifest.permission.CAMERA) + if (Build.VERSION.SDK_INT >= 33)
        listOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)
        else listOf(Manifest.permission.READ_EXTERNAL_STORAGE)

    private fun withPictures(account: Long, body: (List<String>, MutableList<Uri>) -> Unit) {
        check(Build.VERSION.SDK_INT >= 29)
        val chat = checkNotNull(store.dialogs).all.single { it.isEncrypted && it.name == "Test Peer" }
        val original = runBlocking {
            history(ChatKey(account, chat.id)).single {
                it.text == "El camí cap al riu" && it.viewType == "Image" && !it.isOutgoing
            }
        }
        val source = File(requireNotNull(original.file))
        val resolver = app.contentResolver
        val images = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        val inserted = mutableListOf<Uri>()
        val batch = System.nanoTime().toString(36)
        try {
            for (index in 1..4) {
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, "Puig-$batch-$index.jpg")
                    put(MediaStore.MediaColumns.MIME_TYPE, "image/jpeg")
                    put(MediaStore.MediaColumns.RELATIVE_PATH, "Pictures/Digues-" + if (index % 2 == 0) "Ponents" else "Muntanyes")
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                val output = requireNotNull(resolver.insert(images, values))
                inserted.add(output)
                requireNotNull(resolver.openOutputStream(output)).use { sink -> source.inputStream().use { it.copyTo(sink) } }
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                check(resolver.update(output, values, null, null) == 1)
            }
            val items = runBlocking { app.library(pageSize = 4).items }
            assertEquals(inserted.reversed(), items.map { it.uri })
            inserted.reverse()
            body(items.map { it.name }, inserted)
        } finally {
            for (uri in inserted) resolver.delete(uri, null, null)
        }
    }

    private fun tile(name: String) = hasContentDescription(name) and hasClickAction()

    private fun select(name: String): SemanticsNodeInteraction =
        visible(icon(R.string.d_select) and hasAnyAncestor(tile(name)))

    private fun selectedTitle(count: Int) =
        hasText(app.resources.getQuantityString(R.plurals.d_count_selected, count, count))

    @Test fun liveCameraSpansTwoRowsAndChoosingPhotosNeverMovesTheGrid() = launch("diguesGalleryPicker", permissions) {
        dual()
        val account = active(first)
        withPictures(account) { names, _ ->
            openGroup()
            click(icon(R.string.d_attach))
            visible(tile(names.first()))
            ui.waitForIdle()
            val photo = visible(tile(names.first())).fetchSemanticsNode().boundsInRoot
            val camera = visible(icon(R.string.d_take_photo_or_video)).fetchSemanticsNode().boundsInRoot
            val second = visible(tile(names[2])).fetchSemanticsNode().boundsInRoot
            assertEquals(photo.top, camera.top, 0f)
            assertEquals(photo.left, second.left, 0f)
            assertEquals(second.bottom, camera.bottom, 0f)
            assertTrue(camera.height > 2 * photo.height)
            val bounds = names.map { visible(tile(it)).fetchSemanticsNode().boundsInRoot }
            select(names[0]).performTouchInput { click() }
            visible(selectedTitle(1))
            ui.waitForIdle()
            assertEquals(bounds, names.map { visible(tile(it)).fetchSemanticsNode().boundsInRoot })
            select(names[0]).assertIsSelected()
            select(names[3]).performClick()
            visible(selectedTitle(2))
            click(selectedTitle(2))
            visible(tile(names[0]))
            visible(tile(names[3]))
            ui.onNode(tile(names[1])).assertDoesNotExist()
            ui.onNode(icon(R.string.d_take_photo_or_video)).assertDoesNotExist()
            click(text(R.string.d_all))
            ui.waitForIdle()
            assertEquals(bounds, names.map { visible(tile(it)).fetchSemanticsNode().boundsInRoot })
            select(names[0]).performClick()
            visible(selectedTitle(1))
            select(names[3]).assertIsSelected().performClick()
            visible(icon(R.string.d_choose_from_gallery))
            ui.waitForIdle()
            assertEquals(bounds, names.map { visible(tile(it)).fetchSemanticsNode().boundsInRoot })
            click(icon(R.string.d_cancel))
            ui.waitUntilDoesNotExist(icon(R.string.d_choose_from_gallery))
            visible(icon(R.string.d_attach))
            assertEquals(account, store.accountId)
        }
    }

    @Test fun browseAcrossAlbumsAndRevokeOnePhotoWithoutChangingOthers() = launch("diguesAlbums", permissions) {
        dual()
        val account = active(first)
        withPictures(account) { names, uris ->
            openGroup()
            click(icon(R.string.d_attach))
            visible(tile(names[0]))
            val albums = runBlocking { app.galleryAlbums() }
            assertNull(albums.first().id)
            assertEquals(uris.first(), albums.first().cover?.uri)
            for ((title, index) in listOf("Digues-Ponents" to 0, "Digues-Muntanyes" to 1)) {
                val album = albums.single { it.title == title }
                assertEquals(uris[index], album.cover?.uri)
                assertEquals(2, album.count)
                val page = runBlocking { app.library(albumId = album.id) }
                assertEquals(page.items.first().modified, album.cover?.modified)
            }
            click(text(R.string.d_recents) and hasClickAction())
            click(hasText("Digues-Ponents") and hasClickAction())
            ui.waitUntilDoesNotExist(tile(names[1]))
            visible(tile(names[0]))
            visible(tile(names[2]))
            select(names[2]).performClick()
            visible(selectedTitle(1))
            click(text(R.string.d_all))
            click(hasText("Digues-Muntanyes") and hasClickAction())
            ui.waitUntilDoesNotExist(tile(names[0]))
            visible(tile(names[1]))
            select(names[1]).performClick()
            click(selectedTitle(2))
            val first = visible(tile(names[2])).fetchSemanticsNode().boundsInRoot
            val second = visible(tile(names[1])).fetchSemanticsNode().boundsInRoot
            assertTrue(first.left < second.left)
            assertEquals(first.top, second.top, 0f)
            click(tile(names[2]))
            visible(hasText("1 / 2"))
            visible(icon(R.string.d_edit_photo))
            click(icon(R.string.d_back))
            visible(selectedTitle(2))
            val caption = visible(text(R.string.d_caption) and hasSetTextAction())
            caption.performTextReplacement("Dues excursions")
            ui.waitForIdle()
            check(app.contentResolver.delete(uris[2], null, null) == 1)
            uris.removeAt(2)
            ui.waitUntilDoesNotExist(tile(names[2]), 8000)
            visible(selectedTitle(1))
            select(names[1]).assertIsSelected()
            visible(hasText("Dues excursions"))
            click(icon(R.string.d_more))
            visible(text(R.string.d_send_as_file))
            InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK)
            ui.waitUntilDoesNotExist(text(R.string.d_send_as_file))
            click(icon(R.string.d_cancel))
            ui.waitUntilDoesNotExist(tile(names[1]))
            visible(icon(R.string.d_attach))
            assertEquals(account, active(this@GalleryUiTest.first))
        }
    }

    @Test fun changingFontSizeKeepsTheSameSelectionAndUnsentCaption() = launch("diguesGalleryFont", permissions) { activity ->
        dual()
        val account = active(first)
        withPictures(account) { names, _ ->
            openGroup()
            click(icon(R.string.d_attach))
            visible(tile(names[0]))
            select(names[0]).performClick()
            val caption = "Aquest matí de camí a casa"
            visible(text(R.string.d_caption) and hasSetTextAction()).performTextReplacement(caption)
            ui.waitForIdle()
            val instrumentation = InstrumentationRegistry.getInstrumentation()
            val original = app.resources.configuration.fontScale
            val target = if (original == 1.3f) 1f else 1.3f
            fun change(size: Float) {
                setFontScale(activity, size)
                visible(selectedTitle(1), 4000)
                select(names[0]).assertIsSelected()
                visible(hasText(caption))
                visible(icon(R.string.d_send))
            }
            val album = hasText("Digues-Ponents") and hasClickAction()
            click(text(R.string.d_all))
            visible(album)
            try {
                change(target)
                visible(album)
            } finally { change(original) }
            visible(album)
            instrumentation.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK)
            ui.waitUntilDoesNotExist(album)
            visible(hasText(caption))
            click(icon(R.string.d_cancel))
            ui.waitUntilDoesNotExist(tile(names[0]))
        }
    }
}
