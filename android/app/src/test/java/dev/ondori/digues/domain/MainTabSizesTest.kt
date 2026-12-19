package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
internal class MainTabSizesTest {
    @Test fun shorterLabelsShareOnlyTheUnusedWidth() {
        val tabs = MainTabSizes.measure(420, 1f) { listOf(30f, 60f, 101f) }
        assertEquals(12, tabs.textSize)
        assertEquals(320, tabs.widths.sum())
        assertEquals(133, tabs.widths.last())
        assertEquals(listOf(79, 108, 133), tabs.widths)
    }

    @Test fun compactTextIsTheLastResort() {
        val queries = mutableListOf<Int>()
        val tabs = MainTabSizes.measure(221, 1f) { size -> queries += size; List(3) { size * 6f } }
        assertEquals(listOf(12, 10), queries)
        assertEquals(10, tabs.textSize)
        assertEquals(221, tabs.widths.sum())
        assertTrue(tabs.widths.all { it in 73..74 })
    }

    @Test fun twoTabsStillFitUnusuallyLongTranslations() {
        val tabs = MainTabSizes.measure(525, 2.625f) { listOf(330f, 260f) }
        assertEquals(525, tabs.widths.sum())
        assertTrue(tabs.widths[0] > tabs.widths[1])
    }
}
