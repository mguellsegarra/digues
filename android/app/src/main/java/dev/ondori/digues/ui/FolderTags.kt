package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import dev.ondori.digues.R
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.*
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.platform.LocalDensity
import java.util.Locale

internal fun FolderTint.color(dark: Boolean) = Color(if (dark) night else day)

@Composable
internal fun FolderTags(folders: List<Folder>, locale: Locale, alignEnd: Boolean = false) {
    val measurer = rememberTextMeasurer(cacheSize = 12)
    val fallback = accent
    val night = dark
    val style = TextStyle(fontWeight = FontWeight.Bold, fontSize = 10.sp)
    val lineHeight = with(LocalDensity.current) { 14.66.sp.toDp() }
    val description = folders.joinToString { it.title }
    Spacer(Modifier.fillMaxWidth().height(lineHeight).semantics { contentDescription = description }.drawWithCache {
        val pad = 4.66.dp.toPx()
        val gap = 4.dp.toPx()
        val radius = CornerRadius(gap)
        val tags = mutableListOf<Pair<TextLayoutResult, Color>>()
        var available = size.width
        fun label(value: String, space: Float = size.width) = measurer.measure(value, style,
            constraints = Constraints(maxWidth = (space - 2 * pad).toInt().coerceAtLeast(0)),
            maxLines = 1, overflow = TextOverflow.Ellipsis)
        fun width(layout: TextLayoutResult) = layout.size.width + 2 * pad
        for ((index, folder) in folders.withIndex()) {
            val left = folders.size - index - 1
            val extra = if (left > 0) width(label("+$left")) + gap else 0f
            val title = folder.title.uppercase(locale)
            val text = label(title)
            if (width(text) + extra > available && (index > 0 || available < extra + 26.dp.toPx())) {
                tags += label("+${left + 1}", available) to fallback
                break
            }
            val shown = if (width(text) + extra <= available) text else label(title, available - extra)
            val tint = folder.color?.let { argb ->
                FolderTint.entries.find { it.day.toInt() == argb }?.color(night) ?: Color(argb)
            } ?: fallback
            tags += shown to tint
            available -= width(shown) + gap
        }
        val start = if (alignEnd) (size.width - tags.fold(-gap) { w, tag -> w + width(tag.first) + gap }).coerceAtLeast(0f) else 0f
        onDrawBehind {
            var x = start
            for ((text, tint) in tags) {
                val ink = when {
                    night && tint.luminance() < .4f -> lerp(tint, Color.White, .38f)
                    !night && tint.luminance() > .15f -> lerp(tint, Color.Black, .26f)
                    else -> tint
                }
                drawRoundRect(tint.copy(alpha = if (night) .18f else .12f), Offset(x, 0f), Size(width(text), size.height), radius)
                drawText(text, color = ink, topLeft = Offset(x + pad, (size.height - text.size.height) / 2))
                x += width(text) + gap
            }
        }
    })
}
