package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.graphics.Bitmap
import com.google.zxing.RGBLuminanceSource
import kotlin.random.Random

internal fun hasInviteIcon(pixels: IntArray): Boolean = pixels.count {
    android.graphics.Color.red(it) - android.graphics.Color.green(it) > 40 &&
        android.graphics.Color.blue(it) - android.graphics.Color.green(it) > 40
} > pixels.size / 1000

internal class InviteImageTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext

    private fun payloads(): List<String> {
        val rng = Random(45803)
        fun text(count: Int) = buildString {
            val alphabet = "abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ-_"
            repeat(count) { append(alphabet.random(rng)) }
        }
        return List(48) {
            val head = "https://i.delta.chat/#" + "ABCD".repeat(10) + "&v=3"
            if (it >= 24) {
                val pair = "&i=" + text(24) + "&s=" + text(24) + "&a=guest314%40relay.example.test&n="
                return@List head + pair + when (it % 4) {
                    0 -> "Ada+Digues"
                    1 -> "N%C3%BAria+Digues"
                    2 -> "M%C3%B2nica+de+l%27Estaci%C3%B3"
                    else -> text(it + 20)
                }
            }
            val auth = "&s=" + text(27) + "&a=invite%40example.org&n=Ada+Digues"
            when (it % 3) {
                0 -> head + "&i=" + text(17) + auth
                1 -> head + "&x=" + text(27) + "&i=" + text(17) + auth + "&g=Girona+en+tren"
                else -> head + "&x=" + text(27) + "&j=" + text(17) + auth + "&b=Horaris+de+Girona"
            }
        }
    }

    private fun Bitmap.decodesTo(value: String): Boolean {
        val data = IntArray(width * height)
        getPixels(data, 0, width, 0, 0, width, height)
        return readQr(RGBLuminanceSource(width, height, data)) == value
    }

    private fun badgePixels(image: Bitmap): Boolean {
        val pixels = IntArray(image.width * image.height)
        image.getPixels(pixels, 0, image.width, 0, 0, image.width, image.height)
        return hasInviteIcon(pixels)
    }

    @Test fun profileGroupAndChannelScanAtDisplaySize() = runBlocking {
        val failed = mutableListOf<String>()
        val incomplete = mutableListOf<Int>()
        val inputs = payloads()
        for ((i, input) in inputs.withIndex()) {
            val formats = renderInvites(context, input, 630)
            for (format in listOf(formats.digues, formats.standard)) {
                val bitmap = requireNotNull(format.image)
                val style = if (format === formats.digues) "badged" else "plain"
                if (badgePixels(bitmap) != (format === formats.digues)) incomplete += i
                for (pixels in listOf(240, 360, 480, 630, 720, 840, 960)) {
                    val shown = Bitmap.createScaledBitmap(bitmap, pixels, pixels, false)
                    if (!shown.decodesTo(format.link)) failed += "$i $style $pixels"
                    if (shown !== bitmap) shown.recycle()
                }
                bitmap.recycle()
            }
        }
        assertTrue("Unreadable ${failed.size}/${inputs.size * 14} ${failed.take(16)}", failed.isEmpty())
        assertTrue("Unexpected logo state in samples $incomplete", incomplete.isEmpty())
    }


    @Test fun viewfinderRespectsStrideRotationAndMirroringWhenReadingTheCameraPlane() = runBlocking {
        val link = payloads()[1]
        val src = requireNotNull(renderInvites(context, link, 630).digues.image)
        val logo = Bitmap.createScaledBitmap(src, 360, 360, false)
        val dims = intArrayOf(1280, 720)
        val stride = 1344
        val data = IntArray(360 * 360)
        logo.getPixels(data, 0, 360, 0, 0, 360, 360)
        logo.recycle()
        src.recycle()
        val found = mutableListOf<ScannedQr>()
        val scan = LumaScanner(found::add)
        scan.read(java.nio.ByteBuffer.allocate(42), stride, dims[0], dims[1], 0)
        assertTrue(found.isEmpty())
        fun luma(inverted: Boolean, left: Int) = ByteArray(stride * 719 + 1280) { i ->
            val x = i % stride - left
            val y = i / stride - 160
            val dark = x in 0..359 && y in 0..359 && android.graphics.Color.green(data[y * 360 + x]) < 128
            if (dark xor inverted) 12 else 242.toByte()
        }
        scan.read(java.nio.ByteBuffer.wrap(luma(false, 0)), stride, 1280, 720, 0)
        assertTrue(found.isEmpty())
        for (inverted in listOf(false, true)) {
            val frame = luma(inverted, 500)
            for (rotation in listOf(0, 90, 180, 270)) {
                found.clear()
                val plane = java.nio.ByteBuffer.allocateDirect(frame.size + 32)
                plane.position(32)
                plane.put(frame)
                plane.position(32)
                scan.read(plane, stride, dims[0], dims[1], rotation)
                val code = found.single()
                assertTrue(code.text == dev.ondori.digues.domain.DeepLink.shareable(link))
                val wide = rotation == 0 || rotation == 180
                val width = if (wide) 1280 else 720
                val height = if (wide) 720 else 1280
                val expected = when (rotation) {
                    0 -> 680f to 340f
                    90 -> 380f to 680f
                    180 -> 600f to 380f
                    else -> 340f to 600f
                }
                for (mirror in listOf(false, true)) {
                    val bounds = code.projected(width, height, 2.625f, mirror)
                    assertEquals(if (mirror) width - expected.first else expected.first, bounds.centerX() * width, 3f)
                    assertEquals(expected.second, bounds.centerY() * height, 3f)
                    val clipped = code.projected(1080, 2424, 2.625f, mirror)
                    assertTrue(clipped.left >= 0f && clipped.right <= 1f && clipped.top >= 0f && clipped.bottom <= 1f)
                }
            }
        }
    }

    @Test fun scannerArtworkIsSharedOnlyAcrossMatchingDensities() = runBlocking {
        suspend fun gallery(dpi: Int): androidx.compose.ui.graphics.ImageBitmap {
            val config = android.content.res.Configuration(context.resources.configuration).apply { densityDpi = dpi }
            return requireNotNull(warmTile(context.createConfigurationContext(config), dev.ondori.digues.R.drawable.qr_gallery))
        }
        val compact = gallery(160)
        val large = gallery(480)
        assertEquals(40, compact.width)
        assertEquals(120, large.width)
        assertSame(compact, gallery(160))
        assertSame(large, gallery(480))
    }
}
