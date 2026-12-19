package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
class StickerImportTest {
    @Test fun preservePackNamesAndTagsOrHonorAnExplicitDestination() {
        val file = "Girona__🌊__Costa.png"
        assertEquals(StickerTarget("Girona", "🌊", "Costa.png"), stickerTarget(file, "Imported", true))
        assertEquals(StickerTarget("Excursions", "🌊", "Costa.png"), stickerTarget(file, "Excursions", false))
        assertEquals(StickerTarget("Girona", "", "Pont.tgs"), stickerTarget("Girona____Pont.tgs", "Imported", true))
        assertEquals(StickerTarget("Imported", "", "Tren.GIF"), stickerTarget("Tren.GIF", "Imported", true))
        assertEquals("Girona__🏳️‍🌈__Bandera.webp", stickerTarget("Girona__🏳️‍🌈__Bandera.webp", "Imported", true)?.filename)
    }

    @Test fun skipHiddenFilesPathComponentsAndUnrecognizedDocuments() {
        for (file in listOf(".spot.png", "../overlay.png", "a__b__../x.png", "a\\b.jpg", "a__z__x.exe",
            "..__🌊__Costa.png", "a__b__c__d.webp", "\u202e.x.png", "a__b__.thumb.jpg", "bad.tgs.zip")) {
            assertNull(file, stickerTarget(file, "Imported", true))
        }
    }

    @Test fun traversalSkipsCyclesAndUsesOpaqueIdsInsteadOfJoiningDisplayNames() {
        val scanned = mutableListOf<String>()
        val rows = stickerTree("opaque") { id, visit ->
            scanned += id
            when (id) {
                "opaque" -> {
                    visit(StickerDocument("sub 1", "Trips", true))
                    visit(StickerDocument("t1", "thumb.png"))
                    visit(StickerDocument("bad", ".other", true))
                }
                "sub 1" -> {
                    visit(StickerDocument("opaque", "Loop", true))
                    visit(StickerDocument("again", "Other folder", true))
                    visit(StickerDocument("t1", "copy.png"))
                    visit(StickerDocument("r", "readme.md"))
                }
                "again" -> visit(StickerDocument("id:20", "Excursions__🚆__Trip.tgs"))
                else -> fail("Visited $id")
            }
        }
        assertEquals(listOf("opaque", "sub 1", "again"), scanned)
        assertEquals(listOf("t1", "id:20"), rows.map { it.id })
    }

    @Test fun providerFailureDoesNotPublishAnIncompleteList() {
        val result = runCatching { stickerTree("r") { id, visit ->
            if (id != "r") error("Interrupted directory")
            visit(StickerDocument("t", "thumb.png"))
            visit(StickerDocument("x", "Other", true))
        } }
        assertTrue(result.isFailure)
    }
}
