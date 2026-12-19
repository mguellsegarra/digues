package dev.ondori.digues.domain

internal object EmojiCatalog {
    private class Entry(val symbol: String) {
        private val name = unicodeName(symbol)
        val words = name.split(' ', '-')
        val moods = EmojiMood.entries.filter { mood -> mood.words.any(name::contains) }
    }

    val symbols = EmojiCategory.entries.flatMap { it.emoji }
    private val named by lazy { symbols.map(::Entry) }
    private val filtered by lazy {
        EmojiMood.entries.associateWith { mood -> named.filter { mood in it.moods }.map { it.symbol } }
    }

    private fun unicodeName(emoji: String): String = buildString {
        var offset = 0
        while (offset < emoji.length) {
            val value = emoji.codePointAt(offset)
            Character.getName(value)?.let {
                if (isNotEmpty()) append(' ')
                append(it)
            }
            offset += Character.charCount(value)
        }
    }

    fun matches(emoji: String, mood: EmojiMood): Boolean = mood.words.any(unicodeName(emoji)::contains)

    fun forMood(mood: EmojiMood) = filtered.getValue(mood)

    fun search(query: String, labels: Map<EmojiMood, String>): List<String> {
        val tokens = query.uppercase().split(' ').filter(String::isNotBlank)
        if (tokens.isEmpty()) return emptyList()
        val term = tokens.joinToString(" ")
        val matching = EmojiMood.entries.filter { it.name.startsWith(term) || labels[it]?.uppercase()?.startsWith(term) == true }
        return named.filter { entry ->
            entry.symbol == term || tokens.all { word -> entry.words.any { it.startsWith(word) } } ||
                entry.moods.any { it in matching }
        }.map { it.symbol }
    }
}

internal fun ProfileOptions.noteEmoji(value: String) =
    copy(recentEmoji = (listOf(value) + recentEmoji).distinct().take(recentEmojiLimit))
