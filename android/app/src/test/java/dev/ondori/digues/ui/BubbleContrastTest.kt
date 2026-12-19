package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import dev.ondori.digues.domain.Appearance

class BubbleContrastTest {
    @Test fun actionsAreLegibleOnBothSidesAndWhenTheProfilePicksMatchingColors() {
        for (background in listOf(0xFF3E618A, 0xFF232E3B, 0xFFEFFFDE, 0xFFFFFFFF, 0xFFA82727, 0xFFACD8EF)) {
            val tint = Color(background)
            for (outgoing in listOf(true, false)) for (style in listOf(Appearance(), Appearance(accent = background.toInt()))) {
                val foreground = style.contentColor(outgoing, tint)
                val label = style.messageAction(outgoing, tint, foreground)
                val a = tint.luminance() + .05f
                val b = label.luminance() + .05f
                assertTrue("${background.toString(16)} against $label", maxOf(a, b) / minOf(a, b) >= 4.5f)
            }
        }
    }

    @Test fun preservesReadableCustomAccent() {
        val style = Appearance(accent = 0xff532a86.toInt())
        assertEquals(Color(0xff532a86), style.messageAction(false, Color.White, Color.Black))
    }
}
