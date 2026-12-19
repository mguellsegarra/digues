package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
class AvatarPaletteTest {
    @Test fun matchingKeysHaveTheSameGradientEvenWhenTheNameOrLocalIdChanges() {
        for (color in listOf("#ff0020", "#0011ee", "#70b451", "#ffba55", "#a334f7", "#447788", "#0066ff")) {
            for (dark in listOf(false, true)) {
                assertEquals(AvatarGradient.peer(color, 37, dark), AvatarGradient.peer(color.uppercase().drop(1), 129, dark))
            }
        }
        assertEquals(0xffff845e.toInt(), AvatarGradient.peer("#ff0000", 3, false).top)
        assertEquals(0xffdc805b.toInt(), AvatarGradient.peer("#ff0000", 3, true).top)
        assertEquals(0xff46ba43.toInt(), AvatarGradient.peer("#00ff00", 1, true).bottom)
    }

    @Test fun invalidColourNeverOverridesTheStableFallback() {
        val expected = AvatarGradient.peer(null, Int.MIN_VALUE, false)
        for (input in listOf("navy", "ff00", "#11223344", "#zz00ff", "")) {
            assertEquals(expected, AvatarGradient.peer(input, Int.MIN_VALUE, false))
        }
    }
}
