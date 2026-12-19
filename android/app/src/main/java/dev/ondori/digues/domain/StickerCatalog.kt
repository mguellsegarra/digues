package dev.ondori.digues.domain

import java.text.Normalizer
import kotlinx.serialization.json.*
import kotlin.random.Random

private val spaces = Regex("[\\p{Z}\\s]+")
private val partSuffix = Regex(" [0-9]+ of [0-9]+$")
private val partId = Regex("-[0-9]+-[0-9]+")

internal fun catalogTerm(value: String) = Normalizer.normalize(value, Normalizer.Form.NFKD)
    .filterNot { it in '\u0300'..'\u036f' }.lowercase().trim().replace(spaces, " ")

internal fun PackManifest.matches(ref: StickerRef?, title: String?): Boolean {
    if (ref == null) return title != null && name == title
    if (id == ref.part) return true
    if (id == null) {
        if (name != title) return false
    } else if (id != ref.pack && !(id.startsWith(ref.pack) && partId.matches(id.drop(ref.pack.length)))) {
        return false
    }
    return ref.number == null || entries.any { it.name.startsWith("${ref.number}.") }
}

internal data class CatalogEntry(
    val id: String, val title: String, val count: Int, val cover: String, val previews: List<String>,
    val emojis: List<String>, val revision: Int
) {
    val packTitle = StickerFiles.packName(title.replace(partSuffix, "")) ?: title
    private val ref = StickerRef(id, id, null, null)
    private val foldedTitle = catalogTerm(title)
    private val foldedId = catalogTerm(id)
    private val normalizedEmojis = emojis.map { it.replace("\uFE0F", "") }

    fun matches(pack: PackManifest) = pack.matches(ref, packTitle)
    fun current(pack: PackManifest) = matches(pack) && pack.revision >= maxOf(1, revision)
    fun contains(query: String, words: List<String>, emoji: String) =
        (query.isNotEmpty() && (query in foldedTitle || query in foldedId ||
            (words.size > 1 && words.all { it in foldedTitle }))) ||
            (emoji.isNotEmpty() && normalizedEmojis.any { emoji in it })
}

internal class StickerCatalog(
    val entries: List<CatalogEntry>, val chips: List<String>, val top: Int,
    val lucky: Boolean, val query: String, val full: Boolean
) {
    val featured = entries.take(top)
    val rest = entries.drop(top)

    fun filter(input: String): List<CatalogEntry> {
        val query = catalogTerm(input)
        val emoji = input.trim().replace("\uFE0F", "")
        if (query.isEmpty() && emoji.isEmpty()) return entries
        val words = query.split(' ')
        return entries.filter { it.contains(query, words, emoji) }
    }

    companion object {
        fun shuffled(entries: List<CatalogEntry>, random: Random = Random.Default): List<CatalogEntry> {
            if (entries.size < 2) return entries
            val result = entries.shuffled(random)
            return if (result != entries) result else entries.toMutableList().apply {
                java.util.Collections.swap(this, 0, lastIndex)
            }
        }

        private fun String.clean() = filterNot { it.isISOControl() || it.category == CharCategory.FORMAT }
            .trim().take(180).dropLastWhile { it.isHighSurrogate() }

        private fun JsonObject.strings(name: String) = array(name).orEmpty().mapNotNull {
            (it as? JsonPrimitive)?.takeIf(JsonPrimitive::isString)?.content?.clean()?.takeIf(String::isNotBlank)
        }

        fun read(archive: AppArchive): StickerCatalog {
            val shelf = if ("shelf.json" in archive.entries)
                runCatching { archive.json("shelf.json", 4096).jsonObject }.getOrNull() else null
            val initial = shelf?.string("view") ?: shelf?.string("kind")
            val query = if (initial == "search") shelf?.string("query")?.clean().orEmpty() else ""
            val index = if ("index.json" in archive.entries) runCatching {
                archive.json("index.json", 2 shl 20).jsonObject.takeIf { it.int("v") == 2 }
            }.getOrNull() else null
            val rich = index?.array("packs")?.let { rows(archive, it, true) }.orEmpty()
            if (index != null && rich.isNotEmpty()) {
                // Compact rows never reserve a strip, including after a broken featured row.
                val top = rich.take((index.int("top") ?: 5).coerceIn(0, rich.size)).takeWhile { it.previews.size > 1 }.size
                return StickerCatalog(rich, index.strings("suggest").distinct().take(8), top, initial == "lucky", query, true)
            }
            val legacy = rows(archive, archive.json("packs.json", 2 shl 20).jsonArray, false)
            require(legacy.isNotEmpty())
            return StickerCatalog(legacy, emptyList(), legacy.size, initial == "lucky", query, false)
        }

        private fun rows(archive: AppArchive, rows: JsonArray, v2: Boolean): List<CatalogEntry> {
            if (rows.size !in 1..2000) return emptyList()
            val seen = mutableSetOf<String>()
            fun valid(path: String) = StickerFiles.accepts(path) &&
                (archive.entries[path]?.size ?: -1) in 1..StickerFiles.limit(path).toLong()
            return rows.mapNotNull { value ->
                val item = value as? JsonObject ?: return@mapNotNull null
                val id = item.string("id")?.trim()?.takeIf { it.isNotBlank() && it.toByteArray().size <= 512 &&
                    it.none { c -> c.isISOControl() || c.category == CharCategory.FORMAT } } ?: return@mapNotNull null
                val title = item.string("title")?.clean()?.takeIf(String::isNotBlank) ?: return@mapNotNull null
                val count = item.int("count")?.takeIf { it > 0 }?.coerceAtMost(1000) ?: return@mapNotNull null
                val previews = item.strings("preview").take(5).filter(::valid).distinct()
                val cover = (if (v2) item.string("cover")?.takeIf(::valid) else null)
                    ?: previews.firstOrNull() ?: return@mapNotNull null
                if (!seen.add(id)) return@mapNotNull null
                CatalogEntry(id, title, count, cover, previews.ifEmpty { listOf(cover) }, item.strings("emojis"),
                    maxOf(0, item.int("rev") ?: 0))
            }
        }
    }
}
