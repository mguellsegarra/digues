package dev.ondori.digues.domain

internal enum class Mark { Bold, Italic, Strike, Spoiler, Code, H1, H2, H3 }

internal data class RichRun(
    val text: String,
    val styles: Set<Mark> = emptySet(),
    val link: String? = null,
    val hidesUrl: Boolean = false
)

internal data class InlineText(val runs: List<RichRun>) {
    val text = runs.joinToString("") { it.text }
    fun plain(hideSpoilers: Boolean) = if (!hideSpoilers) text else runs.joinToString("") {
        if (Mark.Spoiler in it.styles) "⠿".repeat(minOf(12, it.text.length)) else it.text
    }
}

internal sealed interface MessageBlock {
    data class Paragraph(val content: InlineText) : MessageBlock
    data class Quote(val content: InlineText) : MessageBlock
    data class Code(val language: String?, val text: String, val highlight: Boolean = true) : MessageBlock
    data class Table(val rows: List<List<InlineText>>, val alignment: List<Align>) : MessageBlock {
        enum class Align { Left, Center, Right }
        fun tabSeparated(): String = rows.joinToString("\n") { row -> row.joinToString("\t") { it.text } }

        fun aligned(): String {
            val widths = alignment.indices.map { c -> rows.maxOf { it[c].text.length } }
            return rows.joinToString("\n") { row ->
                row.mapIndexed { i, cell ->
                    val gap = widths[i] - cell.text.length
                    val left = when (alignment[i]) { Align.Right -> gap; Align.Center -> gap / 2; else -> 0 }
                    " ".repeat(left) + cell.text + " ".repeat(gap - left)
                }.joinToString(" | ")
            }
        }
    }
    data object Divider : MessageBlock
    data class ListBlock(val items: List<ListItem>, val spaceBefore: Boolean = false, val spaceAfter: Boolean = false) : MessageBlock
    data class ListItem(val marker: String, val level: Int, val content: InlineText)

    fun inlineContent(): List<InlineText> = when (this) {
        is Paragraph -> listOf(content)
        is Quote -> listOf(content)
        is Table -> rows.flatten()
        is ListBlock -> items.map { it.content }
        else -> emptyList()
    }
}

internal data class FormattedMessage(val blocks: List<MessageBlock>) {
    val links by lazy {
        blocks.asSequence().flatMap { it.inlineContent() }.flatMap { it.runs }
            .filter { Mark.Spoiler !in it.styles }.mapNotNull { it.link }.distinct().toList()
    }
    val firstWebUrl get() = links.firstOrNull(MessageLinks::isWeb)
    fun spoken(): String = plain(hideSpoilers = true).replace("⠿", "").trim()

    fun plain(hideSpoilers: Boolean = false): String = blocks.mapNotNull { block ->
        when (block) {
            is MessageBlock.Paragraph -> block.content.plain(hideSpoilers)
            is MessageBlock.Quote -> block.content.plain(hideSpoilers)
            is MessageBlock.Table -> if (!hideSpoilers) block.tabSeparated() else block.rows.joinToString("\n") { row ->
                row.joinToString(" | ") { it.plain(true) }
            }
            is MessageBlock.Code -> block.text
            MessageBlock.Divider -> if (hideSpoilers) null else ""
            is MessageBlock.ListBlock -> block.items.joinToString("\n") { item ->
                (if (hideSpoilers) "" else "  ".repeat(item.level)) + item.marker + " " + item.content.plain(hideSpoilers)
            }
        }
    }.joinToString("\n")
}

internal object MessageMarkup {
    const val maxLineLength = 8000
    private val delimiters = mapOf("**" to Mark.Bold, "__" to Mark.Bold, "~~" to Mark.Strike, "||" to Mark.Spoiler,
        "*" to Mark.Italic, "_" to Mark.Italic, "`" to Mark.Code)
    private val headings = listOf(Mark.H1, Mark.H2, Mark.H3)
    private val heading = Regex("""^(#{1,3}) +""")
    private val separator = Regex("""(?:^|\s)(?:-{3,}|\*{3,}|_{3,})(?=\s|$)""")
    private val tableSeparator = com.google.re2j.Pattern.compile("""\|(?:\s*:?-+:?\s*\|)+""")
    private val pipe = com.google.re2j.Pattern.compile("""(?:\s*\|)+\s*""")
    private val whiteSpace = Regex("\\s+")

    fun action(text: String): String? = text.takeIf { it.startsWith("/me ") }?.drop(4)?.trim()?.takeIf(String::isNotEmpty)
    fun webLinks(text: String): List<String> {
        if ("||" !in text && "](" !in text) return MessageLinks.web(text).map { it.href }
        return format(text).links.filter(MessageLinks::isWeb)
    }

    fun preview(text: String) = format(text).plain(hideSpoilers = true)
    fun summary(text: String): String {
        if (text.none { it in "`*_~|>#[\\-\n" }) return text
        var line = preview(text.replace(separator, " "))
        val stripped = tableSeparator.matcher(line).replaceAll(" ")
        if (stripped != line) line = pipe.matcher(stripped).replaceAll(" | ")
        return line.replace(" > ", " ").replace(whiteSpace, " ").trim(' ', '|')
    }

    fun format(text: String) = FormattedMessage(BlockParser(text.replace("\r\n", "\n")).parse())
    fun inline(text: String, headingsAllowed: Boolean = true): InlineText {
        if (text.isEmpty()) return InlineText(emptyList())
        val result = mutableListOf<RichRun>()
        for ((i, raw) in text.split('\n').withIndex()) {
            if (i > 0) result.add(RichRun("\n"))
            if (raw.length > maxLineLength) {
                scanSpoilers(raw, result)
                continue
            }
            val line = if (raw.endsWith("[...]") && "||" in raw && scanSpoilers(raw, null)) "$raw||" else raw
            val header = if (headingsAllowed) heading.find(line) else null
            val styles = if (header != null) setOf(headings[header.groupValues[1].length - 1]) else emptySet()
            Parser(line, result).scan(header?.value?.length ?: 0, line.length, styles)
        }
        return InlineText(result)
    }

    // Even when a line is too long for nested formatting, keep the linear spoiler pass.
    private fun scanSpoilers(line: String, output: MutableList<RichRun>?): Boolean {
        var start = 0
        var opened = -1
        var i = 0
        while (i < line.length - 1) {
            if (line[i] == '\\') { i += 2; continue }
            if (!line.startsWith("||", i)) { i++; continue }
            if (opened < 0) {
                if (line.getOrNull(i + 2)?.isWhitespace() == false) opened = i
            } else {
                if (i > opened + 2 && !line[i - 1].isWhitespace()) {
                    if (opened > start) output?.add(RichRun(line.substring(start, opened)))
                    output?.add(RichRun(line.substring(opened + 2, i), setOf(Mark.Spoiler)))
                    start = i + 2
                }
                opened = -1
            }
            i += 2
        }
        if (opened >= 0 && line.endsWith("[...]")) {
            if (opened > start) output?.add(RichRun(line.substring(start, opened)))
            output?.add(RichRun(line.substring(opened + 2), setOf(Mark.Spoiler)))
            return true
        }
        if (start < line.length) output?.add(RichRun(line.substring(start)))
        return false
    }

    internal data class SourceStyle(val start: Int, val end: Int, val mark: Mark?)

    fun sourceStyles(text: String): List<SourceStyle> {
        if (text.isEmpty() || text.length > 16_000 || text.none { it in "*_~`|[#\\" }) return emptyList()
        return buildList {
            var base = 0
            for (line in text.split('\n')) {
                if (line.length <= maxLineLength) {
                    val header = heading.find(line)
                    val from = header?.value?.length ?: 0
                    if (header != null) {
                        add(SourceStyle(base, base + from, null))
                        add(SourceStyle(base + from, base + line.length, headings[header.groupValues[1].length - 1]))
                    }
                    val parser = Parser(line, null) { start, end, mark ->
                        add(SourceStyle(base + start, base + end, mark))
                    }
                    parser.scan(from, line.length, emptySet())
                }
                base += line.length + 1
            }
        }
    }

    private class Parser(
        val source: String, val output: MutableList<RichRun>?,
        val span: ((Int, Int, Mark?) -> Unit)? = null
    ) {
        private fun word(index: Int) = source.getOrNull(index)?.let { it == '_' || it.isLetterOrDigit() } == true

        private fun closing(marker: String, from: Int, limit: Int): Int {
            var j = from
            while (j + marker.length <= limit) {
                if (source[j] == '\\' && marker != "`") { j += 2; continue }
                if (!source.startsWith(marker, j)) { j++; continue }
                if (marker.length == 1 && marker != "`" && j + 1 < limit && source[j + 1] == marker.first()) { j += 2; continue }
                if (j == from || marker != "`" && (source[from].isWhitespace() || source[j - 1].isWhitespace())) return -1
                if (marker.startsWith('_') && word(j + marker.length)) return -1
                return j
            }
            return -1
        }

        fun scan(from: Int, limit: Int, styles: Set<Mark>, link: String? = null, depth: Int = 0) {
            if (depth >= 12) { output?.add(RichRun(source.substring(from, limit), styles, link)); return }
            val plain = StringBuilder()
            fun emit() {
                if (plain.isEmpty() || output == null) return
                val value = plain.toString()
                plain.clear()
                val links = if (link != null) emptyList() else MessageLinks.matches(value)
                var end = 0
                for (href in links) {
                    if (href.start > end) output.add(RichRun(value.substring(end, href.start), styles))
                    output.add(RichRun(value.substring(href.start, href.end), styles, href.href))
                    end = href.end
                }
                if (end < value.length) output.add(RichRun(value.substring(end), styles, link, link != null))
            }
            var i = from
            var bracket = -1
            while (i < limit) {
                val ch = source[i]
                if (ch == '\\' && i + 1 < limit && source[i + 1] in "\\`*_{}[]()#+-.!>|~") {
                    span?.invoke(i, i + 1, null)
                    plain.append(source[i + 1])
                    i += 2
                    continue
                }
                if (ch == '[' && link == null) {
                    if (bracket < i) bracket = source.indexOf(']', i + 1).takeIf { it in 0 until limit } ?: limit
                    if (bracket > i + 1 && bracket + 2 < limit && source[bracket + 1] == '(') {
                        val end = source.indexOf(')', bracket + 2)
                        if (end in (bracket + 3) until limit) {
                            val href = source.substring(bracket + 2, end)
                            if (MessageLinks.isAllowedExternal(href)) {
                                emit()
                                span?.invoke(i, i + 1, null)
                                span?.invoke(bracket, end + 1, null)
                                scan(i + 1, bracket, styles, href, depth + 1)
                                i = end + 1
                                continue
                            }
                        }
                    }
                }
                if (ch in "*_~|`" && (ch != '_' || !word(i - 1))) {
                    val count = if (ch != '`' && i + 1 < limit && ch == source[i + 1]) 2 else 1
                    val marker = source.substring(i, i + count)
                    val style = delimiters[marker]
                    if (style != null) {
                        val close = closing(marker, i + count, limit)
                        if (close >= 0) {
                            emit()
                            span?.invoke(i, i + count, null)
                            span?.invoke(i + count, close, style)
                            span?.invoke(close, close + count, null)
                            if (style == Mark.Code) output?.add(RichRun(source.substring(i + count, close), styles + style, link))
                            else scan(i + count, close, styles + style, link, depth + 1)
                            i = close + count
                            continue
                        }
                        plain.append(marker)
                        i += count
                        continue
                    }
                }
                plain.append(ch)
                i++
            }
            emit()
        }
    }
}
