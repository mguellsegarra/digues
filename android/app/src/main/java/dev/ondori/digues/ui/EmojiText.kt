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
import android.icu.lang.UCharacter
import android.icu.lang.UProperty
import android.icu.text.BreakIterator

internal data class EmojiText(val text: String, val size: Int) {
    companion object {
        private val iterator = ThreadLocal.withInitial { BreakIterator.getCharacterInstance() }
        private fun emoji(text: String, start: Int, end: Int): Boolean {
            val point = text.codePointAt(start)
            return UCharacter.hasBinaryProperty(point, UProperty.EMOJI_PRESENTATION) ||
                end - start > Character.charCount(point) && UCharacter.hasBinaryProperty(point, UProperty.EMOJI)
        }

        fun initials(name: String): String {
            val text = name.trim()
            if (text.isEmpty()) return ""
            val split = requireNotNull(iterator.get())
            split.setText(text)
            return try {
                val end = split.following(0)
                val first = text.substring(0, end)
                val last = text.indexOfLast(Char::isWhitespace) + 1
                if (last == 0 || emoji(text, 0, end)) first.uppercase()
                else (first + text.substring(last, split.following(last))).uppercase()
            } finally {
                split.setText("")
            }
        }

        fun parse(source: String): EmojiText? {
            if (source.isEmpty() || source.length > 128) return null
            val text = source.filterNot(Char::isWhitespace)
            val split = requireNotNull(iterator.get())
            split.setText(text)
            var start = split.first()
            var count = 0
            while (start < text.length) {
                val end = split.next()
                if (end <= start || ++count > 3) return null
                if (!emoji(text, start, end)) return null
                start = end
            }
            return if (count == 0) null else EmojiText(text, when (count) { 1 -> 94; 2 -> 78; else -> 64 })
        }
    }
}
