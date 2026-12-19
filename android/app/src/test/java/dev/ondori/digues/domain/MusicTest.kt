package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
internal class MusicTest {
    @Test fun prefersArtistThenAlbumArtistAndDoesNotInventEmptyTags() {
        assertEquals(Music("One", "Ada"), Music.fromTags("  One ", "Ada", "Compilation"))
        assertEquals(Music(null, "Ada"), Music.fromTags("", "\t", " Ada "))
        assertNull(Music.fromTags(null, "\u202e\r\n", " "))
    }

    @Test fun malformedTagsCannotAddRowsOrSplitSurrogatePairs() {
        assertEquals("a b", Music.fromTags("a\r\n\u2066b", null, null)?.title)
        val long = "a".repeat(255)
        assertEquals(long, Music.fromTags(long + "🙂", null, null)?.title)
        assertEquals("🙂", Music.fromTags("🙂", null, null)?.title)
    }

    @Test fun clocksKeepHoursOnBothSidesAndShowUnknownDurations() {
        assertEquals("0:00 / 0:08", Music.time(0, 8))
        assertEquals("3:42 / 59:30", Music.time(222, 3570))
        assertEquals("0:03:42 / 1:55:32", Music.time(222, 6932))
        assertEquals("1:00:00 / -:--", Music.time(3600, 0))
    }
}
