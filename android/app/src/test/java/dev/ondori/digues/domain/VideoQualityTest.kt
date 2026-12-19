package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
class VideoQualityTest {
    @Test fun capsTheLongEdgeWithoutUpscalingPortraitOrLandscape() {
        assertEquals(MediaSize(848, 478), VideoQuality.Standard.outputSize(MediaSize(3840, 2160)))
        assertEquals(MediaSize(478, 848), VideoQuality.Standard.outputSize(MediaSize(2160, 3840)))
        assertEquals(MediaSize(1920, 1080), VideoQuality.High.outputSize(MediaSize(3840, 2160)))
        assertEquals(MediaSize(360, 240), VideoQuality.High.outputSize(MediaSize(360, 240)))
        assertThrows(IllegalArgumentException::class.java) { VideoQuality.Standard.outputSize(MediaSize(0, 0)) }
    }

    @Test fun preservesLowerSourceBitrates() {
        assertEquals(330_000, VideoQuality.High.rate(330_000))
        assertEquals(1_600_000, VideoQuality.Standard.rate(6_000_000))
        assertEquals(5_000_000, VideoQuality.High.rate(-1))
    }
}
