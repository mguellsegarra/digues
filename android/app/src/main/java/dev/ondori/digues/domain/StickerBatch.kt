package dev.ondori.digues.domain

/** Freeze what the user saw while the confirmation or system picker is on screen. */
internal class StickerBatch(index: StickerIndex, names: List<String>) {
    val account = index.account
    private val groups = names.distinct().associateWith { index.packs.getValue(it) }
    val packs = groups.keys
    val entries = groups.values.flatten()

    init {
        require(entries.isNotEmpty() && entries.all { it.file.account == account })
    }

    fun matches(index: StickerIndex) = index.account == account && groups.all { (name, items) ->
        index.packs[name] == items
    }

    fun afterRemoval(prefs: ProfileOptions, remaining: StickerIndex): ProfileOptions {
        require(remaining.account == account)
        val removed = entries.filter { it.key !in remaining.lookup }.mapTo(hashSetOf()) { it.key }
        val empty = packs - remaining.packs.keys
        fun keep(key: String) = key !in removed && key.substringBefore('/') !in empty
        return prefs.copy(
            stickerOrder = prefs.stickerOrder - empty,
            favoriteStickers = prefs.favoriteStickers.filter(::keep),
            recentStickers = prefs.recentStickers.filter(::keep),
            animatedEmoji = prefs.animatedEmoji?.takeUnless { it in empty },
            stickerRevisions = prefs.stickerRevisions.filterKeys(::keep)
        )
    }
}
