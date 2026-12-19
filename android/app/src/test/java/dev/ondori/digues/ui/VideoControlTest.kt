package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
class VideoControlTest {
    @Test fun skipOnlyOnThirdsOfLongClipsAndNeverBeyondTheEnd() {
        assertNull(videoSkip(0f, 1080, 5_000, 15_000))
        assertEquals(999L, videoSkip(32f, 1080, 999, 15_001))
        assertEquals(0L, videoSkip(301f, 1080, 1_000, 15_001))
        assertEquals(4_000L, videoSkip(359.75f, 1080, 14_000, 15_001))
        assertNull(videoSkip(360f, 1080, 11_000, 45_000))
        assertNull(videoSkip(719.75f, 1080, 11_000, 45_000))
        assertEquals(21_000L, videoSkip(720f, 1080, 11_000, 45_000))
        assertNull(videoSkip(725f, 1080, 35_000, 45_000))
        assertEquals(44_999L, videoSkip(725f, 1080, 34_999, 45_000))
        assertNull(videoSkip(32f, 1080, -1, 45_000))
        assertNull(videoSkip(32f, 1080, 45_001, 45_000))
    }

    @Test fun hitAreaCatchesOffCentrePressWithoutMovingAndClampsBothEnds() {
        val track = VideoTrackGeometry(528, 48, 1f)
        assertEquals(14f, track.start, 0f)
        assertEquals(500, track.range)
        assertEquals(.5f, track.down(.5f, 244f), 0f)
        assertEquals(.55f, track.move(269f), 0f)
        assertEquals(1f, track.move(600f), 0f)
        assertEquals(0f, track.move(-10f), 0f)
        assertEquals(1f, track.down(.5f, 527f), 0f)
        assertEquals(0f, track.down(.5f, 1f), 0f)
        assertEquals(.2f, track.down(.5f, 114f), 0f)
        assertEquals(500f, track.offset(1f), 0f)
    }
}
