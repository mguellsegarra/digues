package dev.ondori.digues.domain

import java.util.Locale
import kotlinx.serialization.json.*
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

internal data class SpeechServer(val base: HttpUrl) {
    val origin = base.newBuilder().encodedPath("/").query(null).fragment(null).build().toString()
    val key get() = "transcription:$origin"

    fun endpoint(narrate: Boolean = false): HttpUrl {
        val path = base.encodedPath.trimEnd('/').removeSuffix("/audio/transcriptions").removeSuffix("/audio/speech")
        val prefix = if (path.endsWith("/v1")) path else "$path/v1"
        return base.newBuilder().encodedPath(prefix + if (narrate) "/audio/speech" else "/audio/transcriptions").build()
    }

    companion object {
        private val loopback = setOf("localhost", "127.0.0.1", "::1")
        fun parse(source: String): SpeechServer? {
            val text = source.trim()
            if (text.any { it.isISOControl() || it == '\\' }) return null
            val authority = when {
                text.startsWith("https://", true) -> text.drop(8)
                text.startsWith("http://", true) -> text.drop(7)
                else -> return null
            }.takeWhile { it != '/' && it != '?' && it != '#' }
            if (authority.isBlank() || '@' in authority) return null
            return text.toHttpUrlOrNull()?.takeIf {
                (it.isHttps || it.host in loopback) && it.username.isEmpty() && it.password.isEmpty() && it.fragment == null
            }?.let(::SpeechServer)
        }
    }
}

internal data class SpeechConfig(val url: String, val model: String?, val language: String?, val apiKey: String?) {
    override fun toString() = "SpeechConfig(server=${SpeechServer.parse(url)?.origin})"

    fun encode(): String {
        val builder = HttpUrl.Builder().scheme("https").host("configure").addQueryParameter("url", url)
        model?.let { builder.addQueryParameter("model", it) }
        language?.let { builder.addQueryParameter("lang", it) }
        apiKey?.let { builder.addQueryParameter("key", it) }
        return "digues-stt://configure?" + builder.build().encodedQuery
    }

    companion object {
        fun parse(text: String): SpeechConfig? {
            if (text.length > 16_384) return null
            val raw = text.trim()
            val values = when {
                raw.startsWith("digues-stt:", true) -> {
                    val query = raw.substringAfter('?', "").replace("+", "%2B")
                    val parsed = ("https://configure/?" + query).toHttpUrlOrNull() ?: return null
                    val names = parsed.queryParameterNames
                    if (names.size != parsed.querySize || names.map { it.lowercase() }.distinct().size != names.size) return null
                    names.associate { it.lowercase() to parsed.queryParameter(it)?.trim() }
                }
                raw.startsWith("{") -> runCatching {
                    val fields = Json.parseToJsonElement(raw).jsonObject
                    val names = fields.keys.map(String::lowercase)
                    if (names.toSet().size != names.size) return null
                    fields.entries.associate { (name, value) ->
                        if (value !is JsonPrimitive || !value.isString && value != JsonNull) return null
                        name.lowercase() to value.contentOrNull?.trim()
                    }
                }.getOrNull() ?: return null
                else -> return null
            }
            fun value(vararg names: String) = names.firstNotNullOfOrNull { values[it]?.takeIf(String::isNotEmpty) }
            if (listOf("url", "server").count { values[it] != null } > 1 ||
                listOf("key", "apikey", "api_key").count { values[it] != null } > 1 ||
                listOf("lang", "language").count { values[it] != null } > 1) return null
            val server = value("url", "server") ?: return null
            val apiKey = value("key", "apikey", "api_key")
            val model = value("model")
            val language = value("lang", "language")
            if (SpeechServer.parse(server) == null || apiKey?.any { it.code !in 32..126 } == true ||
                model?.let { it.length > 512 || it.any(Char::isISOControl) } == true ||
                language?.let { it.length > 64 || it.any(Char::isISOControl) } == true) return null
            return SpeechConfig(server, model, language, apiKey)
        }
    }
}

internal fun UserOptions.applySpeech(config: SpeechConfig, enableDictation: Boolean): UserOptions {
    val server = requireNotNull(SpeechServer.parse(config.url))
    return copy(
        transcription = "server", transcriptionUrl = config.url,
        transcriptionModel = config.model ?: transcriptionModel,
        transcriptionLanguage = config.language ?: transcriptionLanguage,
        dictationEnabled = dictationEnabled || enableDictation,
        dictationMode = dictationMode || enableDictation && !dictationEnabled,
        narrationOrigin = narrationOrigin?.takeIf { it == server.origin }
    )
}

internal object DictationFormatter {
    fun format(text: String, casual: Boolean, language: String): String {
        if (!casual || text.isEmpty()) return text
        val locale = if (language.isBlank()) Locale.ROOT else Locale.forLanguageTag(language)
        val links = MessageLinks.matches(text).filter { it.href.substringBefore(':').lowercase() in listOf("https", "http", "mailto") }
        val converted = buildString {
            var start = 0
            for (link in links) {
                append(text.substring(start, link.start).lowercase(locale))
                append(text.substring(link.start, link.end))
                start = link.end
            }
            append(text.substring(start).lowercase(locale))
        }
        if (converted.length <= 1 || links.lastOrNull()?.end == text.length) return converted
        val body = converted.dropLast(1)
        if (converted.endsWith("。") && !body.endsWith("。")) return body
        if (!converted.endsWith('.')) return converted
        val word = body.takeLastWhile { !it.isWhitespace() }
        return if (links.lastOrNull()?.end == text.length - 1 || word.isNotEmpty() && '.' !in word) body else converted
    }
}
