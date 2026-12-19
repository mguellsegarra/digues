package dev.ondori.digues.domain

import dev.ondori.digues.domain.MessageBlock.*

internal class BlockParser(private val source: String) {
    private val blocks = mutableListOf<MessageBlock>()
    private val openFence = Regex("```|~~~")
    private val language = Regex("""[a-zA-Z0-9_+#.-]*[ \t]*""")
    private val bullet = Regex("""^([ \t]*)([-*+]|\d{1,9}[.)])[ \t]+(.*)$""")
    private val task = Regex("""^\[([ xX])](?: |$)""")
    private val headingRule = Regex(":?-+:?")

    fun parse(): List<MessageBlock> {
        var cursor = 0
        var position = 0
        while (position < source.length) {
            val opening = openFence.find(source, position) ?: break
            val start = opening.range.first
            val token = opening.value
            val after = start + token.length
            val end = source.indexOf(token, after)
            val newline = source.indexOf('\n', after)
            val info = if (newline >= after && (end < 0 || newline < end) && newline - after <= MessageMarkup.maxLineLength)
                source.substring(after, newline).takeIf(language::matches) else null
            if (end < 0 && (start > 0 && source[start - 1] != '\n' || info == null)) break
            ordinary(source.substring(cursor, start).removeSuffix("\n"))
            val body = if (info != null) newline + 1 else after
            val code = source.substring(body, if (end >= 0) end else source.length).removeSuffix("\n")
            blocks += Code(info?.trim()?.takeIf(String::isNotEmpty), code)
            cursor = if (end >= 0) end + token.length else source.length
            if (source.getOrNull(cursor) == '\n') cursor++
            position = cursor
        }
        ordinary(source.substring(cursor))
        return blocks
    }

    private fun ordinary(text: String) {
        if (text.isEmpty()) return
        val lines = text.split('\n')
        val paragraph = mutableListOf<String>()
        val quote = mutableListOf<String>()
        fun flushParagraph(structure: Boolean = false) {
            var values: List<String> = paragraph
            val previous = blocks.lastOrNull()
            if (previous is Table || previous is ListBlock || previous is Divider) values = values.dropWhile(String::isBlank)
            if (structure) values = values.dropLastWhile(String::isBlank)
            if (values.isNotEmpty()) blocks += Paragraph(MessageMarkup.inline(values.joinToString("\n")))
            paragraph.clear()
        }
        fun flushQuote() {
            if (quote.isNotEmpty()) blocks += Quote(MessageMarkup.inline(quote.joinToString("\n")))
            quote.clear()
        }
        var i = 0
        while (i < lines.size) {
            val line = lines[i]
            val stripped = line.trimStart(' ')
            if (line.length - stripped.length <= 3 && stripped.startsWith('>')) {
                flushParagraph()
                quote += stripped.drop(1).removePrefix(" ")
                i++
                continue
            }
            val structure = table(lines, i) ?: if (divider(line)) Divider to (i + 1)
                else list(lines, i, paragraph.lastOrNull()?.isNotBlank() == true)
            if (structure == null) {
                flushQuote()
                paragraph += line
                i++
            } else {
                flushParagraph(true)
                flushQuote()
                blocks += structure.first
                i = structure.second
            }
        }
        flushParagraph()
        flushQuote()
    }

    private fun divider(line: String): Boolean {
        if (line.length < 3 || line.startsWith("    ")) return false
        val key = line.firstOrNull { it != ' ' } ?: return false
        return key in "-*_" && line.all { it == key || it == ' ' || it == '\t' } && line.count { it == key } >= 3
    }

    private data class Item(val indent: Int, val kind: Int, val marker: String, val text: String)
    private fun indent(line: String) = line.takeWhile { it == ' ' || it == '\t' }.sumOf { if (it == '\t') 4L else 1L }.toInt()
    private fun item(line: String): Item? {
        if (line.length > MessageMarkup.maxLineLength) return null
        val (space, marker, value) = bullet.matchEntire(line)?.destructured ?: return null
        val indent = indent(space)
        val box = if (marker.length == 1) task.find(value) else null
        return when {
            box != null -> Item(indent, 2, if (box.groupValues[1] == " ") "⬜" else "✅", value.drop(3).trimStart(' '))
            value.isBlank() -> null
            marker.length == 1 -> Item(indent, 1, "•", value)
            else -> Item(indent, 3, marker.dropLast(1).toInt().toString() + ".", value)
        }
    }

    private fun list(lines: List<String>, at: Int, interrupted: Boolean): Pair<MessageBlock, Int>? {
        val first = item(lines[at]) ?: return null
        if (interrupted && first.kind == 3 && first.marker != "1.") return null
        var i = at
        val offsets = mutableListOf<Int>()
        val items = mutableListOf<ListItem>()
        while (i < lines.size) {
            if (divider(lines[i])) break
            val next = item(lines[i]) ?: break
            while (offsets.isNotEmpty() && offsets.last() >= next.indent) offsets.removeAt(offsets.lastIndex)
            if (offsets.isEmpty() && next.kind != first.kind) break
            val level = minOf(3, offsets.size)
            offsets += next.indent
            val content = StringBuilder(next.text)
            i++
            while (i < lines.size) {
                var j = i
                while (j < lines.size && lines[j].isBlank()) j++
                if (j >= lines.size || divider(lines[j])) break
                if (item(lines[j]) != null) { i = j; break }
                if (indent(lines[j]) <= next.indent) break
                content.append('\n').append(lines[j].trimStart())
                i = j + 1
            }
            items += ListItem(next.marker, level, MessageMarkup.inline(content.toString(), false))
        }
        return if (items.isEmpty()) null else ListBlock(items, lines.getOrNull(at - 1)?.isBlank() == true,
            lines.getOrNull(i)?.isBlank() == true) to i
    }

    private data class Cells(val values: List<String>, val piped: Boolean)

    private fun cells(line: String): Cells? {
        if ('|' !in line || line.length > MessageMarkup.maxLineLength) return null
        val text = line.trim()
        val leading = text.startsWith('|')
        var i = if (leading) 1 else 0
        var start = i
        var trailing = false
        val values = mutableListOf<String>()
        while (i < text.length) {
            val mark = text[i]
            when {
                mark == '\\' -> i += 2
                mark == '`' -> {
                    var n = 1
                    while (text.getOrNull(i + n) == mark) n++
                    i += n
                    var close = i
                    while (close < text.length) {
                        val tick = text.indexOf('`', close)
                        if (tick < 0) break
                        close = tick + 1
                        while (text.getOrNull(close) == mark) close++
                        if (close - tick == n) { i = close; break }
                    }
                }
                mark == '|' -> {
                    val hidden = if (text.startsWith("||", i)) text.indexOf("||", i + 2) else -1
                    if (hidden >= 0) { i = hidden + 2; continue }
                    values.add(text.substring(start, i).trim())
                    start = ++i
                    trailing = i == text.length
                }
                else -> i++
            }
        }
        if (!trailing) values.add(text.substring(start).trim())
        return Cells(values, leading && trailing)
    }

    private fun table(lines: List<String>, index: Int): Pair<MessageBlock, Int>? {
        if (index >= lines.lastIndex || '|' !in lines[index + 1]) return null
        val header = cells(lines[index]) ?: return null
        val separator = cells(lines[index + 1]) ?: return null
        val width = header.values.size
        if (width < 2 && !(header.piped && separator.piped) || separator.values.size != width ||
            !separator.values.all(headingRule::matches)) return null
        val alignment = separator.values.map {
            when {
                it.startsWith(':') && it.endsWith(':') -> Table.Align.Center
                it.endsWith(':') -> Table.Align.Right
                else -> Table.Align.Left
            }
        }
        val raw = mutableListOf(header.values)
        var end = index + 2
        while (end < lines.size) {
            val row = cells(lines[end]) ?: break
            raw.add(row.values)
            end++
        }
        if (width.toLong() * raw.size > 4096) return Code(null, lines.subList(index, end).joinToString("\n"), false) to end
        val rows = raw.map { row -> List(width) { column -> MessageMarkup.inline(row.getOrNull(column).orEmpty(), false) } }
        val table = Table(rows, alignment)
        if (width <= 16 && width * rows.size <= 500) return table to end
        val estimated = alignment.indices.sumOf { col -> rows.maxOf { it[col].text.length } }.toLong() * rows.size
        val fallback = if (estimated <= 1_000_000L) table.aligned() else lines.subList(index, end).joinToString("\n")
        return Code(null, fallback, false) to end
    }
}
