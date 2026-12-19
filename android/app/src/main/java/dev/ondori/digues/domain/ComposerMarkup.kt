package dev.ondori.digues.domain

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import java.text.BreakIterator
import java.util.Locale

internal enum class FormatAction(val marker: String? = null) {
    Quote, Spoiler("||"), Bold("**"), Italic("_"), Monospace("`"), Link, Strike("~~"), Code
}

internal object ComposerMarkup {
    private const val fence = "```"

    fun canLink(value: TextFieldValue): Boolean {
        val label = value.text.substring(value.selection.min, value.selection.max).trim(' ', '\n', '\t')
        return label.isNotEmpty() && ']' !in label && '\n' !in label
    }

    fun apply(value: TextFieldValue, action: FormatAction, link: String? = null): TextFieldValue? {
        val text = value.text
        var start = value.selection.min
        var end = value.selection.max
        if (start == end || value.composition != null) return null
        val characters = BreakIterator.getCharacterInstance(Locale.ROOT).apply { setText(text) }
        if (!characters.isBoundary(start) || !characters.isBoundary(end)) return null
        fun replace(body: String, from: Int = start, length: Int = body.length) =
            TextFieldValue(text.replaceRange(start, end, body), TextRange(from, from + length))

        if (action == FormatAction.Quote) {
            start = text.lastIndexOf('\n', start - 1) + 1
            end = text.indexOf('\n', end - 1).takeIf { it >= 0 } ?: text.length
            val lines = text.substring(start, end).split('\n')
            val quoted = lines.all { it.startsWith('>') }
            return replace(lines.joinToString("\n") { line ->
                if (quoted) line.drop(if (line.startsWith("> ")) 2 else 1) else "> $line"
            })
        }
        val block = action == FormatAction.Code
        if (!block) {
            while (start < end && text[start] in " \t\n") start++
            while (start < end && text[end - 1] in " \t\n") end--
            if (start == end) return null
        }
        val body = text.substring(start, end)
        if (action == FormatAction.Link) {
            val address = link?.trim()?.takeIf(String::isNotEmpty) ?: return null
            val target = if (':' in address) address else "https://$address"
            if (!MessageLinks.isAllowedExternal(target) || ']' in body || '\n' in body) return null
            val encoded = target.replace("(", "%28").replace(")", "%29")
            val result = "[$body]($encoded)"
            return replace(result, start + result.length, 0)
        }
        val left = action.marker ?: "$fence\n"
        val right = action.marker ?: "\n$fence"
        if (start >= left.length && text.startsWith(left, start - left.length) && text.startsWith(right, end)) {
            start -= left.length
            end += right.length
            return replace(body)
        }
        if (body.length > left.length + right.length && body.startsWith(left) && body.endsWith(right)) {
            return replace(body.substring(left.length, body.length - right.length))
        }
        val before = if (block && start > 0 && text[start - 1] != '\n') "\n" else ""
        val after = if (block && end < text.length && text[end] != '\n') "\n" else ""
        return replace(before + left + body + right + after, start + before.length + left.length, body.length)
    }
}
