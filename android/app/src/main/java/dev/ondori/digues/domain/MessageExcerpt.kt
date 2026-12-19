package dev.ondori.digues.domain

import dev.ondori.digues.domain.MessageBlock.*

internal fun String.takeWhole(limit: Int): String {
    if (length <= limit) return this
    return take(if (limit > 0 && this[limit - 1].isHighSurrogate()) limit - 1 else limit)
}

// Clip runs after parsing. Re-parsing a prefix can expose a spoiler or navigate to half of a URL.
internal fun FormattedMessage.collapsed(limit: Int): FormattedMessage? {
    require(limit > 0)
    var left = limit - 1
    var clipped = false
    val output = mutableListOf<MessageBlock>()
    fun text(value: String): String {
        if (value.length <= left) {
            left -= value.length
            return value
        }
        val prefix = value.takeWhole(left)
        left = 0
        clipped = true
        return "$prefix…"
    }
    fun inline(value: InlineText): InlineText {
        if (clipped) return InlineText(emptyList())
        if (value.text.length <= left) {
            left -= value.text.length
            return value
        }
        return InlineText(buildList {
            for (run in value.runs) {
                val part = text(run.text)
                if (clipped) {
                    if (part.length > 1) add(run.copy(text = part.dropLast(1)))
                    add(RichRun("…"))
                    break
                }
                add(run)
            }
        })
    }
    for (block in blocks) {
        if (left == 0) {
            output += Paragraph(InlineText(listOf(RichRun("…"))))
            return FormattedMessage(output)
        }
        if (output.isNotEmpty()) left--
        output += when (block) {
            is Paragraph -> Paragraph(inline(block.content))
            is Quote -> Quote(inline(block.content))
            is Code -> block.copy(text = text(block.text))
            Divider -> Divider
            is Table -> block.copy(rows = buildList {
                for (row in block.rows) {
                    if (isNotEmpty()) left = (left - 1).coerceAtLeast(0)
                    add(row.mapIndexed { index, cell ->
                        if (index > 0) left = (left - 1).coerceAtLeast(0)
                        inline(cell)
                    })
                    if (clipped) break
                }
            })
            is ListBlock -> block.copy(items = buildList {
                for (item in block.items) {
                    left = (left - item.marker.length - 1 - item.level * 2 - if (isEmpty()) 0 else 1).coerceAtLeast(0)
                    add(item.copy(content = inline(item.content)))
                    if (clipped) break
                }
            })
        }
        if (clipped) return FormattedMessage(output)
    }
    return null
}

internal fun notificationExcerpt(text: String): String = MessageMarkup.preview(text).takeWhole(512)
