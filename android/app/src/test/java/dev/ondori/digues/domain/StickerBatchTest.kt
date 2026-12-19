package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.media.MediaFile

class StickerBatchTest {
    private fun item(pack: String, name: String, account: Long = 1) = Sticker(
        pack, "🦋", name, MediaFile(account, "$pack/$name", 97, "Sticker", MediaSize(2, 2), 0, 64)
    )
    private val a = item("De ruta", "estany.webp")
    private val b = item("Minai", "hola.png")
    private val c = item("De ruta", "pont.png")
    private val d = item("Sol", "hola.png")
    private val index = StickerIndex(1, listOf(a, b, c, d))
    private val batch = StickerBatch(index, listOf("Sol", "De ruta", "Sol"))

    @Test fun sharePreservesSelectionOrderNamesAndTags() {
        assertEquals(listOf("Sol__🦋__hola.png", "De ruta__🦋__estany.webp", "De ruta__🦋__pont.png"),
            batch.entries.map { it.filename })
        assertTrue(batch.matches(StickerIndex(1, listOf(a, c, d))))
    }

    @Test fun profileSwitchAndChangesInSelectedPacksInvalidateConfirmation() {
        assertFalse(batch.matches(StickerIndex(2, index.files)))
        assertFalse(batch.matches(StickerIndex(1, listOf(a, b, d))))
        assertFalse(batch.matches(StickerIndex(1, listOf(a, b, c, d.copy(tag = "🦆")))))
        assertFalse(batch.matches(StickerIndex(1, index.files + item("Sol", "new.tgs"))))
        assertThrows(IllegalArgumentException::class.java) {
            StickerBatch(StickerIndex(1, listOf(item("Sol", "hola.png", 2))), listOf("Sol"))
        }
        assertThrows(IllegalArgumentException::class.java) { StickerBatch(index, emptyList()) }
    }

    @Test fun partialRemovalOnlyForgetsEntriesThatDisappeared() {
        val keys = listOf(d.key, c.key, b.key, a.key)
        val prefs = ProfileOptions(stickerOrder = listOf("De ruta", "Sol", "Minai"), animatedEmoji = "Sol",
            recentStickers = keys, favoriteStickers = keys, stickerRevisions = keys.associateWith { PackSource(24, 3) })
        val result = batch.afterRemoval(prefs, StickerIndex(1, listOf(b, c)))
        assertEquals(listOf("De ruta", "Minai"), result.stickerOrder)
        assertEquals(listOf(c.key, b.key), result.favoriteStickers)
        assertEquals(result.favoriteStickers, result.recentStickers)
        assertEquals(result.favoriteStickers.toSet(), result.stickerRevisions.keys)
        assertNull(result.animatedEmoji)
        assertEquals(prefs, batch.afterRemoval(prefs, index))
        assertThrows(IllegalArgumentException::class.java) { batch.afterRemoval(prefs, StickerIndex(2, emptyList())) }
    }

    @Test fun reorderKeepsImplicitPacksImplicitUntilTheyAreMoved() {
        val prefs = ProfileOptions(stickerOrder = listOf("Sol", "De ruta"))
        val moved = index.reordered(prefs, listOf("De ruta", "Sol", "Minai"))
        assertEquals(listOf("De ruta", "Sol"), moved.stickerOrder)
        assertEquals(listOf("De ruta", "Sol", "Minai"), index.order(moved))
        assertEquals(listOf("De ruta", "Minai", "Sol"), index.reordered(moved, listOf("De ruta", "Minai", "Sol")).stickerOrder)
        assertSame(prefs, index.reordered(prefs, index.order(prefs)))
        assertSame(prefs, index.reordered(prefs, listOf("Sol", "De ruta", "Missing")))
    }
}
