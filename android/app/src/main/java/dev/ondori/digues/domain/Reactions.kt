package dev.ondori.digues.domain

internal object Reactions {
    val defaults = listOf("👍", "👎", "❤️", "🔥", "🥰", "👏", "😁")

    fun ranked(profile: ProfileOptions, mine: String? = null): List<String> {
        val recent = profile.recentEmoji.withIndex().associate { it.value to it.index }
        val ordered = profile.emojiUsage.keys.sortedWith(compareByDescending<String> { profile.emojiUsage[it] }
            .thenBy { recent[it] ?: Int.MAX_VALUE }.thenBy { it })
        val result = (ordered + defaults).distinctBy(::normalized).take(7).toMutableList()
        if (mine != null && result.none { normalized(it) == normalized(mine) }) result[result.lastIndex] = mine
        return result
    }

    fun normalized(emoji: String) = emoji.replace("\uFE0F", "")

    fun note(profile: ProfileOptions, emoji: String) = profile.noteEmoji(emoji).copy(
        emojiUsage = profile.emojiUsage + (emoji to ((profile.emojiUsage[emoji] ?: 0) + 1))
    )
}
