package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import dev.ondori.digues.core.wire
import dev.ondori.digues.domain.UserOptions
import kotlinx.serialization.encodeToString

class MessageFontTest {
    @Test fun followsSystemByDefaultAndRetainsExistingExplicitPreferences() {
        assertNull(wire.decodeFromString<UserOptions>("{}").messageSize)
        val before = wire.decodeFromString<UserOptions>("""{"messageSize":21,"largeEmoji":false}""")
        assertEquals(21, before.messageSize)
        assertFalse(before.largeEmoji)
        assertEquals(before, wire.decodeFromString<UserOptions>(wire.encodeToString(before)))
        val reset = wire.encodeToString(before.copy(messageSize = null))
        assertFalse(reset.contains("messageSize"))
        assertFalse(wire.decodeFromString<UserOptions>(reset).largeEmoji)
    }

    @Test fun explicitSizesUseLinearGlyphMetricsIndependentOfPlatformScaling() {
        for (physical in listOf(1f, 1.5f, 2.625f, 3f, 4f)) {
            for (scale in listOf(.85f, 1f, 1.15f, 1.3f, 1.75f, 2f)) {
                val system = Density(physical, scale)
                assertSame(system, system.messageDensity(null))
                for (points in MessageSizes) with(system.messageDensity(points)) {
                    val metrics = MessageType(points)
                    assertEquals(physical * points, system.messagePixels(points), .01f)
                    assertEquals(physical * points, metrics.body.fontSize.toPx(), .01f)
                    assertEquals(physical * points / 2f, metrics.size(8).toPx(), .01f)
                    assertEquals(8f * physical, 8.dp.toPx(), .01f)
                }
            }
        }
    }

    @Test fun valuesOutsideSliderRangeCannotCreateNegativeOrUnboundedFonts() {
        val system = Density(2f)
        assertEquals(16, system.systemMessageSize())
        assertEquals(12.dp, with(system) { MessageType(Int.MIN_VALUE).body.fontSize.toDp() })
        assertEquals(30.dp, with(system) { MessageType(Int.MAX_VALUE).body.fontSize.toDp() })
    }
}
