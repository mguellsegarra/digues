package dev.ondori.digues.domain

import com.google.re2j.Pattern
import com.google.re2j.PatternSyntaxException

internal class TrackingFilter private constructor(private val rules: List<Rule>, val lifetime: Long) {
    private data class Rule(
        val exception: Boolean, val pattern: Pattern?, val include: List<String>, val exclude: List<String>,
        val name: String, val expression: Pattern?, val inverse: Boolean
    ) {
        fun matches(url: String, host: String): Boolean {
            fun matchesHost(value: String) = host == value || host.endsWith(".$value")
            return (include.isEmpty() || include.any(::matchesHost)) && exclude.none(::matchesHost) &&
                (pattern == null || pattern.matcher(url).find())
        }

        fun selects(pair: String): Boolean {
            if (expression == null) return name.isEmpty() || ((pair.substringBefore('=') == name) != inverse)
            return (expression.matcher(pair).find() || expression.matcher(decodeParameter(pair)).find()) != inverse
        }
    }

    fun clean(raw: String, host: String): String {
        val matching = rules.filter { it.matches(raw, host) }
        return filterQuery(raw) { pair ->
            matching.any { it.exception && it.selects(pair) } || matching.none { !it.exception && it.selects(pair) }
        }
    }

    companion object {
        private val ignore = setOf("document", "doc", "all", "~3p", "~third-party", "1p", "first-party", "important")
        fun parse(source: String): TrackingFilter? {
            var lifetime = 5 * 86400L
            val rules = mutableListOf<Rule>()
            for (raw in source.lineSequence()) {
                val line = raw.trim()
                if (line.startsWith("! expires:", true)) {
                    val parts = line.drop(10).trim().split(' ')
                    val amount = parts.first().toDoubleOrNull()
                    if (amount != null && amount.isFinite()) {
                        val unit = if (parts.getOrNull(1)?.startsWith("hour", true) == true) 3600 else 86400
                        lifetime = (unit * amount).toLong().coerceIn(3600, 30 * 86400)
                    }
                }
                if (line.length !in 1..8191 || line.first() in "![" || '$' !in line) continue
                try { rule(line)?.let(rules::add) }
                catch (_: PatternSyntaxException) { continue }
                if (rules.size > 20000) return null
            }
            return if (rules.isEmpty()) null else TrackingFilter(rules, lifetime)
        }

        private fun rule(line: String): Rule? {
            val separator = line.indices.firstOrNull { pos ->
                line[pos] == '$' && line.getOrNull(pos + 1)?.let { it.isLetter() || it == '~' } == true
            } ?: return null
            val exception = line.startsWith("@@")
            val pattern = line.substring(0, separator).removePrefix("@@")
            val include = mutableListOf<String>()
            val exclude = mutableListOf<String>()
            var selector: String? = null
            var sensitive = false
            for (option in line.substring(separator + 1).split(',')) {
                val name = option.substringBefore('=')
                val value = option.substringAfter('=', "")
                when (name) {
                    "removeparam", "queryprune" -> selector = value
                    "domain", "from", "denyallow" -> for (part in value.lowercase().split('|')) {
                        if (part.startsWith('~') || name == "denyallow") exclude.add(part.removePrefix("~"))
                        else include.add(part)
                    }
                    "match-case" -> sensitive = true
                    !in ignore -> return null
                }
            }
            val value = selector ?: return null
            val key = value.removePrefix("~")
            val expression = if (key.startsWith('/')) {
                val end = key.lastIndexOf('/')
                if (end == 0 || key.substring(end + 1) !in listOf("", "i")) return null
                Pattern.compile(key.substring(1, end), if (key.endsWith("i")) Pattern.CASE_INSENSITIVE else 0)
            } else null
            val matcher = if (pattern.isEmpty() || pattern == "*") null else {
                val regex = if (pattern.startsWith('/') && pattern.endsWith('/') && pattern.length >= 2)
                    pattern.drop(1).dropLast(1) else buildString {
                    val start = when {
                        pattern.startsWith("||") -> {
                            append("""^https?://(?:[^/?#@]*@)?(?:[^./?#:@]+\.)*""")
                            2
                        }
                        pattern.startsWith('|') -> { append('^'); 1 }
                        else -> 0
                    }
                    for (ch in pattern.drop(start).removeSuffix("|")) when (ch) {
                        '*' -> append(".*")
                        '^' -> append("""(?:[^A-Za-z0-9_.%\-]|$)""")
                        else -> append(Pattern.quote(ch.toString()))
                    }
                    if (pattern.endsWith('|')) append('$')
                }
                Pattern.compile(regex, if (sensitive) 0 else Pattern.CASE_INSENSITIVE)
            }
            return Rule(exception, matcher, include, exclude, key, expression, value.startsWith('~'))
        }
    }
}
