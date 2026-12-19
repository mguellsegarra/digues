package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.domain.MessageBlock.Table

class TableColumnsTest {
    @Test fun smallColumnsKeepSingleLinesAndLongWordsRemainScrollable() {
        val cells = listOf(CellWidth(0, 20, 72, 72, 72f), CellWidth(1, 20, 75, 181, 181f))
        assertArrayEquals(intArrayOf(92, 201), tableWidths(cells, 2, 400, 44))
        assertArrayEquals(intArrayOf(92, 158), tableWidths(cells, 2, 250, 44))
        assertArrayEquals(intArrayOf(92, 95), tableWidths(cells, 2, 120, 44))
    }

    @Test fun fourLineBudgetKeepsAWideTableReadable() {
        val columns = List(3) { CellWidth(it, 20, 25, 600, 600f) }
        assertArrayEquals(intArrayOf(188, 188, 188), tableWidths(columns, 3, 300, 20))
        assertEquals(20, CellWidth(0, 20, 0, 0, 0f).widthFor(4))
    }

    @Test fun copyKeepsEmptyColumnsAndEscapedCellsWithoutSourceFormatting() {
        val text = "**Hora** | Trajecte | Bitllets\n:-|:-:|-:\n10.00 | Salt \\| Girona | 3\n11.00 | ||Banyoles|| |"
        val table = MessageMarkup.format(text).blocks.single() as Table
        assertEquals("Hora\tTrajecte\tBitllets\n10.00\tSalt | Girona\t3\n11.00\tBanyoles\t", table.tabSeparated())
        assertFalse(MessageMarkup.preview(text).contains("Banyoles"))
    }
}
