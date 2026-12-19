package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.media.MediaFile
import java.io.*
import java.util.zip.*

class StickerTest {
    private fun compressed(text: String): ByteArray = ByteArrayOutputStream().let { out ->
        GZIPOutputStream(out).use { it.write(text.toByteArray()) }
        out.toByteArray()
    }

    private fun <T> archive(vararg entries: Pair<String, String>, block: (AppArchive) -> T): T {
        val file = File.createTempFile("pack", ".xdc")
        try {
            ZipOutputStream(file.outputStream()).use { stream ->
                for ((name, value) in entries) {
                    stream.putNextEntry(ZipEntry(name))
                    stream.write(value.toByteArray())
                    stream.closeEntry()
                }
            }
            return AppArchive.open(file.path, block)
        } finally { file.delete() }
    }

    @Test fun acceptsOnlyBoundedVectorAnimations() {
        val sample = """{"w":512,"h":512,"fr":60,"ip":0,"op":120,"layers":[{"ty":4,"shapes":[]}]}"""
        assertEquals(512, AnimatedStickers.unpack(compressed(sample)).int("w"))
        for (invalid in listOf(
            sample.replace("120", "620"),
            sample.replace("512", "16384"),
            sample.replace("[]", """[{"ty":"rp"}]"""),
            sample.replace("[]", """[{"x":"expression"}]"""),
            sample.dropLast(1) + ""","assets":[{"id":"a","p":"data:"}]}""",
            sample.replace("\"ty\":4", "\"refId\":\"a\"").dropLast(1) +
                ""","assets":[{"id":"a","layers":[{"refId":"a"}]}]}""",
            " ".repeat((1 shl 20) + 1), "[".repeat(5000), "{}"
        )) assertTrue(runCatching { AnimatedStickers.unpack(compressed(invalid)) }.isFailure)
    }

    @Test fun archivesDoNotEscapeAndManifestIsChecked() {
        val manifest = """{"v":1,"rev":3,"title":"Jazz","files":[{"n":"note.webp","f":"assets/a","e":"🎵"},{"n":"../../x.webp","f":"assets/a"}]}"""
        val pack = archive("stickers.json" to manifest, "assets/a" to "z") { PackManifest.read(it) }
        assertEquals(1, pack.entries.size)
        assertEquals("Jazz/note.webp", pack.part)
        val prefs = ProfileOptions(stickerRevisions = mapOf(pack.part to PackSource(14, 2)))
        assertTrue(pack.update(prefs, 14))
        assertFalse(pack.update(prefs, 13))
        assertFalse(pack.copy(revision = 2).update(prefs, 14))
        assertFalse(pack.copy(revision = 1).update(prefs, 14))
        for (path in listOf("/outside", "../s", "files//blob", "a\\b", "a/../b", "./test"))
            assertTrue(runCatching { archive(path to "x") { it.read(path, 8) } }.isFailure)
        assertTrue(runCatching { archive("big" to "abcd") { it.read("big", 3) } }.isFailure)
    }

    @Test fun matchesEachTagAndKeepsFavoritesAcrossRenames() {
        val sticker = Sticker("Hello", "👋🖐️", "wave.png", MediaFile(1, "wave.png", 0, "Sticker", MediaSize(2, 2), 0, 8))
        val index = StickerIndex(1, listOf(sticker))
        assertEquals(sticker, index.suggestions("👋🏽").single())
        assertEquals(sticker, index.suggestions("🖐").single())
        assertTrue(index.suggestions("👋 👋").isEmpty())
        val prefs = ProfileOptions(favoriteStickers = listOf(sticker.key), stickerOrder = listOf("Hello"))
        val moved = prefs.movedPack("Hello", "Hola")
        assertEquals(listOf("Hola/wave.png"), moved.favoriteStickers)
        assertTrue(moved.movedPack("Hola", null).favoriteStickers.isEmpty())
        assertEquals("👋🖐️", StickerFiles.emoji(sticker.filename))
        assertTrue(runCatching { stickerName("../pack", "👋", "wave.png") }.isFailure)
    }

    @Test fun catalogChecksPreviewsAndSearchesDiacritics() {
        val json = """{"v":2,"top":2,"packs":[{"id":"1","title":"Cafè", "count":6,"preview":["a.png"]},{"id":"2","title":"Tea","count":1,"cover":"missing.png"}]}"""
        val loaded = archive("index.json" to json, "a.png" to "abc") { StickerCatalog.read(it) }
        assertEquals(1, loaded.entries.size)
        assertEquals("Cafè", loaded.filter("CAFE").single().title)
        assertTrue(loaded.filter("Tea").isEmpty())
    }

    @Test fun botInvitationsMustBeUnambiguousContacts() {
        val value = "openpgp4fpr:" + "A".repeat(40) + "#a=bot%40example.org&i=abc&s=def"
        assertEquals("bot@example.org", BotInvite.parse(value)?.address)
        assertNull(BotInvite.parse("$value&g=group"))
        assertNull(BotInvite.parse("$value&a=other%40example.org"))
        assertNull(BotInvite.parse(value.substringBefore("&s")))
    }

    @Test fun v2CatalogueReservesOnlyIntactFeaturedStripsAndFiltersLikeTheBot() {
        val json = """{"v":2,"top":3,"suggest":["Pau"," Pau ","☕"," "],"packs":[
            {"id":"nearby","title":"Cafè amb llet","count":3,"preview":["a.png","b.png"],"cover":"c.png","emojis":["☕️"]},
            {"id":"fun","title":"Aﬃches!","count":3000,"cover":"b.png"},
            {"id":"red","title":"Tea time","count":5,"preview":["b.png","a.png"]},
            {"id":"red","title":"Duplicate","count":7,"cover":"b.png"}]}"""
        val catalog = archive("index.json" to json, "shelf.json" to """{"kind":"search","query":" CAfè "}""",
            "a.png" to "a", "b.png" to "b", "c.png" to "c", block = StickerCatalog::read)
        assertTrue(catalog.full)
        assertEquals("CAfè", catalog.query)
        assertEquals(listOf("Pau", "☕"), catalog.chips)
        assertEquals(3, catalog.entries.size)
        assertEquals("c.png", catalog.featured.single().cover)
        assertEquals(listOf("a.png", "b.png"), catalog.featured.single().previews)
        assertEquals(1000, catalog.rest.first().count)
        for (query in listOf("☕", "CAFÉ", "llet  cafe", "nearby")) assertEquals("nearby", catalog.filter(query).single().id)
        assertEquals("fun", catalog.filter("affi").single().id)
        assertTrue(catalog.filter("red tea").isEmpty())
        assertEquals(catalog.entries, catalog.filter("  "))
        for (seed in 0..15) {
            val result = StickerCatalog.shuffled(catalog.rest, kotlin.random.Random(seed))
            assertEquals(catalog.rest.reversed(), result)
        }
    }

    @Test fun damagedV2FallsBackToLegacyManifestAndIgnoresIrrelevantSearchText() {
        val json = """[{"id":"east","title":"Sunrise","count":2,"preview":["sun.webp"]}]"""
        for (bad in listOf("{", """{"v":2,"packs":[]}""", """{"v":2,"packs":[{"id":"x"}]}""")) {
            val shelf = """{"view":"lucky","query":"discard"}"""
            val catalog = archive("index.json" to bad, "packs.json" to json, "shelf.json" to shelf,
                "sun.webp" to "s", block = StickerCatalog::read)
            assertFalse(catalog.full)
            assertTrue(catalog.lucky)
            assertEquals("", catalog.query)
            assertEquals("Sunrise", catalog.featured.single().title)
            assertTrue(catalog.rest.isEmpty())
        }
    }

    @Test fun considersOnlyCheckedAnimatedCoversAndOneWholeGraphemePerSticker() {
        val manifest = """{"v":1,"title":"Camins","cover":"opaque/1","files":[
            {"f":"opaque/1","n":"run.tgs","e":" _/👩🏿‍🚀🚂"},
            {"f":"opaque/2","n":"view.jpg","e":"\u202e 🏞️☀️"}]}"""
        fun read(cover: String) = archive(
            "stickers.json" to manifest.replace("\"cover\":\"opaque/1\"", "\"cover\":\"$cover\""),
            "opaque/1" to "z", "opaque/2" to "s"
        ) { PackManifest.read(it) }
        val animation = read("opaque/1")
        assertEquals(animation.entries.first(), animation.cover)
        assertEquals("👩🏿‍🚀", animation.entries.first().emoji)
        assertEquals("🏞️", animation.entries.last().emoji)
        assertNull(read("opaque/2").cover)
        assertNull(read("other.tgs").cover)
        assertEquals("", StickerIndex.firstTag("/_ \r\n"))
    }

    @Test fun freeTextAndPunctuationNeverClaimAnAnimatedSticker() {
        assertTrue(StickerIndex.symbols("9#·き→♭").isEmpty())
        assertEquals(setOf("👋", "🖐", "8⃣"), StickerIndex.symbols("👋🏻🖐️8️⃣"))
    }

    @Test fun removingOneOfOneHundredTagsKeepsTheChosenAnimationAndItsIdentity() {
        val tags = EmojiCatalog.symbols.filter { it.codePointCount(0, it.length) == 1 }.take(100)
        val items = tags.mapIndexed { i, tag ->
            val file = MediaFile(8, "$i.tgs", 0, "Sticker", MediaSize(128, 128), 0, 100)
            Sticker("Batec", tag, file.path, file)
        }
        val index = StickerIndex(8, items)
        assertEquals(listOf("Batec"), index.animationPacks(null))
        val smaller = StickerIndex(8, items.dropLast(1))
        assertTrue(smaller.animationPacks(null).isEmpty())
        assertEquals(listOf("Batec"), smaller.animationPacks("Batec"))
        assertEquals(items.first().file, smaller.animated(tags.first(), "Batec"))
        assertNull(smaller.animated(tags.first(), null))
        assertNull(smaller.animated(tags.last(), "Batec"))
        assertNull(smaller.animated(tags.first().repeat(2), "Batec"))
        val prefs = ProfileOptions(animatedEmoji = "Batec")
        val renamed = prefs.movedPack("Batec", "Ter")
        assertEquals("Ter", renamed.animatedEmoji)
        assertNull(renamed.movedPack("Ter", null).animatedEmoji)
    }
}
