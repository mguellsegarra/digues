package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
class PowerSavingTest {
    @Test fun neverAlwaysAndUnknownBattery() {
        assertFalse(UserOptions(powerThreshold = 0).powerAt(0).active)
        assertTrue(UserOptions(powerThreshold = 100).powerAt(null).active)
        assertTrue(UserOptions(powerThreshold = 100).powerAt(100).active)
        assertFalse(UserOptions().powerAt(null).active)
        assertNull(PowerSaving.percent(-1, 100))
        assertNull(PowerSaving.percent(0, 0))
    }

    @Test fun crossingTheThresholdRespectsManualOverrides() {
        val prefs = UserOptions(autoPlay = false, autoPlayVideos = true, powerThreshold = 15)
        assertFalse(prefs.powerAt(PowerSaving.percent(29, 200)).active)
        val paused = prefs.powerAt(14)
        assertTrue(paused.active && paused.reduceMotion)
        assertFalse(paused.gifs || paused.stickers || paused.videos || paused.preload)
        val normal = prefs.powerAt(15)
        assertFalse(normal.active || normal.reduceMotion || normal.gifs)
        assertTrue(normal.stickers && normal.videos && normal.preload)
    }
}
