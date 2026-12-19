package dev.ondori.digues.domain

import kotlinx.serialization.json.*

internal data class PackEntry(val path: String, val name: String, val emoji: String)
internal data class PackManifest(
    val name: String, val entries: List<PackEntry>, val revision: Int, val id: String?, val cover: PackEntry? = null
) {
    companion object {
        fun read(archive: AppArchive): PackManifest {
            val root = archive.json("stickers.json", 256 * 1024).jsonObject
            require(root.int("v") == 1)
            val title = requireNotNull(StickerFiles.packName(root.string("title").orEmpty()))
            val items = requireNotNull(root.array("files"))
            require(items.size in 1..200)
            val known = mutableSetOf<String>()
            var bytes = 0L
            val accepted = items.mapNotNull { element ->
                val item = element.jsonObject
                val name = item.string("n") ?: return@mapNotNull null
                val path = item.string("f") ?: return@mapNotNull null
                if (path.isEmpty() || !StickerFiles.accepts(name) || !StickerFiles.validName(name) || !known.add(name)) return@mapNotNull null
                val entry = requireNotNull(archive.entries[path])
                require(entry.size in 1..StickerFiles.limit(name).toLong())
                bytes += entry.size
                require(bytes <= 24 * 1024 * 1024)
                val emoji = StickerIndex.firstTag(item.string("e").orEmpty())
                PackEntry(path, name, emoji)
            }
            require(accepted.isNotEmpty())
            val path = root.string("cover")
            val cover = accepted.firstOrNull { it.path == path && it.name.endsWith(".tgs", true) }
            return PackManifest(title, accepted, maxOf(1, root.int("rev") ?: 1), root.string("id"), cover)
        }
    }
}

