package dev.ondori.digues.domain

import dev.ondori.digues.core.wire
import kotlin.math.roundToInt
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

@Serializable
internal data class PollOption(val id: String, val text: String)

@Serializable
internal data class PollDraft(
    val question: String = "",
    val options: List<String> = listOf("", ""),
    val anonymous: Boolean = true,
    val multiple: Boolean = false,
    val quiz: Boolean = false,
    val correct: Int? = null,
    val explanation: String = ""
) {
    val valid get() = options.mapIndexedNotNull { i, value -> value.trim().takeIf(String::isNotEmpty)?.let { i to it } }.take(MAX)
    val canSend get() = question.isNotBlank() && valid.size >= 2 && (!quiz || valid.any { it.first == correct })
    fun creation(creator: String): PollUpdate {
        check(canSend)
        val rows = valid
        val entries = rows.mapIndexed { i, (_, value) -> PollOption("o${i + 1}", value) }
        return PollUpdate(1, "create", question.trim(), entries, anonymous, multiple && !quiz, quiz,
            if (quiz) entries[rows.indexOfFirst { it.first == correct }].id else null,
            if (quiz) explanation.trim().ifEmpty { null } else null, creator)
    }
    fun moved(from: Int, to: Int): PollDraft {
        require(from in options.indices && to in options.indices)
        val order = options.indices.toMutableList()
        order.add(to, order.removeAt(from))
        return copy(options = order.map(options::get), correct = correct?.let { order.indexOf(it) })
    }
    fun removed(i: Int): PollDraft {
        require(options.size > 2 && i in options.indices)
        val order = options.indices.toMutableList().apply { removeAt(i) }
        return copy(options = order.map(options::get), correct = correct?.let { order.indexOf(it).coerceAtLeast(0) })
    }
    companion object {
        const val MAX = 10
        const val FILE = "digues-poll-1.0.0.xdc"
        const val SOURCE = "https://digues.me/apps/poll"
    }
}

@Serializable
internal data class PollUpdate(
    val v: Int, val t: String, val q: String? = null, val opts: List<PollOption>? = null,
    val anon: Boolean? = null, val multi: Boolean? = null, val quiz: Boolean? = null, val correct: String? = null,
    val exp: String? = null, val creator: String? = null, val voter: String? = null, val name: String? = null,
    val ids: List<String>? = null, val by: String? = null
) {
    fun envelope(after: PollState) = buildJsonObject {
        put("payload", wire.encodeToJsonElement(this@PollUpdate))
        if (t == "create") put("document", after.question)
        put("summary", after.summary)
    }.toString()
}

internal data class PollState(
    val question: String, val options: List<PollOption>, val anonymous: Boolean, val multiple: Boolean,
    val quiz: Boolean, val correct: String?, val explanation: String, val creator: String,
    val closed: Boolean = false, val votes: Map<String, List<String>> = emptyMap(),
    val names: Map<String, String> = emptyMap()
) {
    val total get() = votes.size
    fun count(id: String) = votes.values.count { id in it }
    fun percentage(id: String) = if (total == 0) 0 else (count(id) * 100.0 / total).roundToInt()
    fun voters(id: String? = null): List<Pair<String, String>> {
        if (anonymous) return emptyList()
        return votes.filterValues { id == null || id in it }.keys.map { it to (names[it] ?: it) }
            .sortedBy { it.second.lowercase() }
    }
    fun canClose(self: String, sender: Boolean) = !closed && (sender || creator.isNotBlank() && creator == self)
    fun results(voter: String) = closed || voter in votes
    fun canRetract(voter: String) = !closed && !quiz && voter in votes

    // The mini-app uses an English summary on the wire, independently of the local UI language.
    val summary: String get() {
        val noun = if (quiz) if (total == 1) "answer" else "answers" else if (total == 1) "vote" else "votes"
        return if (!closed) "$total $noun" else if (total == 0) "Final results" else "Final results · $total $noun"
    }

    fun apply(update: PollUpdate): PollState {
        if (update.v != 1 || closed) return this
        val voter = update.voter.orEmpty()
        return when (update.t) {
            "close" -> if (creator.isEmpty() || update.by == creator) copy(closed = true) else this
            "retract" -> if (canRetract(voter)) copy(votes = votes - voter, names = names - voter) else this
            "vote" -> {
                if (voter.isBlank() || quiz && voter in votes) return this
                val valid = options.mapTo(mutableSetOf()) { it.id }
                val unique = update.ids.orEmpty().filter(valid::contains).distinct()
                if (unique.isEmpty()) return this
                val name = update.name?.trim().orEmpty()
                copy(votes = votes + (voter to if (multiple) unique else unique.take(1)),
                    names = if (!anonymous && name.isNotEmpty()) names + (voter to name) else names)
            }
            else -> this
        }
    }

    fun vote(voter: String, self: String, name: String, choices: List<String>) = PollUpdate(1, "vote",
        voter = voter, name = if (anonymous) null else name.ifBlank { self }, ids = choices)

    companion object {
        fun create(update: PollUpdate): PollState? {
            if (update.v != 1 || update.t != "create") return null
            val q = update.q?.trim()?.takeIf(String::isNotEmpty) ?: return null
            val choices = update.opts.orEmpty().filter { it.id.isNotEmpty() && it.text.isNotBlank() }
                .distinctBy { it.id }.map { it.copy(text = it.text.trim()) }
            if (choices.size !in 2..PollDraft.MAX) return null
            val quiz = update.quiz == true
            return PollState(q, choices, update.anon != false, !quiz && update.multi == true, quiz,
                update.correct.takeIf { quiz }, if (quiz) update.exp.orEmpty().trim() else "", update.creator.orEmpty())
        }

        fun reduce(updates: JsonArray, initial: PollState? = null): PollState? {
            var state = initial
            for (entry in updates) {
                val payload = (entry as? JsonObject)?.field("payload") ?: continue
                val update = runCatching { wire.decodeFromJsonElement<PollUpdate>(payload) }.getOrNull() ?: continue
                state = state?.apply(update) ?: create(update)
            }
            return state
        }
    }
}
