package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import androidx.compose.ui.test.*
import android.content.ClipData
import android.content.ClipboardManager
import android.view.WindowManager
import android.provider.MediaStore
import android.content.ContentValues
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.runtime.snapshotFlow
import java.io.File
import kotlinx.coroutines.flow.*
import dev.ondori.digues.R

internal class LinkPreviewUiTest : DualProfileFlow() {
    private val website = "https://digues.me/"

    @Test fun publicOpenGraphImageIsDecodedAndCachedPerProfile() = launch("diguesLinkFetch") {
        dual()
        val account = active(first)
        val other = store.profiles.single { it.id != account }.id
        val untouched = store.previews.warm(other, website)
        val card = requireNotNull(runBlocking { store.previews.fetch(account, website) }) { "No public preview metadata" }
        assertTrue(card.site.isNotEmpty())
        assertNotNull("No preview image", card.imagePath)
        assertTrue(File(requireNotNull(card.imagePath)).length() > 0)
        assertTrue(card.width in 1..1024 && card.height in 1..1024)
        assertEquals(untouched, store.previews.warm(other, website))
        assertSame(card, store.previews.warm(account, website))
        val copy = requireNotNull(runBlocking { store.previews.fetch(other, website) })
        assertNotEquals(card.imagePath, copy.imagePath)
        assertEquals(card.url, copy.url)
        val again = runBlocking { LinkPreviews(app).fetch(other, website) }
        assertEquals(copy, again)
    }

    private fun tab(id: Int) = text(id) and SemanticsMatcher.expectValue(
        androidx.compose.ui.semantics.SemanticsProperties.Role, androidx.compose.ui.semantics.Role.Tab
    )

    private fun privacy() {
        click(tab(R.string.d_settings))
        ui.onNode(text(R.string.d_privacy_and_security)).performScrollTo().performClick()
        visible(text(R.string.android_hide_recents))
    }

    private fun toggle(id: Int, on: Boolean) {
        val matcher = text(id) and isToggleable()
        val row = ui.onNode(matcher).performScrollTo().assertIsDisplayed()
        if (!SemanticsMatcher.expectValue(
                androidx.compose.ui.semantics.SemanticsProperties.ToggleableState,
                if (on) androidx.compose.ui.state.ToggleableState.On else androidx.compose.ui.state.ToggleableState.Off
            ).matches(row.fetchSemanticsNode())) row.performClick()
        if (on) row.assertIsOn() else row.assertIsOff()
    }

    private fun home() {
        click(icon(R.string.d_back))
        click(tab(R.string.d_chats))
        visible(icon(R.string.d_new_message))
    }

    @Test fun privacyControlsAndSecureFlagFollowTheVisibleSettings() = launch("diguesPrivacy") { activity ->
        dual()
        active(first)
        val old = store.options
        privacy()
        fun secure(visible: Boolean) {
            toggle(R.string.android_hide_recents, visible)
            ui.waitForIdle()
            activity.onActivity {
                assertEquals(visible, it.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
            }
        }
        secure(true)
        secure(false)
        secure(old.hideInRecents)
        toggle(R.string.d_always_relay_calls, !old.relayCalls)
        assertEquals(!old.relayCalls, store.options.relayCalls)
        toggle(R.string.d_always_relay_calls, old.relayCalls)
        toggle(R.string.android_photo_metadata, !old.stripMetadata)
        assertEquals(!old.stripMetadata, store.options.stripMetadata)
        toggle(R.string.android_photo_metadata, old.stripMetadata)
        toggle(R.string.d_send_link_previews, !old.sendPreviews)
        assertEquals(!old.sendPreviews, store.options.sendPreviews)
        toggle(R.string.d_send_link_previews, old.sendPreviews)
        toggle(R.string.d_load_missing_previews, !old.loadPreviews)
        assertEquals(!old.loadPreviews, store.options.loadPreviews)
        toggle(R.string.d_load_missing_previews, old.loadPreviews)
        toggle(R.string.d_pasted_links, true)
        toggle(R.string.d_received_links, true)
        assertTrue(store.options.cleanReceived && store.options.linkCleaner)
        ui.onNode(text(R.string.d_filter_list)).performScrollTo().assertIsDisplayed()
        toggle(R.string.d_received_links, old.cleanReceived)
        toggle(R.string.d_pasted_links, old.linkCleaner)
        toggle(R.string.d_in_app_browser, true)
        toggle(R.string.d_open_in_apps, !old.appLinks)
        assertEquals(!old.appLinks, store.options.appLinks)
        toggle(R.string.d_open_in_apps, old.appLinks)
        toggle(R.string.d_in_app_browser, false)
        ui.onNode(text(R.string.d_open_in_apps)).assertDoesNotExist()
        toggle(R.string.d_in_app_browser, old.inAppBrowser)
        home()
    }

    @OptIn(ExperimentalTestApi::class)
    @Test fun pastingCleansBeforePreviewAndOnlyTheChosenCardTravelsWithTheMessage() = launch("diguesPreview") { activity ->
        dual()
        val account = active(first)
        val local = testGroup(account)
        val remote = testGroup(store.profiles.single { it.id != account }.id)
        val old = store.options
        val plain = "Enllaç sense imatge $website"
        val image = "Enllaç amb imatge $website · ||reserva||"
        val rich = icon(R.string.d_remove_link_preview)
        val clipboard = requireNotNull(app.getSystemService(ClipboardManager::class.java))
        val expected = requireNotNull(runBlocking { store.previews.fetch(account, website) })
        requireNotNull(expected.imagePath)
        privacy()
        toggle(R.string.d_send_link_previews, true)
        toggle(R.string.d_load_missing_previews, false)
        toggle(R.string.d_pasted_links, true)
        home()
        openGroup()
        fun paste(text: String) {
            val node = visible(hasSetTextAction()).performClick()
            node.performTextClearance()
            activity.onActivity { clipboard.setPrimaryClip(ClipData.newPlainText("Digues", text)) }
            ui.waitForIdle()
            node.performSemanticsAction(SemanticsActions.PasteText)
        }
        fun delivered(text: String, kind: String): ChatMessage {
            val outgoing = awaitHistory(local) { items -> items.any { it.text == text && it.state >= 24 && it.isOutgoing } }
                .single { it.text == text && it.isOutgoing }
            assertEquals(kind, outgoing.viewType)
            val actual = awaitHistory(remote) { items -> items.any { it.text == text && !it.isOutgoing } }
                .single { it.text == text && !it.isOutgoing }
            assertEquals(kind, actual.viewType)
            assertEquals(kind == "Image", actual.file != null)
            return outgoing
        }
        try {
            if (runBlocking { history(local).none { it.text == plain } }) {
                paste(plain + "?utm_source=test&fbclid=123")
                visible(hasSetTextAction()).assertTextEquals(plain)
                click(rich)
                ui.waitUntilDoesNotExist(rich, 5_000)
                click(icon(R.string.d_send))
            }
            val hidden = delivered(plain, "Text")
            assertTrue(hidden.id in store.options.profile(account).hiddenPreviews)
            if (runBlocking { history(local).none { it.text == image } }) {
                paste(image.substringBefore(" ·") + "?utm_campaign=girona")
                val before = visible(rich).fetchSemanticsNode().boundsInRoot
                visible(hasSetTextAction()).performTextInput(" · ||reserva||")
                visible(hasSetTextAction()).assertTextEquals(image)
                val after = visible(rich).fetchSemanticsNode().boundsInRoot
                assertEquals(before.size, after.size)
                click(icon(R.string.d_send))
            }
            val sent = delivered(image, "Image")
            assertTrue(sent.dimensionsWidth > 0 && sent.dimensionsHeight > 0)
            assertFalse(sent.id in store.options.profile(account).hiddenPreviews)
            assertTrue(store.options.profile(remote.accountId).hiddenPreviews.isEmpty())
            ui.onNode(hasText("||reserva||", substring = true)).assertDoesNotExist()
        } finally {
            activity.onActivity {
                clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
                store.update { it.copy(sendPreviews = old.sendPreviews, loadPreviews = old.loadPreviews,
                    linkCleaner = old.linkCleaner) }
            }
        }
    }

    @Test fun receivedLinkVisibilityIsLocalAndOriginalKeepsTheTrackingFields() = launch("diguesReceivedLink") { activity ->
        dual()
        val account = active(first)
        val local = testGroup(account)
        val remote = testGroup(store.profiles.single { it.id != account }.id)
        val old = store.options
        val prefix = "La pàgina del projecte"
        val original = "$prefix $website?utm_source=tren&fbclid=8"
        val clear = "$prefix $website"
        val cache = requireNotNull(runBlocking { store.previews.fetch(account, website) })
        val title = requireNotNull(cache.title)
        try {
            privacy()
            toggle(R.string.d_received_links, true)
            toggle(R.string.d_load_missing_previews, false)
            home()
            runBlocking {
                if (history(remote).none { it.text == original }) store.client.sendMsg(remote, MessageData(text = original))
            }
            val received = awaitHistory(local) { messages -> messages.any { it.text == original && !it.isOutgoing } }
                .single { it.text == original && !it.isOutgoing }
            openGroup()
            visible(hasText(clear))
            ui.onNode(hasText(title)).assertDoesNotExist()
            ui.onNode(hasText(original)).assertDoesNotExist()
            click(icon(R.string.d_back))
            privacy()
            toggle(R.string.d_load_missing_previews, true)
            home()
            openGroup()
            visible(hasText(title))
            val bounds = ui.onNode(hasText(title), useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
            val visibleText = ui.onNode(hasText(clear), useUnmergedTree = true).assertIsDisplayed()
            val messageBounds = visibleText.fetchSemanticsNode().boundsInRoot
            assertTrue("Card title $bounds should follow the text $messageBounds", bounds.top >= messageBounds.bottom)
            // The identical URL dismissed on the sender's previous post stays hidden.
            ui.onAllNodes(hasText(title)).assertCountEquals(1)
            visibleText.performTouchInput { longClick() }
            visible(icon(R.string.d_message_info))
            ui.onNode(text(R.string.d_original_message) and hasClickAction()).performScrollTo().performClick()
            visible(hasText(original))
            val stored = runBlocking { store.client.getMessage(MessageKey(account, received.id)) }
            assertEquals(original, stored.text)
            assertFalse(stored.isEdited)
        } finally {
            activity.onActivity {
                store.update { it.copy(loadPreviews = old.loadPreviews, cleanReceived = old.cleanReceived) }
            }
        }
    }

    @OptIn(ExperimentalTestApi::class)
    @Test fun pastingAnImageGivesEditablePreviewBeforeSendingOneCopy() = launch("diguesPasteImage") { activity ->
        dual()
        val account = active(first)
        val local = testGroup(account)
        val remote = testGroup(store.profiles.single { it.id != account }.id)
        val caption = "Aquest és el riu des de la passera"
        val sentBefore = runBlocking { history(local).count { it.isOutgoing && it.text == caption } }
        check(sentBefore <= 1)
        withPastedFixture(activity, account) { original ->
            val input = visible(text(R.string.d_caption) and hasSetTextAction())
            input.performTextReplacement(caption)
            assertEquals(sentBefore, runBlocking { history(local).count { it.isOutgoing && it.text == caption } })
            if (sentBefore == 0) click(icon(R.string.d_send)) else click(icon(R.string.d_back))
            val messages = awaitHistory(remote) { list -> list.any { it.text == caption && !it.isOutgoing } }
            val received = messages.single { it.text == caption && !it.isOutgoing }
            assertEquals("Image", received.viewType)
            assertTrue(received.dimensionsWidth > 0 && received.dimensionsHeight > 0)
            assertEquals(original.dimensionsWidth.toDouble() / original.dimensionsHeight,
                received.dimensionsWidth.toDouble() / received.dimensionsHeight, .01)
        }
    }

    @OptIn(ExperimentalTestApi::class)
    private fun withPastedFixture(activity: androidx.test.core.app.ActivityScenario<MainActivity>, account: Long,
                                  run: (ChatMessage) -> Unit) {
        val peer = requireNotNull(store.dialogs).all.single { it.name == "Test Peer" && it.isEncrypted }
        val original = runBlocking {
            history(ChatKey(account, peer.id)).single { it.text == "El camí cap al riu" && it.viewType == "Image" && !it.isOutgoing }
        }
        val source = File(requireNotNull(original.file))
        val clipboard = requireNotNull(app.getSystemService(ClipboardManager::class.java))
        val resolver = app.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, "Girona.jpg")
            put(MediaStore.MediaColumns.MIME_TYPE, "image/jpeg")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = requireNotNull(resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values))
        try {
            requireNotNull(resolver.openOutputStream(uri)).use { target -> source.inputStream().use { it.copyTo(target) } }
            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            check(resolver.update(uri, values, null, null) == 1)
            openGroup()
            val editor = visible(hasSetTextAction()).performClick()
            editor.performTextClearance()
            val photo = ClipData.newUri(resolver, "Digues", uri)
            activity.onActivity { clipboard.setPrimaryClip(photo) }
            editor.performKeyInput { withKeyDown(Key.CtrlLeft) { pressKey(Key.V) } }
            visible(icon(R.string.d_edit_photo)).assertIsEnabled()
            run(original)
            check(source.exists())
        } finally {
            activity.onActivity { clipboard.setPrimaryClip(ClipData.newPlainText("", "")) }
            resolver.delete(uri, null, null)
        }
    }

    @OptIn(ExperimentalTestApi::class)
    @Test fun copyKeepsFormattingPrivateAndOnlyPastedLinksAreCleaned() = launch("diguesClipboard") { activity ->
        dual()
        val account = active(first)
        val remote = store.profiles.single { it.id != account }.id
        val chat = testGroup(account)
        val plain = "Passeig per la Devesa"
        val body = "Passeig per la **Devesa**"
        val clipboard = requireNotNull(app.getSystemService(ClipboardManager::class.java))
        val old = store.options
        require(runBlocking { history(chat).any { it.text == body } })
        try {
            privacy()
            toggle(R.string.d_pasted_links, true)
            toggle(R.string.d_send_link_previews, false)
            home()
            openGroup()
            ui.onNode(hasScrollToIndexAction()).performScrollToNode(hasText(plain))
            visible(hasText(plain) and hasClickAction()).performSemanticsAction(SemanticsActions.OnLongClick)
            visible(icon(R.string.d_message_info))
            ui.onNode(text(R.string.d_copy) and hasClickAction()).performScrollTo().performClick()
            ui.waitUntil(8_000) {
                val clip = clipboard.primaryClip
                clip != null && clip.itemCount == 1 && clip.getItemAt(0).text?.toString() == plain
            }
            activity.onActivity {
                val clip = requireNotNull(clipboard.primaryClip)
                assertEquals(plain, clip.getItemAt(0).text.toString())
                assertEquals(body, store.copiedMessages.markup(account, clip))
                assertNull(store.copiedMessages.markup(remote, clip))
                assertNull(store.copiedMessages.markup(account, ClipData.newPlainText("", plain)))
            }
            val editor = visible(hasSetTextAction()).performClick()
            editor.performTextClearance()
            editor.performKeyInput { withKeyDown(Key.CtrlLeft) { pressKey(Key.V) } }
            editor.assertTextEquals(body)
            val typed = "$website?utm_source=original"
            editor.performTextReplacement(typed)
            editor.performTextInputSelection(androidx.compose.ui.text.TextRange(0, typed.length))
            editor.performTextInputSelection(androidx.compose.ui.text.TextRange(typed.length))
            editor.assertTextEquals(typed)
            val clean = "($website?city=Girona)"
            val tracked = "(${website}?utm_source=clipboard&city=Girona)"
            activity.onActivity { clipboard.setPrimaryClip(ClipData.newPlainText("Digues", tracked)) }
            editor.performTextInput(" · ")
            editor.performSemanticsAction(SemanticsActions.PasteText)
            editor.assertTextEquals("$typed · $clean")
            editor.performTextClearance()
            editor.performTextReplacement("Dijous: pendent.")
            editor.performTextInputSelection(androidx.compose.ui.text.TextRange(8, 15))
            editor.performKeyInput { withKeyDown(Key.CtrlLeft) { pressKey(Key.V) } }
            editor.assertTextEquals("Dijous: $clean.")
            editor.performTextClearance()
            click(icon(R.string.d_back))
            visible(icon(R.string.d_new_message))
        } finally {
            activity.onActivity {
                clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
                store.update { it.copy(linkCleaner = old.linkCleaner, sendPreviews = old.sendPreviews) }
            }
        }
    }

    @OptIn(ExperimentalTestApi::class)
    @Test fun transformInstalledStickerAndAddAFramedCaptionOnAPastedPhoto() = launch("diguesPhotoMarks") { activity ->
        dual()
        val account = active(first)
        val local = testGroup(account)
        val remote = testGroup(store.profiles.single { it.id != account }.id)
        val caption = "La Minai mira la posta de sol"
        val remoteIds = runBlocking { store.client.getMessageIds(remote) }.toSet()
        check(runBlocking { store.client.getDraft(local) } == null)
        withPastedFixture(activity, account) { original ->
            click(icon(R.string.d_edit_photo) and hasClickAction() and isEnabled())
            click(hasText("1:1"))
            click(tab(R.string.d_draw))
            val canvas = visible(icon(R.string.d_edit_photo) and !hasClickAction())
            click(icon(R.string.d_sticker) and isSelectable())
            click(hasContentDescription("Minai"))
            val face = app.getString(R.string.d_sticker_arg, "😄")
            click(hasContentDescription(face) and hasClickAction())
            visible(icon(R.string.d_apply))
            canvas.performTouchInput {
                swipe(center, percentOffset(.33f, .66f), 400)
            }
            click(icon(R.string.d_rotate))
            click(icon(R.string.d_undo))
            click(icon(R.string.d_redo))
            click(icon(R.string.d_text) and isSelectable())
            val editor = visible(hasSetTextAction() and hasAnyAncestor(isDialog()))
            editor.performTextReplacement("Girona")
            click(icon(R.string.d_background) and hasAnyAncestor(isDialog()))
            click(text(R.string.android_serif) and hasAnyAncestor(isDialog()))
            click(icon(R.string.d_done) and hasAnyAncestor(isDialog()))
            visible(icon(R.string.d_apply))
            canvas.performTouchInput {
                swipe(center, percentOffset(.5f, .27f), 320)
            }
            click(icon(R.string.d_apply))
            click(icon(R.string.d_done))
            val input = visible(text(R.string.d_caption) and hasSetTextAction())
            input.performTextReplacement(caption)
            click(icon(R.string.d_send))
            val delivered = awaitHistory(remote) { list ->
                list.any { it.id !in remoteIds && it.text == caption && !it.isOutgoing && it.file != null && !it.needsDownload }
            }.single { it.id !in remoteIds && it.text == caption && !it.isOutgoing }
            assertEquals("Image", delivered.viewType)
            val path = requireNotNull(delivered.file)
            val photo = android.graphics.BitmapFactory.decodeFile(path)
            val source = android.graphics.BitmapFactory.decodeFile(requireNotNull(original.file))
            assertEquals(photo.width, photo.height)
            assertNull(androidx.exifinterface.media.ExifInterface(path).latLong)
            val side = minOf(source.width, source.height)
            val left = (source.width - side) / 2
            val top = (source.height - side) / 2
            fun difference(cx: Float, cy: Float): Int {
                var count = 0
                for (i in -40..40) for (j in -40..40) {
                    val x = cx + i * .003f
                    val y = cy + j * .003f
                    val prior = source.getPixel(left + (x * side).toInt(), top + (y * side).toInt())
                    val pixel = photo.getPixel((x * photo.width).toInt(), (y * photo.height).toInt())
                    if ((0..2).sumOf { shift -> kotlin.math.abs(((pixel shr (8 * shift)) and 255) -
                            ((prior shr (8 * shift)) and 255)) } > 90) count++
                }
                return count
            }
            val moved = .5f - .17f * source.width / side
            assertTrue("No sticker at its dragged position", difference(moved, .66f) > 160)
            assertTrue("No framed caption at its dragged position", difference(.5f, .27f) > 1000)
            assertTrue("An old placement was retained", difference(.56f, .55f) < 70)
            assertNull(store.error)
        }
    }

    @OptIn(ExperimentalTestApi::class)
    @Test fun cancelKeepsTheOriginalAndAPinchedSquareSurvivesTransfer() = launch("diguesCrop") { activity ->
        dual()
        val account = active(first)
        val local = testGroup(account)
        val remote = testGroup(store.profiles.single { it.id != account }.id)
        val caption = "Un trosset del cel de Girona"
        val remoteIds = runBlocking { store.client.getMessageIds(remote) }.toSet()
        check(runBlocking { store.client.getDraft(local) } == null)
        withPastedFixture(activity, account) { original ->
            val start = icon(R.string.d_edit_photo) and hasClickAction() and isEnabled()
            val photo = icon(R.string.d_edit_photo) and !hasClickAction()
            val cancel = icon(R.string.d_cancel)
            click(start)
            click(hasText("3:2"))
            visible(hasText("3:2")).assertIsOn()
            click(icon(R.string.d_rotate))
            visible(hasText("2:3")).assertIsOn()
            click(icon(R.string.d_flip))
            click(cancel)
            visible(text(R.string.d_discard_all_changes))
            click(text(R.string.d_cancel) and hasAnyAncestor(isDialog()))
            visible(hasText("2:3")).assertIsOn()
            click(cancel)
            click(text(R.string.d_discard) and hasAnyAncestor(isDialog()))
            visible(text(R.string.d_caption) and hasSetTextAction()).assertIsDisplayed()
            click(start)
            visible(hasText("1:1")).assertIsOff()
            visible(icon(R.string.d_undo)).assertIsNotEnabled()
            click(hasText("1:1"))
            visible(hasText("1:1")).assertIsOn()
            visible(photo).performTouchInput {
                swipe(percentOffset(.125f, .01f), percentOffset(.29f, .08f), 400)
            }
            click(icon(R.string.d_undo))
            visible(hasText("1:1")).assertIsOn()
            click(icon(R.string.d_redo))
            visible(photo).performTouchInput {
                pinch(start0 = percentOffset(.42f, .56f), end0 = percentOffset(.34f, .56f),
                    start1 = percentOffset(.58f, .56f), end1 = percentOffset(.66f, .56f), durationMillis = 360)
            }
            click(tab(R.string.d_draw))
            visible(icon(R.string.d_clear_all)).assertIsNotEnabled()
            visible(photo).performTouchInput { swipe(percentOffset(.44f, .6f), percentOffset(.62f, .54f), 250) }
            click(icon(R.string.d_clear_all))
            visible(icon(R.string.d_clear_all)).assertIsNotEnabled()
            click(icon(R.string.d_undo))
            visible(icon(R.string.d_clear_all)).assertIsEnabled()
            click(icon(R.string.d_redo))
            visible(icon(R.string.d_clear_all)).assertIsNotEnabled()
            click(tab(R.string.d_crop))
            visible(hasText("1:1")).assertIsOn()
            click(icon(R.string.d_done))
            visible(text(R.string.d_caption) and hasSetTextAction()).performTextReplacement(caption)
            click(icon(R.string.d_send))
            val messages = awaitHistory(remote) { list ->
                list.any { it.id !in remoteIds && it.text == caption && !it.isOutgoing && it.file != null && !it.needsDownload }
            }
            val sent = messages.single { it.id !in remoteIds && it.text == caption && !it.isOutgoing }
            assertEquals("Image", sent.viewType)
            val photoPath = requireNotNull(sent.file)
            val dimensions = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
            android.graphics.BitmapFactory.decodeFile(photoPath, dimensions)
            assertEquals(dimensions.outWidth, dimensions.outHeight)
            val source = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
            android.graphics.BitmapFactory.decodeFile(requireNotNull(original.file), source)
            val fraction = dimensions.outWidth.toFloat() / minOf(source.outWidth, source.outHeight)
            assertTrue("Pinch did not affect the output ($fraction)", fraction in 0.35f..0.43f)
            assertNull(androidx.exifinterface.media.ExifInterface(photoPath).latLong)
            assertNull(store.error)
        }
    }
}
