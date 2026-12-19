package dev.ondori.digues.domain

import java.net.InetAddress
import java.net.Proxy
import java.net.UnknownHostException
import java.util.concurrent.TimeUnit
import java.io.ByteArrayOutputStream
import java.io.IOException
import kotlinx.coroutines.*
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.jsoup.Jsoup
import kotlin.coroutines.resumeWithException

internal data class PageMetadata(val site: String, val title: String?, val description: String?, val image: String?) {
    companion object {
        fun parse(source: String, base: HttpUrl): PageMetadata {
            val page = Jsoup.parse(source, base.toString())
            val tags = mutableMapOf<String, String>()
            for (tag in page.select("meta[content]")) {
                val name = tag.attr("property").ifBlank { tag.attr("name") }.lowercase()
                val value = tag.attr("content").trim()
                if (name.isNotBlank() && value.isNotBlank()) tags.putIfAbsent(name, value)
            }
            fun first(vararg fields: String) = fields.firstNotNullOfOrNull { tags[it] }
            val image = first("og:image", "og:image:url", "og:image:secure_url", "twitter:image", "twitter:image:src")
                ?.let(base::resolve)?.toString()?.takeIf(PublicWeb::fetchable)
            return PageMetadata(
                (first("og:site_name") ?: base.host.removePrefix("www.")).take(128),
                (first("og:title", "twitter:title") ?: page.title().takeIf(String::isNotBlank))?.take(512),
                first("og:description", "twitter:description", "description")?.take(1024), image
            )
        }
    }
}

internal data class Downloaded(val url: HttpUrl, val bytes: ByteArray, val mime: String)

/** Only the addresses returned from this checked DNS result can be used by the socket. */
internal object PublicWeb {
    private val privateSuffixes = listOf(".local", ".localhost", ".localdomain", ".internal", ".lan",
        ".home", ".home.arpa", ".intranet", ".corp", ".onion")
    private val ipv4 = Regex("""(?:\d{1,3}\.){3}\d{1,3}""")

    fun routable(address: InetAddress): Boolean {
        if (address.isAnyLocalAddress || address.isLoopbackAddress || address.isMulticastAddress ||
            address.isLinkLocalAddress || address.isSiteLocalAddress) return false
        val b = address.address.map { it.toInt() and 255 }
        fun v4(offset: Int): Boolean {
            val a = b[offset]
            val n = b[offset + 1]
            val c = b[offset + 2]
            return !(a in setOf(0, 10, 127) || a >= 224 || a == 100 && n in 64..127 ||
                a == 169 && n == 254 || a == 172 && n in 16..31 || a == 192 && (n == 168 || n == 0 && c in setOf(0, 2)) ||
                a == 198 && (n in 18..19 || n == 51 && c == 100) || a == 203 && n == 0 && c == 113)
        }
        if (b.size == 4) return v4(0)
        if (b.size != 16 || b[0] and 0xfe == 0xfc) return false
        if (b.take(12).all { it == 0 } ||
            b.take(10).all { it == 0 } && b[10] == 255 && b[11] == 255 ||
            b.take(4) == listOf(0, 100, 255, 155) && b.subList(4, 12).all { it == 0 }) return v4(12)
        if (b[0] == 32 && b[1] == 2) return v4(2)
        if (b[0] == 32 && b[1] == 1 && (b[2] == 0 && b[3] == 0 || b[2] == 13 && b[3] == 184)) return false
        return b[0] in 32..63
    }

    fun fetchable(raw: String): Boolean {
        if (!raw.startsWith("https://", true) || raw.length > 8192) return false
        val url = raw.toHttpUrlOrNull() ?: return false
        if (!url.isHttps || url.username.isNotEmpty() || url.password.isNotEmpty()) return false
        val host = url.host.removeSuffix(".")
        if (host.isEmpty() || privateSuffixes.any(host::endsWith)) return false
        if (':' in host || ipv4.matches(host)) {
            if (':' !in host && host.split('.').any { it.toInt() > 255 || it.startsWith("0") && it.length > 1 }) return false
            return runCatching { routable(InetAddress.getByName(host)) }.getOrDefault(false)
        }
        return '.' in host && !host.split('.').all { part -> part.all(Char::isDigit) || part.startsWith("0x") }
    }

    private val dns = object : Dns {
        override fun lookup(hostname: String): List<InetAddress> {
            val addresses = Dns.SYSTEM.lookup(hostname)
            if (addresses.isEmpty() || !addresses.all(::routable)) throw UnknownHostException("Private address")
            return addresses
        }
    }
    private val client by lazy {
        OkHttpClient.Builder().proxy(Proxy.NO_PROXY).dns(dns).followRedirects(false).followSslRedirects(false)
            .connectTimeout(8, TimeUnit.SECONDS).callTimeout(18, TimeUnit.SECONDS).build()
    }

    private suspend fun call(request: Request, limit: Int, partial: Boolean, accepts: (String) -> Boolean): Downloaded =
        suspendCancellableCoroutine { continuation ->
            val call = client.newCall(request)
            continuation.invokeOnCancellation { call.cancel() }
            call.enqueue(object : Callback {
                override fun onFailure(call: Call, e: IOException) { continuation.resumeWithException(e) }
                override fun onResponse(call: Call, response: Response) {
                    val result = runCatching {
                        response.use {
                            if (it.isRedirect) {
                                val next = it.header("Location")?.let(request.url::resolve) ?: throw IOException("Bad redirect")
                                return@use Downloaded(next, ByteArray(0), "redirect")
                            }
                            if (!it.isSuccessful) throw IOException("HTTP ${it.code}")
                            val body = it.body ?: throw IOException("Missing response")
                            val type = body.contentType()?.toString()?.substringBefore(';')?.lowercase().orEmpty()
                            if (!accepts(type) || !partial && body.contentLength() > limit) throw IOException("Invalid response")
                            val bytes = ByteArrayOutputStream()
                            val input = body.byteStream()
                            val buffer = ByteArray(8192)
                            while (continuation.isActive) {
                                val n = input.read(buffer, 0, minOf(buffer.size, limit - bytes.size() + 1))
                                if (n < 0) break
                                if (bytes.size() + n > limit && !partial) throw IOException("Response too large")
                                bytes.write(buffer, 0, minOf(n, limit - bytes.size()))
                                if (bytes.size() >= limit && partial) break
                            }
                            Downloaded(request.url, bytes.toByteArray(), type)
                        }
                    }
                    continuation.resumeWith(result)
                }
            })
        }

    suspend fun get(raw: String, limit: Int, partial: Boolean = false, accepts: (String) -> Boolean): Downloaded {
        var next = raw
        repeat(5) {
            require(fetchable(next))
            val response = call(Request.Builder().url(next).header("User-Agent", "Digues/Android").build(), limit, partial, accepts)
            if (response.mime != "redirect") return response
            next = response.url.toString()
        }
        throw IOException("Too many redirects")
    }
}
