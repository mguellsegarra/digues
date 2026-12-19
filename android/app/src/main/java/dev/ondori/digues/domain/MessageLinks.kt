package dev.ondori.digues.domain

import com.google.re2j.Pattern
import java.net.URI
import java.net.URLDecoder

internal data class MessageLink(val start: Int, val end: Int, val href: String) {
    val range get() = start until end
}

internal object MessageLinks {
    private val tlds = "com org net edu gov info biz pro app dev chat cat eus gal social online site xyz blog shop page email tech cloud art studio".split(' ').toSet()
    private val extensions = "py sh rs md js ts go cs pl so kt".split(' ').toSet()
    private val detector = Pattern.compile(
        """(?i)(?:https?://|mailto:|tel:|openpgp4fpr:|dcaccount:|dclogin:|digues://)[^\s<>"`]+|""" +
        """[\p{L}\d._%+-]+@(?:[\p{L}\d-]+\.)+[a-z]{2,20}|""" +
        """(?:[\p{L}\d](?:[\p{L}\d-]{0,61}[\p{L}\d])?\.)+([a-z]{2,12})(?:/[^\s<>"`]*)?|""" +
        """\+?[0-9][0-9 ()-]{6,23}[0-9]"""
    )
    private val explicit = Regex("^[a-zA-Z][a-zA-Z0-9+.-]*:")
    private val allowedSchemes = setOf("http", "https", "mailto", "tel")

    fun isAllowedExternal(url: String): Boolean {
        val uri = try { URI(url) } catch (_: java.net.URISyntaxException) { return false }
        if (uri.scheme?.lowercase() !in allowedSchemes || uri.rawSchemeSpecificPart.isNullOrEmpty()) return false
        return if (uri.scheme.equals("http", true) || uri.scheme.equals("https", true))
            !uri.rawAuthority.isNullOrBlank() && uri.rawUserInfo == null else true
    }

    fun matches(text: String): List<MessageLink> {
        val matcher = detector.matcher(text)
        val links = mutableListOf<MessageLink>()
        while (matcher.find()) {
            val start = matcher.start()
            val before = text.getOrNull(start - 1)
            if (before != null && (before.isLetterOrDigit() || before in "_@./:")) continue
            val raw = matcher.group().trimEnd('.', ',', ';', ':', '!', '?', '\'', '’', '»')
            val original = trimBrackets(raw)
            if (original.isEmpty()) continue
            val suffix = matcher.group(1)?.lowercase()
            val next = text.getOrNull(matcher.end())
            val url = when {
                suffix != null -> {
                    if (before == '-' || next != null && (next.isLetterOrDigit() || next in "_@-")) continue
                    if (if (suffix.length == 2) suffix in extensions else suffix !in tlds) continue
                    "https://$original"
                }
                explicit.containsMatchIn(original) -> original
                '@' in original -> "mailto:$original"
                else -> {
                    val number = original.filter { it.isDigit() || it == '+' }
                    if (number.count(Char::isDigit) !in 8..15) continue
                    "tel:$number"
                }
            }
            if (isAllowedExternal(url) || DeepLink.parse(url) != null) links += MessageLink(start, start + original.length, url)
        }
        return links
    }

    private fun trimBrackets(value: String): String {
        var end = value.length
        for ((open, close) in listOf('(' to ')', '[' to ']', '{' to '}')) {
            if (end > 0 && value[end - 1] == close) {
                var extra = value.count { it == close } - value.count { it == open }
                while (extra > 0 && end > 0 && value[end - 1] == close) { end--; extra-- }
            }
        }
        return value.take(end)
    }

    fun web(text: String) = matches(text).filter { isWeb(it.href) }
    fun isWeb(text: String) = text.startsWith("https://", true) || text.startsWith("http://", true)
}

internal fun decodeParameter(value: String): String = try {
    URLDecoder.decode(value.replace("+", "%2B"), "UTF-8")
} catch (_: IllegalArgumentException) { value }

internal inline fun filterQuery(raw: String, keep: (String) -> Boolean): String {
    val plain = raw.substringBefore('#')
    if ('?' !in plain) return raw
    val pairs = plain.substringAfter('?').split('&')
    val kept = pairs.filter(keep)
    if (pairs.size == kept.size) return raw
    return plain.substringBefore('?') + (if (kept.isEmpty()) "" else "?" + kept.joinToString("&")) + raw.drop(plain.length)
}

internal class ParameterRule(domains: String, names: String, prefixes: String = "") {
    val domains = domains.split(' ')
    private val names = names.split(' ').toSet()
    private val prefixes = prefixes.split(' ').filter(String::isNotEmpty)
    fun applies(host: String) = domains.any { host == it || host.endsWith(".$it") }
    fun removes(key: String) = key in names || prefixes.any(key::startsWith)
}

internal object PastedLinkCleaner {
    private val destination = Regex("""(?i)^https?://[!-~]+$""")
    private val separators = Regex("[?&#]")

    fun codeRanges(text: String): List<IntRange> {
        if ('`' !in text && "~~~" !in text) return emptyList()
        val ranges = mutableListOf<IntRange>()
        var fence: String? = null
        var position = 0
        for (line in text.lineSequence()) {
            val start = position
            val prefix = line.trimStart().take(3)
            if (fence != null) {
                ranges += start until (start + line.length)
                if (fence == prefix) fence = null
            } else if (prefix == "```" || prefix == "~~~") {
                ranges += start until (start + line.length)
                if (!line.trimStart().drop(3).contains(prefix)) fence = prefix
            } else {
                var open = -1
                for (i in line.indices) if (line[i] == '`' && line.getOrNull(i - 1) != '\\') {
                    if (open < 0) open = start + i
                    else { ranges += open..(start + i); open = -1 }
                }
            }
            position += line.length + if (text.startsWith("\r\n", start + line.length)) 2 else 1
        }
        return ranges
    }

    fun clean(text: String, filters: List<TrackingFilter> = emptyList()): String {
        if ('?' !in text && "/ref=" !in text) return text
        val changes = changes(text, filters)
        if (changes.isEmpty()) return text
        return buildString {
            var end = 0
            for ((link, cleaned) in changes) {
                append(text, end, link.start)
                append(cleaned)
                end = link.end
            }
            append(text, end, text.length)
        }
    }

    private fun changes(text: String, filters: List<TrackingFilter>): List<Pair<MessageLink, String>> {
        val code = codeRanges(text)
        var range = 0
        return MessageLinks.web(text).mapNotNull { link ->
            while (range < code.size && code[range].last < link.start) range++
            if (range < code.size && code[range].first < link.end) return@mapNotNull null
            val original = text.substring(link.start, link.end)
            if (!MessageLinks.isWeb(original)) return@mapNotNull null
            val clean = cleanUrl(original, filters)
            if (clean == original) null else link to clean
        }
    }

    private fun unwrap(raw: String): String? {
        val uri = runCatching { URI(raw) }.getOrNull() ?: return null
        val host = uri.host ?: return null
        val location = (host + uri.path.orEmpty()).lowercase()
        val names = redirectWrappers.firstOrNull { it.first.containsMatchIn(location) }?.second ?: return null
        for (part in uri.rawQuery?.split('&') ?: return null) {
            if (part.substringBefore('=') !in names) continue
            val link = decodeParameter(part.substringAfter('=', ""))
            if (!destination.matches(link) || !MessageLinks.isAllowedExternal(link) ||
                MessageLinks.web(link).singleOrNull()?.range != link.indices) continue
            if (URI(link).host.isNullOrBlank()) continue
            val fragment = uri.rawFragment
            return if (fragment != null && '#' !in link) "$link#$fragment" else link
        }
        return null
    }

    fun cleanUrl(url: String, filters: List<TrackingFilter> = emptyList()): String {
        var raw = url
        for (i in 0 until 3) raw = unwrap(raw) ?: break
        val host = runCatching { URI(raw).host?.lowercase() }.getOrNull() ?: return url
        for (filter in filters) raw = filter.clean(raw, host)
        val site = parameterRules.firstOrNull { it.applies(host) }
        if (site != null && "amazon.com" in site.domains) {
            val base = raw.substringBefore('#').substringBefore('?')
            raw = base.substringBefore("/ref=") + raw.drop(base.length)
        }
        return filterQuery(raw) { pair ->
            val key = pair.substringBefore('=').lowercase()
            !parameterRules.first().removes(key) && site?.removes(key) != true
        }
    }

    fun removedRanges(text: String, filters: List<TrackingFilter> = emptyList()): List<IntRange> =
        changes(text, filters).flatMap { (link, clean) ->
            fun parts(value: String): List<IntRange> {
                val offsets = listOf(0) + separators.findAll(value).map { it.range.first }.toList() + value.length
                return offsets.zipWithNext { a, b -> a until b }
            }
            val original = text.substring(link.start, link.end)
            val kept = parts(clean).map { clean.substring(it).trimStart('?', '&') }
            var next = 0
            val removed = mutableListOf<IntRange>()
            for (p in parts(original)) {
                if (kept.getOrNull(next) == original.substring(p).trimStart('?', '&')) next++
                else removed += (link.start + p.first)..(link.start + p.last)
            }
            if (next != kept.size || removed.any { it.first <= link.start }) listOf(link.range) else removed
        }
}
