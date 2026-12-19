package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import dev.ondori.digues.optional
import java.net.URI
import java.util.Base64
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

internal val ChatMessage.appParent: Long?
    get() = parentId?.takeIf { isInfo && systemMessageType == "WebxdcInfoMessage" && it > 9 && it != id }

internal data class AppTarget(val key: MessageKey, val message: ChatMessage, val href: String?)

internal suspend fun CoreClient.resolveApp(route: MessageRoute): AppTarget {
    val expected = requireNotNull(route.webxdc)
    val raw = getMessage(route.message)
    require(raw.id == route.messageId && raw.chatId == route.chat.chatId)
    val parent = raw.appParent
    require((parent ?: raw.id) == expected)
    val key = MessageKey(route.account, expected)
    val message = if (parent == null) raw else getMessage(key)
    require(message.id == expected && message.chatId == raw.chatId && message.viewType == "Webxdc")
    val href = route.href ?: raw.webxdcHref ?: if (parent != null) optional { webxdcHref(route.message) } else null
    return AppTarget(key, message, href)
}

internal class AppLocation(val href: String?)

internal data class AppOrigin(val key: MessageKey) {
    val host = "acc${key.accountId}-msg${key.messageId}.localhost"
    val origin = "https://$host"
    val index = "$origin/index.html"

    fun path(url: String): String? {
        val uri = runCatching { URI(url) }.getOrNull() ?: return null
        if (uri.scheme != "https" || uri.rawAuthority != host) return null
        val path = uri.path?.removePrefix("/")?.ifEmpty { "index.html" } ?: return null
        return path.takeIf { AppArchive.validPath(it) }
    }

    fun navigate(href: String?): String {
        if (href.isNullOrBlank()) return index
        val input = href.trim()
        if (input.startsWith("//") || '\\' in input || input.any(Char::isISOControl)) return index
        val candidate = when {
            input.startsWith("?") || input.startsWith("#") -> index + input
            input.contains("://") -> input
            input.substringBefore('/').substringBefore('?').substringBefore('#').contains(':') -> return index
            else -> "$origin/" + input.removePrefix("/")
        }.replace(" ", "%20")
        return if (path(candidate) != null) candidate else index
    }

    companion object {
        const val policy = "default-src 'none'; script-src 'self' 'unsafe-inline' 'unsafe-eval' blob:; " +
            "style-src 'self' 'unsafe-inline' blob:; img-src 'self' data: blob:; media-src 'self' data: blob:; " +
            "font-src 'self' data: blob:; connect-src 'self' data: blob:; frame-src 'none'; worker-src 'none'; " +
            "frame-ancestors 'none'; base-uri 'none'; object-src 'none'; form-action 'none'"
        fun mime(path: String) = when (path.substringAfterLast('.', "").lowercase()) {
            "html", "htm" -> "text/html"
            "css" -> "text/css"
            "mjs", "js" -> "text/javascript"
            "json" -> "application/json"
            "wasm" -> "application/wasm"
            "svg" -> "image/svg+xml"
            "jpg", "jpeg" -> "image/jpeg"
            "png" -> "image/png"
            "mp3" -> "audio/mpeg"
            "ogg" -> "audio/ogg"
            "wav" -> "audio/wav"
            "webm" -> "video/webm"
            "mp4" -> "video/mp4"
            "webp" -> "image/webp"
            "gif" -> "image/gif"
            "avif" -> "image/avif"
            "woff" -> "font/woff"
            "woff2" -> "font/woff2"
            "ttf" -> "font/ttf"
            "txt" -> "text/plain"
            else -> "application/octet-stream"
        }
    }
}

@Serializable
internal data class MiniAppShare(val text: String? = null, val name: String? = null, val base64: String? = null) {
    val filename get() = name?.substringAfterLast('/')?.substringAfterLast('\\')?.takeIf {
        it.isNotBlank() && !it.startsWith('.') && it.toByteArray().size <= 200 &&
            it.none { ch -> ch.isISOControl() || ch in '\u202A'..'\u202E' }
    }

    fun bytes(): ByteArray? {
        require(name != null || !text.isNullOrEmpty())
        if (name == null) return null
        require(filename != null && base64 != null && base64.length <= 88 * 1024 * 1024)
        return Base64.getDecoder().decode(base64)
    }
}

internal data class CatalogApp(val id: String, val name: String, val description: String?, val category: String?,
    val date: String, val bytes: Long?, val file: String, val icon: String?) {
    val summary = description?.lineSequence()?.firstOrNull { it.isNotBlank() }?.trim()
    private val search = listOfNotNull(name, summary, category, id).joinToString("\n", transform = ::catalogTerm)
    fun matches(query: String) = query.isBlank() || search.contains(catalogTerm(query))
}

internal object AppCatalog {
    const val digues = "https://apps.digues.me/"
    const val official = "https://apps.testrun.org/"
    const val community = "https://experintellia.github.io/potential-octo-parakeet/"
    const val file = "xdcget-lock.json"
    const val maxList = 2_000_000
    const val maxApp = 30_000_000

    fun base(value: String): String? {
        val url = value.trim().toHttpUrlOrNull() ?: return null
        if (!PublicWeb.fetchable(url.toString())) return null
        val path = url.encodedPath.removeSuffix("/$file").trimEnd('/') + "/"
        return url.newBuilder().query(null).fragment(null).encodedPath(path).build().toString()
    }

    fun resolve(base: String, rel: String?): String? {
        if (rel == null || !AppArchive.validPath(rel) || ".." in rel || rel.any { it in ":/?#%" }) return null
        val root = base.toHttpUrlOrNull() ?: return null
        val url = root.resolve(rel) ?: return null
        if (url.host != root.host || url.port != root.port || url.scheme != root.scheme || !url.encodedPath.startsWith(root.encodedPath))
            return null
        return url.toString().takeIf(PublicWeb::fetchable)
    }

    fun parse(data: ByteArray, base: String): List<CatalogApp> {
        require(data.size <= maxList)
        return wire.parseToJsonElement(data.decodeToString()).jsonArray.mapNotNull { item ->
            val obj = item as? JsonObject ?: return@mapNotNull null
            val id = obj.string("app_id")?.takeIf(String::isNotBlank) ?: return@mapNotNull null
            val name = obj.string("name")?.trim()?.takeIf(String::isNotBlank) ?: return@mapNotNull null
            val url = resolve(base, obj.string("cache_relname")) ?: return@mapNotNull null
            if (!url.substringBefore('?').endsWith(".xdc", true)) return@mapNotNull null
            CatalogApp(id, name, obj.string("description"), obj.string("category"), obj.string("date").orEmpty(),
                (obj["size"] as? JsonPrimitive)?.longOrNull, url, resolve(base, obj.string("icon_relname")))
        }.sortedByDescending { it.date }.distinctBy { it.id }
    }
}
