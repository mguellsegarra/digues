package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import androidx.test.platform.app.InstrumentationRegistry
import dev.ondori.digues.domain.Appearance
import kotlinx.coroutines.runBlocking

internal class WallpaperEdgeTest {
    @Test fun iconsHaveOpaqueBehindThemWithoutChangingChatFadePixels() {
        val width = 128
        val height = 400
        val photo = Bitmap.createBitmap(64, 86, Bitmap.Config.ARGB_8888)
        val source = IntArray(photo.width * photo.height) { Color.rgb(45, 70, 104) }
        photo.setPixels(source, 0, photo.width, 0, 0, photo.width, photo.height)
        val result = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(result)
        val renderer = WallpaperFade(width, height, 88, 82, 48)
        try {
            for (sample in listOf(WallpaperSample(Color.BLACK), WallpaperSample(photo, source), WallpaperSample(Color.GREEN))) {
                result.eraseColor(Color.TRANSPARENT)
                renderer.draw(canvas, sample)
                val before = IntArray(width * height)
                result.getPixels(before, 0, width, 0, 0, width, height)
                renderer.protectSystemBars(canvas)
                val after = IntArray(width * height)
                result.getPixels(after, 0, width, 0, 0, width, height)
                assertTrue(after.take(width * 32).all { Color.alpha(it) == 255 })
                assertTrue(after.takeLast(width * 26).all { Color.alpha(it) == 255 })
                assertArrayEquals(before.copyOfRange(width * 40, width * 366), after.copyOfRange(width * 40, width * 366))
            }
        } finally {
            photo.recycle()
            result.recycle()
        }
    }

    @Test fun aDimmedPhotoNeverReusesTheBrightOrAnotherAccountsSample() = runBlocking {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val first = Long.MAX_VALUE - 4
        val second = first - 1
        val style = Appearance(wallpaper = "forest")
        val key = requireNotNull(style.photoKey(first))
        val darker = requireNotNull(style.copy(dimmed = true).photoKey(first))
        val other = requireNotNull(style.photoKey(second))
        try {
            val sample = requireNotNull(WallpaperSamples.load(app, key))
            assertSame(sample, WallpaperSamples.warm(key))
            assertNull(WallpaperSamples.warm(darker))
            assertNull(WallpaperSamples.warm(other))
            val shade = requireNotNull(WallpaperSamples.load(app, darker))
            assertNotSame(sample, shade)
            val image = requireNotNull(sample.bitmap)
            assertFalse(image.sameAs(shade.bitmap))
            val copy = requireNotNull(WallpaperSamples.load(app, other))
            assertNotSame(sample, copy)
            assertTrue(image.sameAs(copy.bitmap))
            WallpaperSamples.forget(first)
            assertNull(WallpaperSamples.warm(key))
            assertSame(copy, WallpaperSamples.warm(other))
        } finally {
            WallpaperSamples.forget(first)
            WallpaperSamples.forget(second)
        }
    }
}
