package dev.ondori.digues.domain

import dev.ondori.digues.*
import dev.ondori.digues.core.wire
import java.io.File
import java.util.Locale
import kotlinx.coroutines.*
import kotlinx.serialization.json.*
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

internal data class InlineQuery(val kind: String, val query: String) {
    companion object {
        private val commands = listOf("gif", "pic")

        fun parse(input: String): InlineQuery? {
            if (!input.startsWith('@') || ' ' !in input) return null
            val kind = input.substringBefore(' ').drop(1).lowercase()
            return if (kind in commands) InlineQuery(kind, input.substringAfter(' ')) else null
        }
        fun suggestions(input: String): List<String> = if (input.startsWith('@') && input.none(Char::isWhitespace))
            commands.filter { it.startsWith(input.drop(1), true) } else emptyList()
    }
}

internal data class InlineResult(val id: String, val preview: String, val original: String, val ratio: Float)
internal data class InlinePage(val items: List<InlineResult>, val next: Int?)
internal enum class SearchProvider { Klipy, Giphy, Openverse }

internal class InlineSearch private constructor(val provider: SearchProvider, private val key: String) {
    val first get() = if (provider == SearchProvider.Giphy) 0 else 1

    suspend fun page(text: String, page: Int): InlinePage = withContext(Dispatchers.IO) {
        val query = text.trim()
        if (provider == SearchProvider.Openverse && query.isEmpty()) return@withContext InlinePage(emptyList(), null)
        val mode = if (query.isBlank()) "trending" else "search"
        val url = HttpUrl.Builder().scheme("https").apply {
            when (provider) {
                SearchProvider.Klipy -> {
                    require(key !in listOf(".", ".."))
                    host("api.klipy.com").addPathSegments("api/v1").addPathSegment(key).addPathSegments("gifs/$mode")
                    addQueryParameter("per_page", "20").addQueryParameter("page", page.toString())
                    addQueryParameter("format_filter", "gif").addQueryParameter("content_filter", "medium")
                    Locale.getDefault().country.takeIf { it.isNotBlank() }?.let { addQueryParameter("locale", it) }
                }
                SearchProvider.Giphy -> {
                    host("api.giphy.com").addPathSegments("v1/gifs/$mode")
                    addQueryParameter("api_key", key).addQueryParameter("limit", "20")
                    addQueryParameter("offset", page.toString()).addQueryParameter("rating", "pg-13")
                    addQueryParameter("bundle", "messaging_non_clips")
                    if (query.isNotBlank()) addQueryParameter("lang", Locale.getDefault().language)
                }
                SearchProvider.Openverse -> {
                    host("api.openverse.org").addPathSegments("v1/images/")
                    addQueryParameter("page_size", "20").addQueryParameter("page", page.toString())
                }
            }
            if (query.isNotBlank()) addQueryParameter("q", if (provider == SearchProvider.Giphy) query.take(50) else query)
        }.build()
        val data = PublicWeb.get(url.toString(), 3 * 1024 * 1024) { it == "application/json" || it.endsWith("+json") }
        parse(provider, data.bytes.decodeToString(), page)
    }

    companion object {
        suspend fun forKind(kind: String, store: AppStore): InlineSearch? {
            if (kind == "pic") return InlineSearch(SearchProvider.Openverse, "")
            val first = store.secrets.get("klipy")?.trim()
            if (!first.isNullOrEmpty()) return InlineSearch(SearchProvider.Klipy, first)
            val second = store.secrets.get("giphy")?.trim()
            return if (!second.isNullOrEmpty()) InlineSearch(SearchProvider.Giphy, second) else null
        }

        suspend fun download(store: AppStore, result: InlineResult): File = withContext(Dispatchers.IO) {
            if (store.options.offline) throw UserError(R.string.d_offline_mode)
            val data = PublicWeb.get(result.original, 15 * 1024 * 1024) { it in supported }
            val extension = supported.getValue(data.mime)
            val file = File.createTempFile("inline-", extension, store.app.cacheDir)
            try {
                file.writeBytes(data.bytes)
                file
            } catch (e: Exception) {
                file.delete()
                throw e
            }
        }

        val supported = mapOf("image/jpeg" to ".jpg", "image/png" to ".png", "image/gif" to ".gif", "image/webp" to ".webp")
        private fun JsonObject.obj(name: String) = this[name] as? JsonObject ?: JsonObject(emptyMap())
        private fun JsonObject.value(name: String) = (this[name] as? JsonPrimitive)?.contentOrNull
        private fun JsonObject.number(name: String) = value(name)?.toIntOrNull() ?: 0
        private fun JsonObject.ratio() = (number("width").coerceAtLeast(1).toFloat() /
            number("height").coerceAtLeast(1)).coerceIn(.6f, 1.8f)

        fun parse(provider: SearchProvider, source: String, page: Int): InlinePage {
            val root = wire.parseToJsonElement(source).jsonObject
            val info = if (provider == SearchProvider.Klipy) root.obj("data") else root
            val array = (info[if (provider == SearchProvider.Openverse) "results" else "data"] as? JsonArray).orEmpty()
            val results = array.mapNotNull { element ->
                val item = element as? JsonObject ?: return@mapNotNull null
                val id = item.value("slug") ?: item.value("id") ?: return@mapNotNull null
                val result = when (provider) {
                    SearchProvider.Klipy -> {
                        val files = item.obj("file")
                        val small = files.obj("sm").obj("gif").ifEmpty { files.obj("md").obj("gif") }
                        val link = small.value("url") ?: return@mapNotNull null
                        val full = files.obj("md").obj("gif").value("url") ?: files.obj("hd").obj("gif").value("url")
                            ?: return@mapNotNull null
                        InlineResult(id, link, full, small.ratio())
                    }
                    SearchProvider.Giphy -> {
                        val images = item.obj("images")
                        val small = images.obj("fixed_height")
                        val url = small.value("url") ?: return@mapNotNull null
                        InlineResult(id, url, images.obj("downsized_medium").value("url") ?: url, small.ratio())
                    }
                    SearchProvider.Openverse -> {
                        val url = item.value("thumbnail")?.toHttpUrlOrNull()?.takeIf { it.host == "api.openverse.org" }
                            ?: return@mapNotNull null
                        InlineResult(id, url.toString(), url.newBuilder().setQueryParameter("full_size", "true").build().toString(), item.ratio())
                    }
                }
                result.takeIf { PublicWeb.fetchable(it.preview) && PublicWeb.fetchable(it.original) }
            }
            val next = when (provider) {
                SearchProvider.Klipy -> (page + 1).takeIf { info.value("has_next") == "true" || info.value("hasNext") == "true" }
                SearchProvider.Giphy -> {
                    val pagination = info.obj("pagination")
                    val end = page + (pagination.number("count").takeIf { it > 0 } ?: array.size)
                    end.takeIf { it > page && it < minOf(5000, pagination.number("total_count")) }
                }
                SearchProvider.Openverse -> (page + 1).takeIf { it <= info.number("page_count") }
            }
            return InlinePage(results.distinctBy { it.id }, next.takeIf { array.isNotEmpty() })
        }
    }
}
