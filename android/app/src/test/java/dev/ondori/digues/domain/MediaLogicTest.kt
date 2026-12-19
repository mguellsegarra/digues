package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.media.safeName
import kotlin.random.Random

class MediaLogicTest {
    @Test fun albumsFitWithoutOverlapsEvenWithWideImagesAndMissingMeasurements() {
        val rng = Random(43)
        repeat(1500) {
            val width = rng.nextInt(140, 540).toFloat()
            val sizes = List(rng.nextInt(2, 11)) { MediaSize(rng.nextInt(0, 2048), rng.nextInt(0, 2048)) }
            val layout = MosaicLayout.tiles(sizes, width, width * 1.15f)
            assertEquals(sizes.size, layout.size)
            layout.forEachIndexed { index, tile ->
                assertTrue("$tile ($width)", tile.right <= width + .5f && tile.width > 0 && tile.height > 0 && tile.x >= 0 && tile.y >= 0)
                for (other in layout.take(index)) {
                    assertTrue("$tile $other", other.right <= tile.x || tile.right <= other.x ||
                        tile.bottom <= other.y || other.bottom <= tile.y)
                }
            }
        }
    }

    @Test fun albumEmphasizesFirstPortraitAndStacksWideLandscapes() {
        val tall = MediaSize(400, 800)
        val wide = MediaSize(1280, 720)
        val pair = MosaicLayout.tiles(listOf(wide, wide), 300f, 340f)
        assertEquals(300f, pair[0].width, .01f)
        assertEquals(pair[0].bottom + 2f, pair[1].y, .01f)
        val trio = MosaicLayout.tiles(listOf(tall, wide, wide), 300f, 340f)
        assertEquals(340f, trio[0].height, .01f)
        assertEquals(trio[1].x, trio[2].x, .01f)
        assertEquals(trio[0].bottom, trio[2].bottom, .01f)
    }

    @Test fun waveformNormalizesMostPeaksWithoutAmplifyingOutliersOrSilence() {
        val meter = PeakMeter(256L)
        repeat(256) { meter.sample(if (it == 0) 1f else if (it % 4 == 0) -.15f else 0f) }
        val wave = meter.finish(1700)
        assertEquals(1700L, wave.durationMs)
        assertEquals(128, wave.peaks.size)
        assertEquals(64, wave.peaks.count { it == 1f })
        assertEquals(64, wave.peaks.count { it == 0f })
        assertTrue(PeakMeter(1).apply { sample(Float.NaN) }.finish(1).peaks.all { it == 0f })
    }

    @Test fun trimNeverInvertsAndKeepsHalfASecondWherePossible() {
        assertFalse(VoiceTrim(381).left(200).right(50).changed)
        val window = VoiceTrim(1800).left(500).right(1300)
        assertEquals(800L, window.left(Long.MAX_VALUE).start)
        assertEquals(1000L, window.right(-20).end)
        assertEquals(0L, window.left(-1).start)
        assertTrue(window.changed)
    }

    @Test fun flickDirectionOverridesTravelOnLiftOnly() {
        assertNull(RecordingGesture.action(-150f, -100f))
        assertEquals(RecordingGesture.Cancel, RecordingGesture.action(-151f, -130f))
        assertEquals(RecordingGesture.Lock, RecordingGesture.action(-151f, -151f))
        assertEquals(RecordingGesture.Cancel, RecordingGesture.action(-101f, 0f, 0f, 0f))
        assertEquals(RecordingGesture.Lock, RecordingGesture.action(-120f, 0f, -10f, -450f))
        assertEquals(RecordingGesture.Cancel, RecordingGesture.action(0f, -80f, -550f, -450f))
        assertNull(RecordingGesture.action(-25f, -20f, -400f, 12f))
    }

    @Test fun attachmentNameRemainsInsideShareDirectory() {
        assertEquals("pic.jpg", safeName("../../pic.jpg"))
        assertEquals("photo.pdf", safeName("tmp\\..\\photo\u202e.pdf"))
        assertEquals("Digues", safeName("foo/.."))
    }
}
