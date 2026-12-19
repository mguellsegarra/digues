package dev.ondori.digues.domain

internal data class StickerDocument(val id: String, val name: String, val folder: Boolean = false)

internal data class StickerTarget(val pack: String, val tag: String, val name: String) {
    val key = "$pack/$name"
    val filename = stickerName(pack, tag, name)
}

internal fun stickerTarget(title: String, fallback: String, keepPack: Boolean): StickerTarget? {
    if (!StickerFiles.accepts(title) || title.startsWith('.') || title.any { it.isISOControl() || it in "/\\" }) return null
    val parts = title.split("__", limit = 3)
    val encoded = parts.size == 3 && parts.first().isNotBlank() && parts.last().isNotBlank()
    val name = if (encoded) parts.last() else title
    if (!StickerFiles.validName(name)) return null
    val pack = if (keepPack && encoded) StickerFiles.title(parts.first()) ?: return null else fallback
    val tag = if (encoded) StickerFiles.emoji(title).orEmpty() else ""
    return runCatching { StickerTarget(pack, tag, name) }.getOrNull()
}

// A provider may expose aliases, cycles, and partial directory listings. Enumerate before writing anything.
internal fun stickerTree(root: String, visit: (String, (StickerDocument) -> Unit) -> Unit): List<StickerDocument> {
    val pending = ArrayDeque<String>()
    pending.addLast(root)
    val seen = hashSetOf(root)
    val files = mutableListOf<StickerDocument>()
    var rows = 0
    while (pending.isNotEmpty()) {
        visit(pending.removeFirst()) { row ->
            require(++rows <= 8192)
            if (row.id.isNotBlank() && seen.add(row.id) && !row.name.startsWith('.')) {
                if (row.folder) pending.addLast(row.id)
                else if (StickerFiles.accepts(row.name)) files.add(row)
            }
        }
    }
    return files
}

internal data class StickerImport(val added: Int, val skipped: Int, val existing: Int)
