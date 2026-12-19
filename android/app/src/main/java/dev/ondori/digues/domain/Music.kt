package dev.ondori.digues.domain

internal data class Music(val title: String?, val artist: String?) {
    companion object {
        private val whitespace = Regex("""[\p{Z}\p{Cc}\u202a-\u202e\u2066-\u2069]+""")

        private fun tag(value: String?): String? {
            val clipped = value?.take(256)?.dropLastWhile(Char::isHighSurrogate) ?: return null
            return clipped.replace(whitespace, " ").trim().ifEmpty { null }
        }

        fun fromTags(title: String?, artist: String?, albumArtist: String?): Music? {
            val name = tag(title)
            val author = tag(artist) ?: tag(albumArtist)
            return if (name == null && author == null) null else Music(name, author)
        }

        fun time(position: Long, total: Long): String {
            val hours = position >= 3600 || total >= 3600
            fun stamp(seconds: Long): String {
                val formatted = DisplayTime.duration(seconds)
                return if (!hours || seconds >= 3600) formatted else "0:" + formatted.padStart(5, '0')
            }
            return stamp(position) + " / " + if (total > 0) stamp(total) else "-:--"
        }
    }
}
