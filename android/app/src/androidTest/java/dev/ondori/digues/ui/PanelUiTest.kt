package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.test.*
import androidx.compose.ui.text.TextRange
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import dev.ondori.digues.media.*
import java.io.File
import java.util.zip.GZIPOutputStream

@OptIn(ExperimentalTestApi::class)
internal class PanelUiTest : DualProfileFlow() {
    private val openKey get() = icon(R.string.d_emoji) or icon(R.string.d_gifs) or icon(R.string.d_stickers)
    private fun tab(label: Int) = text(label) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)
    private val editor get() = ui.onAllNodes(hasSetTextAction()).onFirst()
    private fun contents() = editor.fetchSemanticsNode().config[SemanticsProperties.EditableText].text

    private fun fixture(): Pair<ChatKey, ChatKey> {
        dual()
        val account = active(first)
        val chat = testGroup(account)
        val peer = testGroup(store.profiles.single { it.id != account }.id)
        check(runBlocking { store.client.getDraft(chat) } == null)
        return chat to peer
    }

    private fun reopenEmoji() {
        ui.waitForIdle()
        if (ui.onAllNodes(openKey).fetchSemanticsNodes().isNotEmpty()) click(openKey)
        visible(tab(R.string.d_emoji) and isSelected())
    }

    private fun panel(page: Int) {
        openGroup()
        click(openKey)
        click(tab(page))
        visible(tab(page) and isSelected())
    }

    @Test fun flagSearchComposedDeletionAndHoldDoNotSplitEmojiOrChangeProfiles() = launch("diguesEmoji") {
        val (here, there) = fixture()
        val original = store.options.profile(here.accountId)
        val other = store.options.profile(there.accountId).recentEmoji
        val flag = "🏳️‍🌈"
        val family = "👩‍👩‍👧‍👦"
        try {
            panel(R.string.d_emoji)
            click(icon(R.string.d_flags))
            visible(icon(R.string.d_flags) and isSelected())
            click(icon(R.string.d_search))
            ui.waitUntilNodeCount(hasSetTextAction(), 2, 5000)
            ui.onAllNodes(hasSetTextAction()).onLast().performTextReplacement("rainbow flag")
            click(hasText(flag) and hasClickAction())
            assertEquals(flag, contents())
            click(icon(R.string.d_close_search))
            ui.waitUntilNodeCount(hasSetTextAction(), 1, 5000)
            click(icon(R.string.d_delete))
            assertEquals("", contents())
            editor.performTextReplacement("x" + family + "y")
            editor.performTextInputSelection(TextRange(1 + family.length))
            reopenEmoji()
            click(icon(R.string.d_delete))
            assertEquals("xy", contents())
            editor.performTextInputSelection(TextRange(0, 2))
            assertEquals(TextRange(0, 2), editor.fetchSemanticsNode().config[SemanticsProperties.TextSelectionRange])
            reopenEmoji()
            assertEquals(TextRange(0, 2), editor.fetchSemanticsNode().config[SemanticsProperties.TextSelectionRange])
            click(icon(R.string.d_delete))
            assertEquals("", contents())
            editor.performTextReplacement("Girona")
            reopenEmoji()
            val erase = visible(icon(R.string.d_delete))
            erase.performTouchInput { down(center) }
            ui.mainClock.advanceTimeBy(1100L)
            erase.performTouchInput { up() }
            assertEquals("", contents())
            click(icon(R.string.d_greeting))
            visible(icon(R.string.d_greeting) and isSelected())
            click(icon(R.string.d_greeting))
            assertEquals(flag, store.options.profile(here.accountId).recentEmoji.first())
            assertEquals(other, store.options.profile(there.accountId).recentEmoji)
            click(icon(R.string.d_show_keyboard))
            visible(openKey)
            assertNull(runBlocking { store.client.getDraft(here) })
        } finally {
            ui.runOnIdle {
                store.updateProfile(here.accountId) { it.copy(recentEmoji = original.recentEmoji, composerPage = original.composerPage) }
            }
        }
    }

    @Test fun receivedGifAndStickerAreResentWithoutTheirOriginalCaptionOrChangingTheDraft() = launch("diguesShelf") {
        val (here, there) = fixture()
        val account = here.accountId
        val before = store.options.profile(account)
        val remote = store.options.profile(there.accountId).favoriteGifs
        val draft = "El tren arriba a les deu"
        val gif = runBlocking { store.client.chatClips(account, MediaShelf.Gifs) }.first()
        val sticker = runBlocking { store.client.chatClips(account, MediaShelf.Stickers) }
            .first { !it.file.tgs && StickerFiles.emoji(it.source.fileName) == null }
        val foreign = runBlocking { runCatching { gif.validate(store.client, there.accountId) } }
        assertTrue(foreign.exceptionOrNull() is IllegalStateException)
        val sent = runBlocking { history(here) }.mapTo(mutableSetOf()) { it.id }
        val received = runBlocking { history(there) }.mapTo(mutableSetOf()) { it.id }
        fun verify(clip: ChatClip) {
            fun matches(m: ChatMessage) = m.viewType == clip.file.type && m.text.isEmpty() && m.file != null && !m.needsDownload
            val out = awaitHistory(here) { messages ->
                messages.any { it.id !in sent && it.isOutgoing && matches(it) && it.state >= 24 }
            }.single { it.id !in sent && it.isOutgoing && matches(it) }
            val incoming = awaitHistory(there) { messages ->
                messages.any { it.id !in received && !it.isOutgoing && matches(it) }
            }.single { it.id !in received && !it.isOutgoing && matches(it) }
            assertEquals(clip.source.fileBytes, out.fileBytes)
            assertEquals(out.fileBytes, incoming.fileBytes)
            assertTrue(File(requireNotNull(incoming.file)).readBytes().contentEquals(File(clip.file.path).readBytes()))
            assertEquals(draft, contents())
            assertEquals(draft, runBlocking { store.client.getDraft(here) }?.text)
            assertNull(store.error)
        }
        try {
            openGroup()
            visible(hasSetTextAction()).performTextReplacement(draft)
            click(openKey)
            click(tab(R.string.d_gifs))
            val tile = icon(R.string.d_gif) and hasClickAction()
            visible(tile).performTouchInput { longClick() }
            val wasSaved = gif.source.id in before.favoriteGifs
            if (wasSaved) {
                click(text(R.string.android_unfavorite))
                visible(tile).performTouchInput { longClick() }
            }
            click(text(R.string.android_favorite))
            assertTrue(gif.source.id in store.options.profile(account).favoriteGifs)
            assertEquals(remote, store.options.profile(there.accountId).favoriteGifs)
            click(icon(R.string.android_favorites))
            click(tile)
            verify(gif)
            click(tab(R.string.d_stickers))
            click(icon(R.string.d_from_chats))
            val target = icon(R.string.d_sticker) and hasClickAction()
            visible(target).performTouchInput { longClick() }
            visible(text(R.string.d_add_this_sticker))
            click(text(R.string.d_send) and hasAnyAncestor(isDialog()))
            verify(sticker)
            click(icon(R.string.d_show_keyboard))
            editor.performTextClearance()
            click(icon(R.string.d_back))
            visible(icon(R.string.d_new_message))
        } finally {
            ui.runOnIdle { store.updateProfile(account) { it.copy(favoriteGifs = before.favoriteGifs, composerPage = before.composerPage) } }
        }
    }

    @Test fun vectorPackRendersSendsAndReceivesWithoutCrossingCaches() = launch("diguesTgs") {
        val (here, there) = fixture()
        val account = here.accountId
        val initial = store.options.profile(account)
        val pack = "Batec"
        val tag = "💟"
        val name = stickerName(pack, tag, "batec.tgs")
        val bytes = animatedPulse()
        val temp = File.createTempFile("batec", ".tgs", app.cacheDir)
        val sent = runBlocking { history(here) }.mapTo(mutableSetOf()) { it.id }
        val received = runBlocking { history(there) }.mapTo(mutableSetOf()) { it.id }
        var installed = false
        try {
            temp.writeBytes(bytes)
            runBlocking(Dispatchers.Main) {
                check(pack !in store.stickers.load(account).packs)
                store.stickers.add(account, pack, listOf(name to temp))
                installed = true
            }
            val item = requireNotNull(store.stickers.index(account)).packs.getValue(pack).single()
            assertTrue(item.file.tgs)
            panel(R.string.d_stickers)
            click(hasContentDescription(pack))
            val tile = visible(hasContentDescription(app.getString(R.string.d_sticker_arg, tag)) and hasClickAction())
            runBlocking { assertNotNull(MediaCache.animation(item.file)) }
            val animation = requireNotNull(MediaCache.warmAnimation(item.file))
            assertTrue(animation.duration > 1000)
            val poster = requireNotNull(runBlocking { stickerFrame(item.file, 512) })
            assertEquals(512, poster.width)
            assertEquals(0, android.graphics.Color.alpha(poster.getPixel(0, 0)))
            assertTrue(android.graphics.Color.red(poster.getPixel(256, 256)) > 130)
            assertNull(MediaCache.warmAnimation(item.file.copy(account = there.accountId)))
            val pixels = tile.captureToImage()
            val center = pixels.toPixelMap()[pixels.width / 2, pixels.height / 2].toArgb()
            assertTrue(android.graphics.Color.red(center) > android.graphics.Color.green(center) + 60)
            tile.performClick()
            fun sentMessage(m: ChatMessage) = m.fileName == name && m.viewType == "File" && m.file != null && !m.needsDownload
            val out = awaitHistory(here) { messages ->
                messages.any { it.id !in sent && it.isOutgoing && sentMessage(it) && it.state >= 24 }
            }.single { it.id !in sent && it.isOutgoing && sentMessage(it) }
            val incoming = awaitHistory(there) { messages ->
                messages.any { it.id !in received && !it.isOutgoing && sentMessage(it) }
            }.single { it.id !in received && !it.isOutgoing && sentMessage(it) }
            assertTrue(StickerFiles.looksAnimated(out))
            assertTrue(StickerFiles.looksAnimated(incoming))
            assertArrayEquals(bytes, File(requireNotNull(incoming.file)).readBytes())
            val remote = runBlocking { store.client.chatClips(there.accountId, MediaShelf.Stickers) }
                .single { it.source.id == incoming.id }
            assertTrue(remote.file.tgs)
            assertEquals(1f, remote.file.size.ratio, .001f)
            assertNotSame(animation, MediaCache.warmAnimation(remote.file))
            assertTrue(item.key in store.options.profile(account).recentStickers)
            click(icon(R.string.d_show_keyboard))
            visible(openKey)
            assertNull(store.error)
        } finally {
            temp.delete()
            if (installed) runBlocking(Dispatchers.Main) {
                store.stickers.rename(account, pack, null)
                assertFalse(pack in requireNotNull(store.stickers.index(account)).packs)
                store.updateProfile(account) { it.copy(composerPage = initial.composerPage) }
            }
        }
    }
    @Test fun onlyTheChosenPackKeepsAnimatingAfterDroppingBelowOneHundredTags() = launch("diguesPackEmoji") {
        dual()
        val account = active(first)
        val other = store.profiles.single { it.id != account }.id
        val initial = store.options
        val otherPack = initial.profile(other).animatedEmoji
        val tags = EmojiCatalog.symbols.filter { it.codePointCount(0, it.length) == 1 }.take(100)
        val pack = "Batecs de colors"
        val files = mutableListOf<File>()
        var installed = false
        fun row(label: Int) = text(label) and hasClickAction()
        val switch = row(R.string.d_use_for_animated_emoji)
        val large = row(R.string.d_large_emoji)
        val chooser = row(R.string.d_animated_emoji)
        fun selected() = store.options.profile(account).animatedEmoji
        val inst = InstrumentationRegistry.getInstrumentation()
        fun back() {
            inst.sendKeyDownUpSync(android.view.KeyEvent.KEYCODE_BACK)
            ui.waitForIdle()
        }
        try {
            val entries = tags.chunked(5).mapIndexed { i, symbols ->
                val temp = File.createTempFile("colors", ".tgs", app.cacheDir).also(files::add)
                temp.writeBytes(animatedPulse(.23f + i * .035f))
                stickerName(pack, symbols.joinToString(""), "color-$i.tgs") to temp
            }
            runBlocking(Dispatchers.Main) {
                val library = store.stickers.load(account)
                check(pack != selected())
                val interrupted = library.packs[pack]
                if (interrupted != null) {
                    withContext(Dispatchers.IO) {
                        val sources = entries.toMap()
                        check(interrupted.size == sources.size && interrupted.all {
                            File(it.file.path).readBytes().contentEquals(sources.getValue(it.filename).readBytes())
                        })
                    }
                    store.stickers.rename(account, pack, null)
                }
                store.stickers.add(account, pack, entries)
                installed = true
                store.update { it.copy(largeEmoji = true) }
            }
            val index = requireNotNull(store.stickers.index(account))
            val items = index.packs.getValue(pack)
            assertEquals(20, items.size)
            assertTrue(pack in index.animationPacks(null))
            click(tab(R.string.d_settings))
            ui.waitUntilExactlyOneExists(row(R.string.d_stickers_and_gifs), 8_000)
            ui.onNode(row(R.string.d_stickers_and_gifs)).performScrollTo()
                .performSemanticsAction(SemanticsActions.OnClick)
            visible(text(R.string.d_my_stickers))
            val folder = hasText(pack) and hasClickAction() and !text(R.string.d_animated_emoji)
            ui.waitUntilExactlyOneExists(folder, 8_000)
            ui.onNode(folder).performScrollTo().performClick()
            visible(switch).assertIsOff()
            click(switch)
            assertEquals(pack, selected())
            val item = items.first()
            val retained = items[1]
            val thumbnail = hasContentDescription(app.getString(R.string.d_sticker_arg, item.tag)) and hasClickAction()
            visible(thumbnail).assert(!hasText(StickerIndex.firstTag(item.tag)))
            click(thumbnail)
            click(row(R.string.d_remove_from_stickers))
            click(row(R.string.d_remove))
            ui.waitUntil(7_000) { store.stickers.index(account)?.packs?.get(pack)?.size == 19 }
            visible(switch).assertIsOn()
            val smaller = requireNotNull(store.stickers.index(account))
            assertNull(smaller.animated(item.symbols.first(), selected()))
            val file = requireNotNull(smaller.animated(retained.symbols.first(), selected()))
            assertEquals(retained.file, file)
            runBlocking { assertNotNull(MediaCache.animation(file)) }
            back()
            ui.waitUntilDoesNotExist(switch)
            click(chooser)
            val chosen = folder and hasAnyAncestor(isDialog())
            visible(chosen).assertIsSelected()
            click(chosen)
            ui.waitUntilDoesNotExist(chosen)
            click(large)
            visible(chooser).assertIsNotEnabled().assert(hasText(value(R.string.d_off)))
            assertEquals(pack, selected())
            click(large)
            click(folder)
            visible(switch).assertIsOn()
            click(switch)
            assertNull(selected())
            back()
            click(chooser)
            visible(row(R.string.d_off) and hasAnyAncestor(isDialog())).assertIsSelected()
            ui.onNode(chosen).assertDoesNotExist()
            assertEquals(otherPack, store.options.profile(other).animatedEmoji)
            assertNull(store.error)
        } finally {
            files.forEach { it.delete() }
            runBlocking(Dispatchers.Main) {
                if (installed) store.stickers.rename(account, pack, null)
                store.update { it.copy(largeEmoji = initial.largeEmoji) }
                store.updateProfile(account) { it.copy(animatedEmoji = initial.profile(account).animatedEmoji) }
            }
        }
    }

}

internal fun animatedPulse(red: Float = .66f): ByteArray {
    val json = """{
        "v":"5.7.4","fr":30,"ip":0,"op":60,"w":128,"h":128,"layers":[{
            "ddd":0,"ind":1,"ty":4,"nm":"Batec","sr":1,"ip":0,"op":60,"st":0,"bm":0,
            "ks":{
              "o":{"a":0,"k":100},"r":{"a":0,"k":0},"p":{"a":0,"k":[64,64,0]},
              "a":{"a":0,"k":[0,0,0]},"s":{"a":1,"k":[
                {"t":0,"s":[60,60,100],"e":[100,100,100],"o":{"x":0.2,"y":0},"i":{"x":0.8,"y":1}},
                {"t":30,"s":[100,100,100],"e":[60,60,100],"o":{"x":0.2,"y":0},"i":{"x":0.8,"y":1}},
                {"t":60,"s":[60,60,100]}]}
            },
            "shapes":[{"ty":"el","s":{"a":0,"k":[116,116]},"p":{"a":0,"k":[0,0]},"d":1},
               {"ty":"fl","c":{"a":0,"k":[$red,0.19,0.60,1]},"o":{"a":0,"k":100},"r":1}]
        }]}"""
    val bytes = java.io.ByteArrayOutputStream()
    GZIPOutputStream(bytes).use { it.write(json.toByteArray()) }
    return bytes.toByteArray()
}
