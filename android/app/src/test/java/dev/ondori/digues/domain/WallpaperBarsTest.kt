package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
class WallpaperBarsTest {
    @Test fun iconToneFollowsOppositeEndsEvenWhenTheMiddleIsBright() {
        val width = 60
        val pixels = IntArray(width * 80) { if (it < width * 8) 0xff120716.toInt() else -1 }
        assertEquals(WallpaperBars(false, true), WallpaperBars.from(pixels, width))
        pixels.reverse()
        assertEquals(WallpaperBars(true, false), WallpaperBars.from(pixels, width))
        assertEquals(WallpaperBars(false, false), WallpaperBars.from(intArrayOf(0xff001500.toInt()), 1))
    }

    @Test fun separateLuminanceThresholdsMatchTheHeaderAndGestureArea() {
        for (shade in 0..255) {
            val color = 0xff000000.toInt() or (shade * 0x010101)
            val expected = WallpaperBars(shade >= 184, shade >= 230)
            assertEquals(expected, WallpaperBars.solid(color))
            assertEquals(expected, WallpaperBars.from(IntArray(21) { color }, 3))
        }
    }

    @Test fun oneColumnPhotosUseTheLastPartialTenthAtTheBottom() {
        val pixels = IntArray(11) { -1 }
        pixels[9] = 0xff000000.toInt()
        assertEquals(WallpaperBars(true, false), WallpaperBars.from(pixels, 1))
    }
}
