package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import java.util.Locale

class LocationsTest {
    private val chat = ChatKey(2, 20)
    private val center = Geo(41.982, 2.824)
    private val now = 2_000_000L
    private fun fix(id: Long, sender: Long, seconds: Long, independent: Boolean = false) =
        LocationPoint(id, independent, center.latitude, center.longitude, 12.0, now - seconds, sender, id * 3, chat.chatId)

    @Test fun placeOrderIsLatitudeLongitudeAndNeverOutOfRange() {
        assertEquals(listOf(41.982, 2.824), center.data().location)
        assertEquals("41.98200, 2.82400", center.label(Locale.ROOT))
        assertThrows(IllegalArgumentException::class.java) { Geo(90.01, 1.0).data() }
        assertFalse(Geo(Double.NaN, 0.0).valid)
    }

    @Test fun liveFixesNeedSufficientAccuracyAndEitherTimeOrMovement() {
        val first = LocationFix(center, now, 12.0)
        assertTrue(first.useful(null))
        assertFalse(first.copy(accuracy = 500.0).useful(null))
        assertFalse(first.copy(accuracy = -0.5).useful(null))
        assertFalse(first.copy(time = now + 29).useful(first))
        assertTrue(first.copy(time = now + 30).useful(first))
        assertTrue(first.copy(point = Geo(41.983, 2.824)).useful(first))
        assertFalse(first.copy(point = Geo(41.983, 2.824), time = now - 1).useful(first))
    }

    @Test fun livePeopleAreDistinctAndSessionTracksAreOldestFirst() {
        val data = listOf(fix(1, 1, 5), fix(2, 14, 900), fix(3, 42, 120), fix(4, 42, 0), fix(5, 42, 40),
            fix(6, 55, 0, true), fix(7, 42, 90_000), fix(8, 29, 0).copy(chatId = 21),
            fix(9, 35, 0).copy(longitude = -182.0))
        val history = LocationHistory(chat).merge(data, now)
        assertEquals(listOf(4L), history.live(false, now).map { it.locationId })
        assertEquals(listOf(4L, 1L), history.live(true, now).map { it.locationId })
        assertEquals(listOf(5L, 4L), history.track(42, now - 60).map { it.locationId })
        assertEquals(6L, history.places[18L]?.locationId)
        assertEquals(4L, history.latest(42, 0)?.locationId)
        assertEquals(2L, history.latest(14, 0)?.locationId)
        assertEquals(5, history.recent.size)
    }

    @Test fun mapWrapsAtDatelineClampsAtPolesAndZoomsWithoutMovingTheFocus() {
        val camera = MapPosition(Geo(1.0, 179.999), 12.0)
        val moved = camera.move(-44.0, 0.0, 1.0, 0.0, 0.0, 256.0)
        assertTrue(moved.center.longitude < -179.9)
        assertEquals(44f, camera.offset(moved.center, 256.0).first, .01f)
        val zoom = camera.move(0.0, 0.0, 2.0, 44.0, 0.0, 256.0)
        assertEquals(44f, zoom.offset(moved.center, 256.0).first, .01f)
        assertTrue(camera.move(0.0, 1e9, 1.0, 0.0, 0.0, 256.0).center.latitude <= MapPosition.MAX_LAT)
        val tiles = camera.visible(640, 800, 256.0)
        assertTrue(tiles.all { it.tile.column in 0..4095 && it.tile.row in 0..4095 })
        assertTrue(tiles.any { it.tile.column == 0 })
        assertTrue(tiles.any { it.tile.column == 4095 })
    }
}
