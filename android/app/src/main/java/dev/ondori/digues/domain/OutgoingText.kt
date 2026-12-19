package dev.ondori.digues.domain

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue

internal val FormattedMessage.previewLink: String?
    get() = firstWebUrl?.takeIf { PublicWeb.fetchable(it) && DeepLink.parse(it) == null }

internal fun String.composerLink(): String? {
    if (isBlank() || trimStart().startsWith('/') || '.' !in this) return null
    return MessageMarkup.format(this).previewLink
}

/** A fast typist may already have started the next message while the send RPC was in flight. */
internal fun TextFieldValue.afterSending(submitted: String): TextFieldValue {
    if (submitted.isEmpty() || !text.startsWith(submitted)) return this
    if (submitted == text) return TextFieldValue()
    val cut = submitted.length
    fun TextRange.shift() = TextRange((start - cut).coerceAtLeast(0), (end - cut).coerceAtLeast(0))
    return TextFieldValue(annotatedString.subSequence(cut, text.length), selection.shift(),
        composition?.takeIf { it.min >= cut }?.shift())
}
