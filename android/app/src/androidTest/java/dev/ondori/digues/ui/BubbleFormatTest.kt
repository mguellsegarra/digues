package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import java.util.Locale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance

class BubbleFormatTest {
    @Test fun avatarInitialsKeepCompleteNamesAndEmojiClusters() {
        for ((name, letters) in listOf("  Joana de la Serra " to "JS", "  " to "", "pau" to "P",
            "A\u0300lex\tPujol" to "A\u0300P", "👩🏽‍💻 Júlia" to "👩🏽‍💻", "🏳️‍🌈 grup" to "🏳️‍🌈", "日本 太郎" to "日太",
            "☕️ Cafè" to "☕️", "💡 proposa" to "💡", "1a Prova" to "1P", "🇯🇵 日本" to "🇯🇵")) {
            assertEquals(letters, EmojiText.initials(name))
        }
    }

    @Test fun durationKeepsBoundaryUnitsAndDropsSecondsOnceLongerThanAMinute() {
        assertEquals("1 second", callDuration(1, Locale.US))
        assertEquals("60 seconds", callDuration(60, Locale.US))
        assertEquals("1 minute", callDuration(61, Locale.US))
        assertEquals("2 minutes", callDuration(121, Locale.US))
        assertEquals("60 minutes", callDuration(3_600, Locale.US))
        assertEquals("1 hour", callDuration(3_601, Locale.US))
        assertEquals("1 hour, 1 minute", callDuration(3_660, Locale.US))
        assertEquals("2 hours, 3 minutes", callDuration(7_415, Locale.US))
    }

    @Test fun eachPartUsesTheAppLanguageIncludingNonEnglishPluralRules() {
        assertEquals("2 segons", callDuration(2, Locale.forLanguageTag("ca")))
        assertEquals("1 hora y 2 minutos", callDuration(3_720, Locale.forLanguageTag("es")))
        assertEquals("2 секунды", callDuration(2, Locale.forLanguageTag("ru")))
        assertEquals("5 секунд", callDuration(5, Locale.forLanguageTag("ru")))
        assertEquals("3秒", callDuration(3, Locale.JAPAN))
    }

    @Test fun labelAndGlyphContrastHoldsAcrossUserSelectedAccents() {
        for (r in 0..255 step 15) for (g in 0..255 step 15) for (b in 0..255 step 15) {
            val tint = Color(r, g, b)
            for (text in listOf(true, false)) {
                val ink = accentForeground(tint, text).luminance() + .05f
                val fill = tint.luminance() + .05f
                val contrast = maxOf(ink, fill) / minOf(ink, fill)
                assertTrue("$r/$g/$b text=$text contrast=$contrast", contrast >= if (text) 4.5f else 3f)
            }
        }
        assertEquals(Color.White, accentForeground(Color(0xFFA9309A), true))
        assertEquals(Color.White, accentForeground(Color(0xFFD860C4), false))
        assertEquals(Color(0xFF1B131A), accentForeground(Color(0xFFD860C4), true))
    }
}
