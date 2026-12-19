package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.ChatKey

class BrandThemeTest {
    @Test fun allHomeVariantsUseTheDiguesAccentsAndBubbleColors() {
        val options = UserOptions()
        val expected = mapOf("classic" to listOf(0xE1FFC7), "day" to listOf(0x9A4AD6, 0xB5309A),
            "night" to listOf(0x8F45D0, 0xA02C8A), "nightBlue" to listOf(0x7A396F, 0x5D2754))
        for ((key, shades) in expected) {
            val variant = options.themeFor(key)
            assertEquals(argb(if (key.startsWith("night")) 0xD860C4 else 0xA9309A), variant.accent)
            assertEquals(shades, variant.messageColors.ifEmpty { listOfNotNull(variant.outgoing) }.map(::rgb))
        }
        assertEquals(0x2C1E2B, rgb(requireNotNull(options.resolve(true).incoming)))
        assertEquals(-.40f, options.resolve(true).intensity)
        assertEquals(4, options.resolve(false).backdropColors(false).size)
    }

    @Test fun accentUpdatesAutoColorsButNeverAnExplicitMessageGradient() {
        for (palette in palettes) {
            val variant = UserOptions().themeFor(palette)
            val color = argb(0x7B4399)
            val updated = variant.withAccent(palette, color)
            assertEquals(color, updated.accent)
            assertNotEquals(variant.outgoing, updated.outgoing)
            assertEquals(variant.outgoing, updated.withAccent(palette, requireNotNull(variant.accent)).outgoing)
            val custom = variant.copy(customMessageColors = true)
            assertEquals(custom.copy(accent = color), custom.withAccent(palette, color))
        }
    }

    @Test fun perChatAccentCannotChangeTheOtherProfileSameChatOrOtherPalette() {
        val chat = ChatKey(2L, 15L)
        val global = UserOptions()
        val tint = argb(0x007776)
        val changed = global.setStyle(false, chat, global.resolve(false).withAccent("classic", tint))
        assertEquals(tint, changed.resolve(false, chat).accent)
        assertEquals(diguesAccent(false), changed.resolve(false, chat.copy(accountId = 3L)).accent)
        assertEquals(diguesAccent(false), changed.resolve(false).accent)
        assertEquals(diguesAccent(true), changed.resolve(true, chat).accent)
    }

    @Test fun compactDayThemeUsesTheSameVividGradientAsTheDarkPalette() {
        val option = UserOptions(themeId = "gem")
        val gradient = listOf(argb(0x4568AC), argb(0xC75AB3))
        assertEquals(gradient, option.themeFor("day").messageColors)
        assertEquals(gradient, option.themeFor("nightBlue").messageColors)
        assertNotEquals(gradient, option.themeFor("classic").messageColors)
    }

    @Test fun importRetainsExplicitColorsAcrossFurtherAccentChanges() {
        val options = UserOptions()
        val custom = listOf(argb(0x35042B), argb(0x490350))
        val saved = options.setStyle(true, null, options.resolve(true).copy(outgoing = custom.first(),
            messageColors = custom, customMessageColors = true)).saveTheme("Plum")
        val restored = ThemeExchange.import(ThemeExchange.export(saved.themes.single(), saved), options)
        assertEquals(custom, restored.resolve(true).withAccent("nightBlue", argb(0x62CDFF)).messageColors)
    }
}
