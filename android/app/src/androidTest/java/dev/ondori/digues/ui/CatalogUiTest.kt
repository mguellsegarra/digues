package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import androidx.compose.ui.test.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import dev.ondori.digues.media.*
import java.io.File
import java.util.zip.*
import kotlinx.coroutines.flow.*
import kotlinx.serialization.json.*

@OptIn(ExperimentalTestApi::class)
internal class CatalogUiTest : DualProfileFlow() {
    private val label = "Bons desitjos"
    private val two = "Amistat"
    private val extra = "Des de Girona"
    private val key = System.nanoTime().toString(36)
    private val id = "flors-$key"
    private val paused = "estiu-$key"
    private lateinit var here: ChatKey
    private lateinit var there: ChatKey
    private lateinit var images: List<ByteArray>

    private fun send(name: String, manifest: String, value: String, opaque: Boolean = false): MessageKey = runBlocking(Dispatchers.IO) {
        val zip = File.createTempFile("arxiu-", ".xdc", app.cacheDir)
        try {
            ZipOutputStream(zip.outputStream()).use { stream ->
                fun entry(path: String, data: ByteArray) {
                    stream.putNextEntry(ZipEntry(path))
                    stream.write(data)
                    stream.closeEntry()
                }
                entry("index.html", "<!doctype html><title>Minai</title>".toByteArray())
                entry("manifest.toml", "name = \"Minai\"".toByteArray())
                entry(manifest, value.encodeToByteArray())
                images.forEachIndexed { index, bytes -> entry(if (opaque) "asset/$index" else "$index.png", bytes) }
            }
            val msg = store.client.sendMsg(there, MessageData(viewtype = "Webxdc", file = zip.path, filename = name))
            MessageKey(there.accountId, msg)
        } finally { zip.delete() }
    }

    private fun catalogue(title: String, suggestion: String = "Girona") = send("$title.catalog.xdc", "index.json", """
        {"v":2,"top":1,"suggest":["$suggestion","💌"],"packs":[
         {"id":"$id","title":"$label","rev":2,"count":2,"preview":["0.png","1.png","2.png","3.png"],"emojis":["💌"]},
         {"id":"$paused","title":"$two","count":3,"cover":"1.png"},
         {"id":"vespre-$key","title":"$extra","count":6,"cover":"3.png"}]}
    """)

    private fun part(index: Int, rev: Int = 2): MessageKey {
        val name = "minai-$index.stickers.xdc"
        return send(name, "stickers.json", """{"v":1,"title":"$label","id":"$id-$index-$index","rev":$rev,
            "files":[{"n":"$index.png","f":"$index.png","e":"💌"}]}""")
    }

    private fun received(name: String, after: Long): ChatMessage {
        fun ready(m: ChatMessage) = m.id > after && !m.isOutgoing && m.fileName == name && m.viewType == "Webxdc" &&
            !m.needsDownload && m.file != null
        return awaitHistory(here) { messages -> messages.any(::ready) }.first(::ready)
    }

    private fun requests(catalog: MessageKey, expect: Set<String>) = runBlocking {
        withTimeout(60_000L) {
            store.events.filter { it.contextId == there.accountId || it.overflow }.map { Unit }.onStart { emit(Unit) }
                .conflate().map { store.client.webxdcUpdates(catalog).mapNotNull { it.jsonObject.field("payload")?.string("get") } }
                .first { it.containsAll(expect) }
        }.also { assertEquals(expect.size, it.size) }
    }

    private fun reveal(matcher: SemanticsMatcher) {
        val list = hasScrollToIndexAction() and hasAnyDescendant(text(R.string.d_lucky))
        ui.onNode(list).performScrollToNode(matcher)
    }

    private fun pill(res: Int, value: String) = hasContentDescription(app.getString(res, value)) and hasClickAction()

    @Test fun delayedSplitRepliesRespectRequestedRowsAndProfiles() = launch("diguesStickerCatalog") {
        dual()
        val account = active(first)
        here = testGroup(account)
        there = testGroup(store.profiles.single { it.id != account }.id)
        val library = runBlocking(Dispatchers.Main) { store.stickers.load(account) }
        check(label !in library.packs && two !in library.packs)
        val before = store.options.profile(there.accountId)
        images = library.packs.getValue("Minai").map { File(it.file.path).readBytes() }
        val high = runBlocking { history(here).maxOf { it.id } }
        val title = "Passejada $key"
        val remote = catalogue(title)
        val message = received("$title.catalog.xdc", high)
        assertEquals(2, AppArchive.open(requireNotNull(message.file), StickerCatalog::read).rest.size)
        try {
            openGroup()
            click(hasText(title) and hasClickAction())
            visible(text(R.string.d_top_stickers))
            click(hasText("Girona") and hasClickAction())
            visible(hasText(extra) and hasClickAction())
            ui.onNode(pill(R.string.d_add_arg, two)).assertDoesNotExist()
            ui.onAllNodes(hasSetTextAction()).onLast().performTextClearance()
            visible(text(R.string.d_all_stickers))
            click(text(R.string.d_lucky))
            val tile = icon(R.string.d_sticker) and hasClickAction() and hasAnyAncestor(hasText(label))
            ui.waitUntilAtLeastOneExists(tile, 10_000)
            ui.onAllNodes(tile).onFirst().performTouchInput { longClick() }
            click(text(R.string.d_get_full_pack))
            requests(remote, setOf(id))
            androidx.test.espresso.Espresso.pressBack()
            click(pill(R.string.d_add_arg, label))
            visible(pill(R.string.d_adding_arg, label))
            reveal(pill(R.string.d_add_arg, two))
            click(pill(R.string.d_add_arg, two))
            assertEquals(listOf(id, paused), requests(remote, setOf(id, paused)))
            val response = """{"payload":{"queued":["$id"],"later":["$paused"],"reason":"paused"}}"""
            runBlocking { store.client.webxdcUpdate(remote, response) }
            visible(text(R.string.d_sending_is_paused_for_now_try_again_later), 40_000)
            reveal(pill(R.string.d_try_arg_later, two))
            visible(pill(R.string.d_try_arg_later, two)).assertIsNotEnabled()
            part(2, rev = 1)
            val old = received("minai-2.stickers.xdc", message.id)
            part(1)
            val fresh = received("minai-1.stickers.xdc", old.id)
            ui.waitUntil(20_000L) { store.stickers.index(account)?.packs?.get(label)?.size == 1 }
            assertEquals("1.png", store.stickers.index(account)?.packs?.get(label)?.single()?.name)
            reveal(pill(R.string.d_adding_arg, label))
            visible(pill(R.string.d_adding_arg, label))
            val newTitle = "Vespre $key"
            catalogue(newTitle, "Vespre")
            val next = received("$newTitle.catalog.xdc", fresh.id)
            visible(hasText("Vespre") and hasClickAction(), 20_000)
            ui.onNode(hasText("Girona") and hasClickAction()).assertDoesNotExist()
            part(2)
            received("minai-2.stickers.xdc", next.id)
            visible(pill(R.string.d_arg_added, label), 20_000)
            val installed = requireNotNull(store.stickers.index(account)).packs.getValue(label)
            assertEquals(setOf("1.png", "2.png"), installed.map { it.name }.toSet())
            installed.forEach { item ->
                assertEquals(account, item.file.account)
                assertArrayEquals(images[item.name.substringBefore('.').toInt()], File(item.file.path).readBytes())
                assertEquals(PackSource(here.chatId, 2), store.options.profile(account).stickerRevisions[item.key])
            }
            click(pill(R.string.d_arg_added, label))
            ui.waitUntilNodeCount(hasContentDescription(app.getString(R.string.d_sticker_arg, "💌")), 2, 8_000)
            assertEquals(before.stickerRevisions, store.options.profile(there.accountId).stickerRevisions)
            assertNull(store.error)
        } finally {
            runBlocking(Dispatchers.Main) {
                if (label in store.stickers.index(account)?.packs.orEmpty()) store.stickers.rename(account, label, null)
            }
        }
    }

    @Test fun shuffleKeepsInstallationTargetsBoundToEachRow() = launch("diguesCatalogOrder") {
        dual()
        val account = active(first)
        here = testGroup(account)
        there = testGroup(store.profiles.single { it.id != account }.id)
        val library = runBlocking(Dispatchers.Main) { store.stickers.load(account) }
        images = library.packs.getValue("Minai").map { File(it.file.path).readBytes() }
        val name = "Minai pel món"
        val file = "$name.catalog.xdc"
        val previous = runBlocking { history(here) }
        if (previous.none { it.fileName == file }) {
            send(file, "index.json", """
                {"v":2,"top":0,"packs":[{"id":"minai-0","title":"Bon dia, Minai","count":12,"cover":"0.png"},
                {"id":"minai-1","title":"Bons desitjos","count":8,"cover":"1.png"},
                {"id":"minai-2","title":"Des de Girona","count":6,"cover":"2.png"},
                {"id":"minai-3","title":"Tardes de diumenge","count":9,"cover":"3.png"}]}
            """.trimIndent())
            received(file, previous.maxOf { it.id })
        }
        openGroup()
        val link = hasText(name) and hasClickAction()
        ui.onNode(hasScrollToIndexAction()).performScrollToNode(link)
        click(link)
        val names = listOf("Bon dia, Minai", "Bons desitjos", "Des de Girona", "Tardes de diumenge")
        fun order() = names.associateWith { title ->
            val pill = visible(pill(R.string.d_add_arg, title)).fetchSemanticsNode().boundsInRoot
            val row = ui.onNode(hasText(title), useUnmergedTree = true).assertIsDisplayed()
                .fetchSemanticsNode().boundsInRoot
            assertTrue("$title text=$row add=$pill", row.top <= pill.center.y && row.bottom >= pill.top && row.right <= pill.left + 1)
            pill.top
        }.entries.sortedBy { it.value }.map { it.key }
        assertEquals(names, order())
        click(text(R.string.d_lucky))
        assertNotEquals(names, order())
    }

    @Test fun checkedAnimatedCoverOpaqueEntriesAndOpenAsApp() = launch("diguesPackCover") {
        dual()
        val account = active(first)
        here = testGroup(account)
        there = testGroup(store.profiles.single { it.id != account }.id)
        val library = runBlocking(Dispatchers.Main) { store.stickers.load(account) }
        val name = "Postals del tren"
        val file = "$name.stickers.xdc"
        check(name !in library.packs)
        val previous = runBlocking { history(here) }
        images = listOf(animatedPulse(), File(library.packs.getValue("Minai").first().file.path).readBytes())
        val message = previous.firstOrNull { it.fileName == file && it.file != null } ?: run {
            send(file, "stickers.json", """
                {"v":1,"title":"$name","id":"postals","cover":"asset/0","rev":3,"files":[
                    {"f":"asset/0","n":"batec.tgs","e":"💟🌞"},
                    {"f":"asset/1","n":"salut.png","e":"👋👋"}]}
            """.trimIndent(), opaque = true)
            received(file, previous.maxOf { it.id })
        }
        val source = StickerSource(account, message)
        val cache = store.stickers.archives
        val cover = StickerAsset(source, "asset/0", "batec.tgs")
        val row = hasText(name) and hasClickAction()
        openGroup()
        ui.onNode(hasScrollToIndexAction()).performScrollToNode(row)
        ui.waitUntil(8_000) { cache.warm(cover)?.let { MediaCache.warmAnimation(it) != null } == true }
        val animation = requireNotNull(cache.warm(cover))
        assertTrue(animation.tgs)
        assertNull(cache.warm(cover.copy(source = source.copy(account = there.accountId))))
        val size = visible(row).fetchSemanticsNode().boundsInRoot.size
        visible(row).performTouchInput { longClick() }
        click(text(R.string.d_open_as_app))
        visible(icon(R.string.d_minimize))
        click(icon(R.string.d_close))
        visible(row and text(R.string.d_add_stickers))
        click(row)
        val add = hasText(app.resources.getQuantityString(R.plurals.d_add_count_stickers, 2, 2)) and hasClickAction()
        visible(add)
        val sticker = icon(R.string.d_sticker) and hasAnyAncestor(isDialog())
        ui.waitUntilNodeCount(sticker, 2, 8_000)
        ui.onAllNodes(sticker)[1].performClick()
        visible(text(R.string.d_send_sticker))
        androidx.test.espresso.Espresso.pressBack()
        visible(add)
        try {
            click(add)
            visible(row and text(R.string.d_added))
            assertEquals(size, visible(row).fetchSemanticsNode().boundsInRoot.size)
            val added = requireNotNull(store.stickers.index(account)).packs.getValue(name).sortedBy { it.name }
            assertEquals(listOf("💟", "👋"), added.map { it.tag })
            added.forEachIndexed { index, item -> assertArrayEquals(images[index], File(item.file.path).readBytes()) }
            assertSame(animation, cache.warm(cover))
            assertEquals(PackSource(here.chatId, 3), store.options.profile(account).stickerRevisions[added.first().key])
            assertNull(store.options.profile(there.accountId).stickerRevisions[added.first().key])
        } finally {
            runBlocking(Dispatchers.Main) {
                if (name in store.stickers.index(account)?.packs.orEmpty()) store.stickers.rename(account, name, null)
            }
        }
        visible(row and text(R.string.d_add_stickers))
    }

    @Test fun receivedStickerRequestsItsPackFromOnlyTheConfirmedDevice() = launch("diguesPackBot") {
        dual()
        val account = active(first)
        val other = store.profiles.single { it.name == second }
        val origin = testGroup(account)
        val remote = testGroup(other.id)
        val client = store.client
        val invite = runBlocking { client.getChatSecurejoinQrCode(other.id) }
        val invitee = requireNotNull(BotInvite.parse(invite))
        check(invitee.address == other.address)
        fun direct(group: ChatKey, expected: String): ChatKey = runBlocking {
            val person = client.getFullChatById(group).contactIds.orEmpty().single { it > 9 }
            val contact = client.getContact(group.accountId, person)
            check(contact.displayName == expected && contact.isKeyContact && !contact.isBlocked)
            val id = client.rpc<Long>("create_chat_by_contact_id", group.accountId, person)
            val key = ChatKey(group.accountId, id)
            val info = client.getFullChatById(key)
            check(info.isEncrypted && info.contactIds?.singleOrNull() == person && info.allowsReply)
            key
        }
        val incoming = direct(origin, second)
        val outgoing = direct(remote, first)
        val pack = "Vora el riu"
        val filename = stickerName(pack, "💟", "$key.tgs")
        val response = "$key.stickers.xdc"
        val command = "/pack $id 2"
        val library = runBlocking(Dispatchers.Main) { store.stickers.load(account) }
        check(pack !in library.packs)
        val before = store.options.profile(other.id)
        val data = AnimatedStickers.unpack(animatedPulse())
        val content = buildJsonObject {
            data.forEach { (k, v) -> if (k != "meta") put(k, v) }
            putJsonObject("meta") {
                putJsonObject("stickerPack") {
                    put("v", 1)
                    put("pack", id)
                    put("part", "$id-1-2")
                    put("n", "2")
                    put("bot", invite)
                }
            }
        }
        val vector = File.createTempFile("pack", ".tgs", app.cacheDir)
        try {
            GZIPOutputStream(vector.outputStream()).use { it.write(content.toString().encodeToByteArray()) }
            runBlocking { client.sendMsg(remote, MessageData(viewtype = "File", filename = filename, file = vector.path)) }
            val source = awaitHistory(origin) { list -> list.any { it.fileName == filename && it.file != null } }
                .single { it.fileName == filename }
            check(!source.isOutgoing && StickerFiles.looksAnimated(source))
            openGroup()
            val tile = hasContentDescription(filename, substring = true) and hasClickAction()
            latest(tile).performTouchInput { click() }
            click(text(R.string.d_get_full_pack))
            click(text(R.string.d_cancel))
            assertTrue(runBlocking { history(incoming) }.none { it.text == command })
            click(text(R.string.d_get_full_pack))
            click(text(R.string.d_request))
            visible(text(R.string.d_loading_pack))
            val request = awaitHistory(outgoing) { list -> list.any { !it.isOutgoing && it.text == command } }
                .single { it.text == command }
            check(!request.isOutgoing)
            val local = runBlocking { history(incoming).single { it.text == command } }
            check(local.isOutgoing)
            val high = runBlocking { history(incoming).maxOf { it.id } }
            images = library.packs.getValue("Minai").take(2).map { File(it.file.path).readBytes() }
            val manifest = """{"v":1,"id":"$id-1-2","title":"$pack","files":[
                {"f":"0.png","n":"1.png","e":"💟"},{"f":"1.png","n":"2.png","e":"👋"}]}"""
            here = origin
            there = remote
            send(response, "stickers.json", manifest)
            received(response, source.id)
            visible(text(R.string.d_loading_pack))
            here = incoming
            there = outgoing
            send(response, "stickers.json", manifest)
            received(response, high)
            val add = hasText(app.resources.getQuantityString(R.plurals.d_add_count_stickers, 2, 2)) and hasClickAction()
            visible(add)
            awaitHistory(incoming) { list -> list.none { it.id == local.id } }
            awaitHistory(outgoing) { list -> list.none { it.id == request.id } }
            click(add)
            ui.waitUntil(12_000) { store.stickers.index(account)?.packs?.get(pack)?.size == 2 }
            val installed = requireNotNull(store.stickers.index(account)).packs.getValue(pack)
            assertEquals(setOf("1.png", "2.png"), installed.map { it.name }.toSet())
            assertEquals(before.stickerRevisions, store.options.profile(other.id).stickerRevisions)
            assertEquals(account, active(first))
        } finally {
            vector.delete()
            runBlocking(Dispatchers.Main) {
                val added = store.stickers.index(account)?.packs?.get(pack)
                if (added != null && added.map { it.name }.toSet() == setOf("1.png", "2.png"))
                    store.stickers.rename(account, pack, null)
            }
        }
    }
}
