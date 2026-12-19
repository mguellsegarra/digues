package dev.ondori.digues.domain

import dev.ondori.digues.media.MediaFile
import java.util.regex.Pattern
import kotlinx.serialization.Serializable

@Serializable
internal data class PackSource(val chat: Long, val revision: Int)

internal data class Sticker(val pack: String, val tag: String, val name: String, val file: MediaFile) {
    val key = "$pack/$name"
    val filename = stickerName(pack, tag, name)
    val symbols = StickerIndex.symbols(tag)
}

internal fun stickerName(pack: String, tag: String, name: String): String {
    require(StickerFiles.title(pack) == pack && StickerFiles.validName(name) && StickerFiles.accepts(name))
    require(tag.none { it.isISOControl() || it in "_/\\" || it in '\u202A'..'\u202E' } && tag.toByteArray().size <= 32)
    return "${pack}__${tag}__$name"
}

internal class StickerIndex(val account: Long, val files: List<Sticker>) {
    val lookup = files.associateBy { it.key }
    val packs = files.groupBy { it.pack }.toSortedMap()
    private val byEmoji = files.flatMap { sticker -> sticker.symbols.map { it to sticker } }
        .groupBy({ it.first }, { it.second })
    private val byPack = packs.mapValues { (_, entries) ->
        buildMap {
            for (sticker in entries) {
                if (sticker.file.tgs) for (key in sticker.symbols) putIfAbsent(key, sticker.file)
            }
        }
    }
    private val supported = byPack.filterValues { it.size >= 100 }.keys

    // The threshold only applies when choosing a new pack. Removing one tag should not turn the rest off.
    fun animationPacks(chosen: String?): List<String> = packs.keys.filter { it in supported || it == chosen }

    fun order(prefs: ProfileOptions) = (prefs.stickerOrder.filter { it in packs } + packs.keys).distinct()
    fun reordered(prefs: ProfileOptions, after: List<String>): ProfileOptions {
        val before = order(prefs)
        if (before == after || before.size != after.size || after.toSet() != packs.keys) return prefs
        // Preserve the implicit alphabetic tail when moving two explicitly ordered packs.
        val changed = before.indices.last { before[it] != after[it] } + 1
        val explicit = prefs.stickerOrder.count { it in packs }
        return prefs.copy(stickerOrder = after.take(maxOf(explicit, changed)))
    }

    fun suggestions(text: String): List<Sticker> = single(text)?.let(byEmoji::get).orEmpty()
    fun animated(text: String, pack: String?) = pack?.let(byPack::get)?.let { it[single(text)] }
    fun ready(pack: PackManifest) = pack.entries.all { "${pack.name}/${it.name}" in lookup }
    fun filter(q: String) = if (q.isEmpty()) files else files.filter {
        it.pack.contains(q, true) || it.name.substringBeforeLast('.').contains(q, true) || key(q) in key(it.tag)
    }

    companion object {
        private fun key(value: String) = buildString {
            value.codePoints().forEach { if (it != 0xfe0f && it !in 0x1f3fb..0x1f3ff) appendCodePoint(it) }
        }
        private val emojiKeys by lazy { EmojiCatalog.symbols.mapTo(hashSetOf(), ::key) }
        private val clusters = Pattern.compile("\\X")
        fun firstTag(text: String): String {
            val m = clusters.matcher(text)
            while (m.find()) {
                val value = m.group()
                if (value.isBlank() || value[0].category in setOf(CharCategory.CONTROL, CharCategory.FORMAT) ||
                    value.any { it in "_/\\" }) continue
                return value.takeIf { it.toByteArray().size <= 32 }.orEmpty()
            }
            return ""
        }
        private fun single(text: String): String? {
            if (text.isEmpty() || text.length > 36) return null
            val trimmed = text.trim()
            if (!clusters.matcher(trimmed).matches()) return null
            return key(trimmed).takeIf { it.isNotBlank() }
        }
        fun symbols(text: String): Set<String> = buildSet {
            val m = clusters.matcher(text)
            while (m.find()) {
                val value = key(m.group())
                if (value.isNotEmpty() && value in emojiKeys) add(value)
            }
        }
    }
}

internal val PackManifest.part get() = "$name/${entries.first().name}"
internal fun PackManifest.update(prefs: ProfileOptions, chat: Long) =
    prefs.stickerRevisions[part]?.let { it.chat == chat && revision > it.revision } == true

internal fun ProfileOptions.movedPack(from: String, to: String?): ProfileOptions {
    fun String.transform(): String? = if (startsWith("$from/")) to?.let { "$it/" + substringAfter('/') } else this
    return copy(
        stickerOrder = stickerOrder.mapNotNull { if (it == from) to else it }.distinct(),
        favoriteStickers = favoriteStickers.mapNotNull { it.transform() },
        recentStickers = recentStickers.mapNotNull { it.transform() },
        animatedEmoji = if (animatedEmoji == from) to else animatedEmoji,
        stickerRevisions = stickerRevisions.mapNotNull { (k, v) -> k.transform()?.let { it to v } }.toMap()
    )
}
