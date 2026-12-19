package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import android.app.Activity
import android.app.Instrumentation
import android.content.Intent
import android.net.Uri
import androidx.compose.ui.semantics.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.*
import androidx.core.content.IntentCompat
import androidx.test.platform.app.InstrumentationRegistry
import dev.ondori.digues.R
import dev.ondori.digues.domain.*
import dev.ondori.digues.media.*
import java.io.File
import java.util.UUID
import java.util.concurrent.LinkedBlockingQueue
import kotlinx.coroutines.*

@OptIn(ExperimentalTestApi::class)
internal class StickerSelectionUiTest : DualProfileFlow() {
    private val intents = LinkedBlockingQueue<Intent>()
    private val monitor = object : Instrumentation.ActivityMonitor() {
        override fun onStartActivity(intent: Intent): Instrumentation.ActivityResult? {
            if (intent.action != Intent.ACTION_CHOOSER) return null
            intents.add(intent)
            return Instrumentation.ActivityResult(Activity.RESULT_CANCELED, null)
        }
    }

    private fun receiveShare(): Intent {
        click(icon(R.string.d_share))
        ui.waitUntil(8_000) { intents.isNotEmpty() }
        val intent = checkNotNull(IntentCompat.getParcelableExtra(intents.remove(), Intent.EXTRA_INTENT, Intent::class.java))
        assertEquals(Intent.FLAG_GRANT_READ_URI_PERMISSION, intent.flags and
            (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION))
        return intent
    }

    @Test fun shareCancelAndRemoveOnlyChosenPacks() = launch("diguesSelectPacks") {
        dual()
        val account = active(first)
        val other = store.profiles.single { it.id != account }.id
        val initial = store.options.profile(account)
        val elsewhere = store.options.profile(other)
        val suffix = UUID.randomUUID().toString().take(6)
        val a = "Muntanya $suffix"
        val b = "Riu $suffix"
        val packs = listOf(a, b)
        val data = mapOf(stickerName(a, "🌄", "puig.tgs") to animatedPulse(.22f),
            stickerName(b, "🦋", "papallona.tgs") to animatedPulse(.79f))
        val inst = InstrumentationRegistry.getInstrumentation()
        val temp = File.createTempFile("colors", ".tgs", app.cacheDir)
        val shared = mutableSetOf<File>()
        val added = mutableSetOf<String>()
        fun row(label: String) = hasText(label) and hasClickAction()
        fun read(uri: Uri): ByteArray {
            check(uri.authority == app.packageName + ".shared")
            val parts = uri.pathSegments
            check(parts.size == 4 && parts.first() == "share" && parts[1] == account.toString())
            require(UUID.fromString(parts[2]).toString() == parts[2])
            require(parts.last() in data)
            shared.add(File(app.cacheDir, "shared/$account/${parts[2]}/${parts[3]}"))
            return requireNotNull(app.contentResolver.openInputStream(uri)).use { it.readBytes() }
        }
        inst.addMonitor(monitor)
        try {
            val before = runBlocking(Dispatchers.Main) { store.stickers.load(account) }
            check(before.packs.keys.none { it in packs })
            for ((file, bytes) in data) {
                val pack = file.substringBefore("__")
                temp.writeBytes(bytes)
                runBlocking(Dispatchers.Main) { store.stickers.add(account, pack, listOf(file to temp)) }
                added.add(pack)
            }
            val installed = requireNotNull(store.stickers.index(account))
            val keys = packs.map { installed.packs.getValue(it).single().key }
            ui.runOnIdle {
                store.updateProfile(account) { it.copy(favoriteStickers = keys + it.favoriteStickers,
                    recentStickers = keys + it.recentStickers) }
            }
            click(text(R.string.d_settings) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))
            val settings = row(value(R.string.d_stickers_and_gifs))
            ui.waitUntilExactlyOneExists(settings, 8_000)
            ui.onNode(settings).performScrollTo().performSemanticsAction(SemanticsActions.OnClick)
            visible(text(R.string.d_my_stickers))
            ui.onNode(row(b)).performScrollTo().performTouchInput { longClick() }
            visible(row(b)).assertIsSelected()
            val one = receiveShare()
            assertEquals(Intent.ACTION_SEND, one.action)
            val item = requireNotNull(IntentCompat.getParcelableExtra(one, Intent.EXTRA_STREAM, Uri::class.java))
            assertEquals(one.clipData!!.getItemAt(0).uri, item)
            assertEquals(data.keys.last(), item.lastPathSegment)
            assertArrayEquals(data.values.last(), read(item))
            click(row(a))
            visible(row(a)).assertIsSelected()
            val grips = ui.onAllNodes(icon(R.string.d_reorder), useUnmergedTree = true)
            val delta = grips[1].fetchSemanticsNode().boundsInRoot.top - grips[0].fetchSemanticsNode().boundsInRoot.top
            grips[1].performTouchInput { swipe(center, center - Offset(0f, delta * 1.15f), 400) }
            ui.waitForIdle()
            assertEquals(packs, installed.order(store.options.profile(account)).take(2))
            val two = receiveShare()
            assertEquals(Intent.ACTION_SEND_MULTIPLE, two.action)
            val items = requireNotNull(IntentCompat.getParcelableArrayListExtra(two, Intent.EXTRA_STREAM, Uri::class.java))
            assertEquals(data.keys.toList(), items.map { it.lastPathSegment })
            assertEquals(2, two.clipData!!.itemCount)
            items.forEachIndexed { index, uri ->
                assertEquals(uri, two.clipData!!.getItemAt(index).uri)
                assertArrayEquals(data.getValue(requireNotNull(uri.lastPathSegment)), read(uri))
            }
            val title = hasText(app.getString(R.string.d_delete_count_sticker_packs, 2))
            click(icon(R.string.d_delete))
            visible(title)
            click(text(R.string.d_cancel))
            assertTrue(requireNotNull(store.stickers.index(account)).packs.keys.containsAll(packs))
            click(icon(R.string.d_delete))
            visible(title)
            click(text(R.string.d_delete) and hasAnyAncestor(isDialog()))
            ui.waitUntil(8_000) { store.stickers.index(account)?.packs?.keys == before.packs.keys }
            visible(icon(R.string.d_edit))
            val restored = store.options.profile(account)
            assertEquals(initial.stickerOrder, restored.stickerOrder)
            assertEquals(initial.favoriteStickers, restored.favoriteStickers)
            assertEquals(initial.recentStickers, restored.recentStickers)
            assertEquals(elsewhere, store.options.profile(other))
            assertEquals(before.files, store.stickers.index(account)?.files)
            assertNull(store.error)
            val files = items.map { StickerInput(requireNotNull(it.lastPathSegment), it) }
            runBlocking(Dispatchers.Main) {
                assertEquals(StickerImport(2, 0, 0), store.stickers.importFiles(account, files, "Imported", true))
                assertEquals(StickerImport(0, 0, 2), store.stickers.importFiles(account, files, "Imported", true))
                assertEquals(keys, packs.map { store.stickers.load(account).packs.getValue(it).single().key })
            }
        } finally {
            inst.removeMonitor(monitor)
            temp.delete()
            for (file in shared) {
                file.delete()
                file.parentFile?.delete()
            }
            runBlocking(Dispatchers.Main) {
                val index = store.stickers.load(account)
                val present = added.intersect(index.packs.keys)
                if (present.isNotEmpty()) store.stickers.remove(StickerBatch(index, present.toList()))
            }
        }
    }
}
