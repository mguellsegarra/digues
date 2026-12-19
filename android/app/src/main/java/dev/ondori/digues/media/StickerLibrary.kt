package dev.ondori.digues.media

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.util.AtomicFile
import androidx.compose.runtime.*
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.*
import kotlinx.coroutines.flow.flow
import kotlinx.serialization.json.*

internal class StickerLibrary(private val store: AppStore) {
    val archives = StickerArchives { store.app.cacheDir }
    private val lock = Mutex()
    private var active by mutableStateOf<StickerIndex?>(null)
    fun index(id: Long) = active?.takeIf { it.account == id }

    fun select(id: Long?) {
        if (active?.account == id) return
        active = null
        if (id != null) store.scope.launch { optional { load(id) } }
    }

    private suspend fun folder(id: Long) = File(store.client.rpc<String>("misc_get_sticker_folder", id))

    suspend fun load(id: Long): StickerIndex = lock.withLock {
        index(id) ?: read(id, folder(id))
    }

    private suspend fun read(id: Long, root: File): StickerIndex {
        val scanned = withContext(Dispatchers.IO) {
            seed(root)
            val files = mutableListOf<Sticker>()
            for (pack in requireNotNull(root.listFiles()).sortedBy { it.name }) {
                if (!pack.isDirectory || Files.isSymbolicLink(pack.toPath()) || StickerFiles.title(pack.name) != pack.name) continue
                for (file in requireNotNull(pack.listFiles()).sortedBy { it.name }) {
                    if (!file.isFile || Files.isSymbolicLink(file.toPath())) continue
                    val name = file.name.split("__", limit = 3).last()
                    if (!StickerFiles.accepts(name) || !StickerFiles.validName(name)) continue
                    val emoji = StickerFiles.emoji(file.name).orEmpty()
                    if (runCatching { stickerName(pack.name, emoji, name) }.isFailure) continue
                    val item = MediaCache.describe(id, file.path, "Sticker") ?: continue
                    if (item.bytes in 1..StickerFiles.limit(name).toLong())
                        files.add(Sticker(pack.name, emoji, name, item))
                }
            }
            StickerIndex(id, files.distinctBy { it.key })
        }
        check(store.accountId == id)
        active = scanned
        return scanned
    }

    private suspend fun change(id: Long, write: (File, StickerIndex) -> Unit): StickerIndex = lock.withLock {
        check(store.accountId == id && !store.changing)
        val root = folder(id)
        val before = index(id) ?: read(id, root)
        withContext(Dispatchers.IO) { write(root, before) }
        read(id, root)
    }

    suspend fun install(id: Long, chat: Long, file: String, manifest: PackManifest) {
        val update = manifest.update(store.options.profile(id), chat) && index(id)?.ready(manifest) == true
        val result = change(id) { root, before ->
            val dest = collection(root, manifest.name)
            AppArchive.open(file) { archive ->
                check(PackManifest.read(archive) == manifest)
                val entries = manifest.entries.mapNotNull { item ->
                    val data = runCatching { archive.read(item.path, StickerFiles.limit(item.name)) }.getOrNull()
                        ?: return@mapNotNull null
                    if (!validSticker(item.name, data)) return@mapNotNull null
                    item to data
                }
                require(entries.isNotEmpty())
                for ((item, bytes) in entries) {
                    val current = before.lookup["${manifest.name}/${item.name}"]
                    val output = File(dest, stickerName(manifest.name, item.emoji, item.name))
                    if (current != null) {
                        if (!update) continue
                        AtomicFile(File(current.file.path)).replace(bytes)
                    } else AtomicFile(output).replace(bytes)
                }
            }
        }
        if (manifest.part in result.lookup) store.updateProfile(id) { prefs ->
            val source = prefs.stickerRevisions[manifest.part]
            val revisions = if (source == null || manifest.update(prefs, chat))
                prefs.stickerRevisions + (manifest.part to PackSource(chat, manifest.revision)) else prefs.stickerRevisions
            prefs.copy(stickerRevisions = revisions, stickerOrder = (listOf(manifest.name) + prefs.stickerOrder).distinct())
        }
    }

    suspend fun add(id: Long, pack: String, entries: List<Pair<String, File>>) {
        require(entries.size in 1..200)
        change(id) { root, before ->
            val dest = collection(root, pack)
            val hashes = before.packs[pack].orEmpty().mapTo(mutableSetOf()) { stickerHash(File(it.file.path).readBytes()) }
            var accepted = 0
            var total = 0L
            for ((title, file) in entries) {
                val ext = title.substringAfterLast('.', "").lowercase()
                if (ext !in StickerFiles.extensions || file.length() !in 1..StickerFiles.limit(title).toLong()) continue
                val data = file.inputStream().use { it.bounded(StickerFiles.limit(title)) }
                if (!validSticker(title, data)) continue
                total += data.size
                require(total <= 24L shl 20)
                accepted++
                val hash = stickerHash(data)
                if (!hashes.add(hash)) continue
                val name = title.split("__", limit = 3).last().takeIf {
                    StickerFiles.validName(it) && "$pack/$it" !in before.lookup
                } ?: "${hash.take(24)}.$ext"
                val tag = StickerFiles.emoji(title)?.takeIf { it.none { c -> c in "_/\\" } }.orEmpty()
                val output = File(dest, stickerName(pack, tag, name))
                val target = if (output.exists()) File(dest, stickerName(pack, tag, "${hash.take(24)}.$ext")) else output
                AtomicFile(target).replace(data)
            }
            require(accepted > 0)
        }
        store.updateProfile(id) { it.copy(stickerOrder = (listOf(pack) + it.stickerOrder).distinct()) }
    }

    suspend fun importFiles(
        id: Long, files: List<StickerInput>, fallback: String, keepPacks: Boolean
    ): StickerImport {
        require(files.isNotEmpty())
        val inserted = linkedMapOf<String, StickerTarget>()
        var existing = 0
        val job = currentCoroutineContext()
        val after = change(id) { root, before ->
            var remaining = 128L shl 20
            val dirs = mutableMapOf<String, File>()
            for (file in files) {
                job.ensureActive()
                if (store.accountId != id || store.changing) break
                val target = stickerTarget(file.name, fallback, keepPacks) ?: continue
                if (target.key in before.lookup || target.key in inserted) {
                    existing++
                    continue
                }
                if (remaining <= 0) break
                try {
                    require(file.uri.scheme == "content")
                    val data = checkNotNull(store.app.contentResolver.openInputStream(file.uri)).use {
                        it.bounded(minOf(remaining.toInt(), StickerFiles.limit(target.name)))
                    }
                    remaining -= data.size
                    if (!validSticker(target.name, data)) continue
                    job.ensureActive()
                    if (store.accountId != id || store.changing) break
                    val folder = dirs.getOrPut(target.pack) { collection(root, target.pack) }
                    val output = File(folder, target.filename)
                    if (Files.exists(output.toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS)) continue
                    AtomicFile(output).replace(data)
                    inserted[target.key] = target
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    // A broken cloud document doesn't prevent the remaining files from being imported.
                    continue
                }
            }
        }
        check(store.accountId == id)
        val saved = inserted.values.filter { it.key in after.lookup }
        val packs = saved.map { it.pack }.distinct().sorted()
        if (packs.isNotEmpty()) store.updateProfile(id) { prefs ->
            prefs.copy(stickerOrder = (packs.filterNot { it in prefs.stickerOrder } + prefs.stickerOrder).distinct())
        }
        return StickerImport(saved.size, files.size - saved.size - existing, existing)
    }

    suspend fun owned(id: Long, file: MediaFile): Sticker? {
        val library = load(id)
        return withContext(Dispatchers.IO) {
            if (file.account != id || file.bytes > StickerFiles.maxImage) return@withContext null
            val data = File(file.path).inputStream().use { it.bounded(StickerFiles.maxImage) }
            library.files.firstOrNull {
                it.file.bytes == file.bytes && File(it.file.path).inputStream().use { stream ->
                    stream.bounded(StickerFiles.maxImage).contentEquals(data)
                }
            }
        }
    }

    suspend fun edit(item: Sticker, tag: String?) {
        val id = item.file.account
        val after = change(id) { _, before ->
            check(before.lookup[item.key] == item)
            val src = File(item.file.path)
            if (tag == null) Files.delete(src.toPath())
            else {
                val output = File(src.parentFile, stickerName(item.pack, tag, item.name))
                Files.move(src.toPath(), output.toPath(), StandardCopyOption.ATOMIC_MOVE)
            }
        }
        if (tag == null) store.updateProfile(id) {
            if (item.pack !in after.packs) it.movedPack(item.pack, null) else it.copy(
                recentStickers = it.recentStickers - item.key, favoriteStickers = it.favoriteStickers - item.key,
                stickerRevisions = it.stickerRevisions - item.key)
        }
    }

    suspend fun rename(id: Long, pack: String, title: String?) {
        if (title == null) return remove(StickerBatch(load(id), listOf(pack)))
        change(id) { root, before ->
            require(pack in before.packs && StickerFiles.title(pack) == pack)
            require(StickerFiles.title(title) == title && !File(root, title).exists())
            Files.move(File(root, pack).toPath(), File(root, title).toPath(), StandardCopyOption.ATOMIC_MOVE)
        }
        store.updateProfile(id) { it.movedPack(pack, title) }
    }

    private fun checkedFiles(batch: StickerBatch, root: File, before: StickerIndex): List<File> {
        check(batch.matches(before))
        return batch.entries.map { item ->
            val file = File(item.file.path)
            val dir = File(root, item.pack)
            check(file.parentFile == dir && !Files.isSymbolicLink(dir.toPath()) && !Files.isSymbolicLink(file.toPath()))
            check(file.isFile && file.length() == item.file.bytes && file.lastModified() == item.file.modified)
            file
        }
    }

    suspend fun prepareShare(batch: StickerBatch) = lock.withLock {
        val account = batch.account
        check(store.accountId == account && !store.changing)
        val root = folder(account)
        val before = index(account) ?: read(account, root)
        withContext(Dispatchers.IO) {
            val files = checkedFiles(batch, root, before).zip(batch.entries) { file, item -> file to item.filename }
            val uris = store.app.shareCopies(account, files)
            val types = uris.map { store.app.contentResolver.getType(it) ?: "application/octet-stream" }.distinct()
            val type = types.singleOrNull() ?: if (types.all { it.startsWith("image/") }) "image/*" else "*/*"
            fileIntent(uris, type, batch.packs.first())
        }
    }

    suspend fun remove(batch: StickerBatch) {
        val id = batch.account
        val after = change(id) { root, before ->
            val files = checkedFiles(batch, root, before)
            for (file in files) {
                if (store.accountId != id || store.changing) break
                file.delete()
            }
            batch.packs.forEach { File(root, it).delete() } // Only empty directories can be removed.
        }
        store.updateProfile(id) { batch.afterRemoval(it, after) }
        check(batch.packs.none { it in after.packs })
    }

    fun archiveMessages(id: Long, predicate: (String?) -> Boolean) = flow {
        val ids = store.client.rpc<List<Long>>("get_chat_media", id, null, "Webxdc", null, null)
        for (batch in ids.asReversed().asSequence().chunked(64)) {
            val messages = store.client.getMessages(id, batch)
            for (msgId in batch) {
                val m = (messages[msgId] as? MessageResult.Message)?.message ?: continue
                if (m.id == msgId && predicate(m.fileName) && !m.needsDownload && m.file != null) emit(m)
            }
        }
    }

    private fun collection(root: File, pack: String): File {
        require(StickerFiles.title(pack) == pack)
        return File(root, pack).also { require(!Files.isSymbolicLink(it.toPath()) && (it.isDirectory || it.mkdir())) }
    }

    private fun seed(root: File) {
        val marker = File(root, ".minai-v1")
        if (marker.exists()) return
        val pack = "Minai"
        val dir = collection(root, pack)
        val sprites = BitmapFactory.decodeResource(store.app.resources, R.drawable.minai_sprites)
        val night = BitmapFactory.decodeResource(store.app.resources, R.drawable.minai_sprites_dark)
        val tags = listOf("😄", "💌", "👋", "😏")
        try {
            for ((index, tag) in tags.withIndex()) {
                val bounds = MinaiFrames.cells[index]
                val (x, y, w, h) = bounds
                val pixel = IntArray(w * h)
                val dark = IntArray(w * h)
                sprites.getPixels(pixel, 0, w, x, y, w, h)
                night.getPixels(dark, 0, w, x, y, w, h)
                // The two sprite sheets have identical artwork on white and #0D1117.
                for (i in pixel.indices) {
                    val fg = pixel[i]
                    val bg = dark[i]
                    val transparent = ((Color.red(fg) - Color.red(bg) + Color.green(fg) - Color.green(bg) +
                        Color.blue(fg) - Color.blue(bg)) * 255 / 712).coerceIn(0, 255)
                    val alpha = 255 - transparent
                    fun channel(c: Int) = ((c - transparent) * 255 / alpha.coerceAtLeast(1)).coerceIn(0, 255)
                    pixel[i] = if (alpha < 6) 0 else Color.argb(alpha, channel(Color.red(fg)), channel(Color.green(fg)), channel(Color.blue(fg)))
                }
                val tile = Bitmap.createBitmap(pixel, w, h, Bitmap.Config.ARGB_8888)
                val bytes = ByteArrayOutputStream()
                check(tile.compress(Bitmap.CompressFormat.PNG, 100, bytes))
                tile.recycle()
                AtomicFile(File(dir, stickerName(pack, tag, "minai-${index + 1}.png"))).replace(bytes.toByteArray())
            }
            AtomicFile(marker).replace(byteArrayOf(1))
        } finally {
            sprites.recycle()
            night.recycle()
        }
    }
}

internal object MinaiFrames {
    val cells = listOf(intArrayOf(100, 72, 188, 245), intArrayOf(287, 28, 180, 246),
        intArrayOf(482, 54, 176, 278), intArrayOf(680, 71, 144, 264))
}
