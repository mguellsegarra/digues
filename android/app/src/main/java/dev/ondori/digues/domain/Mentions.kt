package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import kotlinx.serialization.Serializable

internal data class MentionQuery(val start: Int, val end: Int, val text: String)
internal data class Mention(val start: Int, val end: Int, val contact: ContactInfo)
internal val ContactInfo.token get() = displayName.ifBlank { address }

internal data class MentionRoster(val members: List<ContactInfo> = emptyList()) {
    private val byAddress = members.filter { it.address.isNotBlank() }.associateBy { it.address.lowercase() }
    private val names = members.filter { it.displayName.isNotBlank() }.sortedByDescending { it.displayName.length }
        .groupBy { it.displayName.first().lowercaseChar() }

    fun suggestions(query: String) = members.filter { contact ->
        contact.id != 1L && contact.token.isNotBlank() && (query.isEmpty() || contact.displayName.contains(query, true) ||
            contact.address.startsWith(query, true))
    }

    fun spans(text: String): List<Mention> {
        if (members.isEmpty() || '@' !in text) return emptyList()
        val result = mutableListOf<Mention>()
        var i = 0
        while (i < text.lastIndex) {
            if (text[i] != '@' || i > 0 && !text[i - 1].isWhitespace()) {
                i++
                continue
            }
            val start = i + 1
            var end = start
            while (end < text.length && !text[end].isWhitespace()) end++
            val address = text.substring(start, end).trimEnd { it in ".,;:!?)]}\"'>" }
            val exact = if ('@' in address) byAddress[address.lowercase()] else null
            val contact = exact ?: names[text[start].lowercaseChar()]?.firstOrNull {
                val name = it.displayName
                text.regionMatches(start, name, 0, name.length, true) && endsToken(text, start + name.length)
            }
            if (contact == null) i++ else {
                val stop = start + if (exact != null) address.length else contact.displayName.length
                result += Mention(i, stop, contact)
                i = stop
            }
        }
        return result
    }

    companion object {
        fun query(text: String, caret: Int): MentionQuery? {
            if (caret !in 1..text.length) return null
            for (i in caret - 1 downTo maxOf(0, caret - 64)) {
                if (text[i].isWhitespace()) return null
                if (text[i] == '@' && (i == 0 || text[i - 1].isWhitespace()))
                    return MentionQuery(i, caret, text.substring(i + 1, caret))
            }
            return null
        }
        private fun endsToken(s: String, i: Int): Boolean {
            fun word(c: Char?) = c == '_' || c?.isLetterOrDigit() == true
            val join = s.getOrNull(i) ?: return true
            val next = s.getOrNull(i + 1)
            return !word(join) && !(join in "-.+" && (word(next) || next != null && next in "-.+"))
        }
    }
}

@Serializable
internal data class MentionUsage(val counts: Map<String, Int> = emptyMap(), val recent: List<String> = emptyList()) {
    fun used(id: String, history: MentionUsage = MentionUsage()): MentionUsage = copy(
        counts = counts + (id to (maxOf(counts[id] ?: 0, history.counts[id] ?: 0).coerceAtMost(Int.MAX_VALUE - 1) + 1)),
        recent = (listOf(id) + recent).distinct().take(400)
    )

    fun sent(text: String, roster: MentionRoster, history: MentionUsage) = roster.spans(text).fold(this) { current, value ->
        if (value.contact.id == 1L) current else current.used("member-${value.contact.id}", history)
    }

    fun <T> rank(items: List<T>, history: MentionUsage, id: (T) -> String): List<T> {
        if (items.size <= 1 || counts.isEmpty() && history.counts.isEmpty()) return items
        val order = (recent + history.recent).distinct().withIndex().associate { it.value to it.index }
        return items.sortedWith(compareByDescending<T> { maxOf(counts[id(it)] ?: 0, history.counts[id(it)] ?: 0) }
            .thenBy { order[id(it)] ?: Int.MAX_VALUE })
    }

    companion object {
        fun history(messages: List<ChatMessage>, roster: MentionRoster): MentionUsage {
            val counts = mutableMapOf<String, Int>()
            val order = linkedSetOf<String>()
            for (m in messages) {
                if (!m.isOutgoing || '@' !in m.text) continue
                for (mention in roster.spans(m.text)) {
                    if (mention.contact.id == 1L) continue
                    val key = "member-${mention.contact.id}"
                    counts[key] = (counts[key] ?: 0) + 1
                    order.remove(key)
                    order.add(key)
                }
            }
            return MentionUsage(counts, order.toList().asReversed())
        }
    }
}

internal data class BotCommand(val name: String, val description: String, val bot: ContactInfo? = null)
internal object BotCommands {
    private val statusPattern = Regex("""^\s*/([A-Za-z0-9_]{1,32})(?:@\S+)?\s*(?:[-–—:]\s*(.*?))?\s*$""")
    private val token = Regex("""(?<![\p{L}\d_/])/([A-Za-z0-9_]{1,32})(?![\p{L}\d_/])""")

    fun parse(status: String, bot: ContactInfo? = null) = status.lines().mapNotNull { line ->
        statusPattern.matchEntire(line)?.let { BotCommand(it.groupValues[1], it.groupValues[2], bot) }
    }
    fun spans(text: String) = token.findAll(text).map { it.range to it.value }.toList()

    fun commands(bots: List<ContactInfo>, messages: List<ChatMessage>): List<BotCommand> {
        val first = bots.firstOrNull() ?: return emptyList()
        val ids = bots.mapTo(mutableSetOf()) { it.id }
        val commands = bots.flatMap { parse(it.status, it) }.toMutableList()
        for (m in messages.asReversed()) {
            val bot = m.fromId in ids
            if (!bot && (!m.isOutgoing || !m.text.trimStart().startsWith('/'))) continue
            for (match in token.findAll(m.text)) {
                commands += BotCommand(match.groupValues[1], "", first)
                if (!bot) break
            }
        }
        return commands.distinctBy { it.name.lowercase() }
    }

    fun suggestions(text: String, commands: List<BotCommand>): List<BotCommand> {
        if (!text.startsWith('/') || text.any(Char::isWhitespace)) return emptyList()
        val query = text.drop(1)
        return commands.filter { it.name.startsWith(query, true) }
    }
}
