package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.ChatKey

class AppearanceTest {
    @Test fun scheduleIncludesStartExcludesEndAcrossMidnightAndUsesMinutePrecision() {
        val options = UserOptions(night = "scheduled", nightFrom = 1354, nightUntil = 371)
        fun states(o: UserOptions, vararg times: Int) = times.map { o.nightAt(it, null, false, false) }
        assertEquals(listOf(false, true, true, true, false), states(options, 1353, 1354, 0, 370, 371))
        assertEquals(listOf(false, true, true, false), states(options.copy(nightFrom = 120), 119, 120, 370, 371))
        assertFalse(options.copy(nightFrom = 371).nightAt(371, .1f, true, true))
    }

    @Test fun brightnessHasHysteresisAndFallsBackToSystemWithoutAReading() {
        val options = UserOptions(night = "brightness", brightnessThreshold = .27f)
        assertFalse(options.nightAt(10, .28f, false, true))
        assertTrue(options.nightAt(10, .28f, true, false))
        assertFalse(options.nightAt(10, .31f, true, true))
        assertTrue(options.nightAt(10, null, false, true))
    }

    @Test fun chatAndGalleryOverridesArePrivateToAccountAndPalette() {
        val key = ChatKey(7, 42)
        val options = UserOptions()
        val wallpaper = wallpaperChoices(false).first()
        val themed = options.setStyle(false, key, wallpaper, keep = true)
        assertEquals(wallpaper, themed.resolve(false, key))
        assertEquals(options.resolve(false), themed.resolve(false, ChatKey(8, 42)))
        assertEquals(options.resolve(true), themed.resolve(true, key))
        assertTrue(themed.backgrounds(false, ChatKey(8, 42)).isEmpty())
        assertEquals(listOf(wallpaper), themed.backgrounds(false, key))
        val cleared = themed.setStyle(false, key, null).pruneGallery(false, key, setOf(wallpaper))
        assertEquals(options.resolve(false), cleared.resolve(false, key))
        assertTrue(cleared.backgrounds(false, key).isEmpty())
    }

    @Test fun allFourAppleVariantsRoundTripWithSceneryPatternGradientAndSolid() {
        val apple = """{"name":" Colors ","base":"snow","paints":{
          "day":{"accent":16711935,"messages":[123,126],"background":{"solid":{"_0":4242}}},
          "night":{"background":{"scenery":{"_0":"coffee","blurred":true,"dimmed":false}}},
          "nightBlue":{"background":{"gradient":{"colors":[23,55,14,24]}}},
          "classic":{"background":{"pattern":{"id":"travel","colors":[624,820],"intensity":0.55}}}
        }}"""
        val received = ThemeExchange.import(apple.toByteArray(), UserOptions())
        assertEquals("Colors", received.themes.single().name)
        val data = ThemeExchange.export(received.themes.single(), received)
        val restored = ThemeExchange.import(data, UserOptions())
        assertNotEquals(received.themeId, restored.themeId)
        assertEquals("travel", restored.themeFor("classic").wallpaper)
        assertEquals(.55f, restored.themeFor("classic").intensity)
        assertTrue(restored.themeFor("night").blurred)
        assertEquals("coffee", restored.themeFor("night").wallpaper)
        assertEquals(4242, rgb(requireNotNull(restored.themeFor("day").topColor)))
        assertEquals(listOf(123, 126), restored.themeFor("day").messageColors.map(::rgb))
        assertEquals(0xFF00FF, rgb(requireNotNull(restored.themeFor("day").accent)))
        assertEquals(listOf(23, 55, 14, 24), restored.themeFor("nightBlue").backgroundColors.map(::rgb))
        val removed = restored.removeTheme(restored.themeId)
        assertTrue(removed.overrides.isEmpty())
        assertEquals("home", removed.themeId)
    }

    @Test fun personalPhotoDoesNotLeaveTheDevice() {
        val options = UserOptions().setStyle(false, null, Appearance(wallpaper = "photo", image = "/private/a.jpg")).saveTheme("Home")
        val encoded = ThemeExchange.export(options.themes.single(), options).decodeToString()
        assertFalse("photo" in encoded || "private" in encoded || ".jpg" in encoded)
    }

    @Test fun invalidThemeFilesCannotInjectPhotoPathsOrInvalidPalettes() {
        val sample = """{"name":"Custom","base":"snow","paints":{"classic":{},"night":{},"nightBlue":{},"day":{}}}"""
        for (invalid in listOf(
            sample.replace("Custom", " "),
            sample.replace("snow", "unknown"),
            sample.replace("nightBlue", "missing"),
            sample.replace("\"day\":{}", """"day":{"background":{"photo":{"file":"a.jpg"}}}"""),
            sample.replace("\"day\":{}", """"day":{"accent":-1}"""),
            sample.replace("\"day\":{}", """"day":{"messages":[1,2,3,4,5]}"""),
            sample.replace("\"day\":{}", """"day":{"messages":[16777216]}"""),
            sample.replace("\"day\":{}", """"day":{"messages":[]}"""),
            sample + " ".repeat(65536)
        )) assertThrows(IllegalArgumentException::class.java) { ThemeExchange.import(invalid.toByteArray(), UserOptions()) }
    }
}
