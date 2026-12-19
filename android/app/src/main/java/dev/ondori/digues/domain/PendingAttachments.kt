package dev.ondori.digues.domain

import dev.ondori.digues.core.ChatMessage

// The core appends " [localized kind or filename – size]" to a partial message's caption.
private fun ChatMessage.labelOffset(): Int {
    if (!text.endsWith(']')) return -1
    val split = text.lastIndexOf(" – ")
    if (split < 1 || split + 3 >= text.lastIndex) return -1
    val name = fileName
    if (!name.isNullOrEmpty() && text.regionMatches(split - name.length - 1, "[$name", 0, name.length + 1)) {
        return split - name.length - 1
    }
    val start = text.lastIndexOf('[', split)
    return if (start >= 0 && text.indexOf(']', start) == text.lastIndex) start else -1
}

internal fun ChatMessage.showingPendingAttachment(labels: Map<String, String> = emptyMap()): ChatMessage {
    if (viewType != "Text" || !transferable || fileBytes <= 0L) return this
    val start = labelOffset()
    val label = if (start >= 0) text.substring(start + 1, text.lastIndexOf(" – ")) else null
    val hasSize = dimensionsWidth > 0 && dimensionsHeight > 0
    // JSON-RPC omits the post-message type. Use the same stock strings that generated the suffix.
    val type = when {
        label != null && label == fileName -> "File"
        label != null && label == labels["10"] -> "Video"
        label != null && label == labels["9"] -> "Image"
        label != null && label == labels["23"] -> "Gif"
        hasSize -> if (duration > 0) "Video" else "Image"
        else -> "File"
    }
    val caption = if (start < 0) text else text.substring(0, start).removeSuffix(" ")
    return copy(viewType = type, text = caption)
}
