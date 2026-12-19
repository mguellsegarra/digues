package dev.ondori.digues

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import java.io.File
import java.io.IOException
import java.nio.file.Files
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

internal class ProfileInventoryTest {
    private val first = Profile(1, "Ada", "", null, "core/photo", 4, "Travelling")

    @Test fun failedFieldReadsKeepTheLastSnapshotWhileOtherProfilesRefresh() = runBlocking {
        var unavailable = true
        val client = FakeCoreClient { name, args ->
            val id = args.firstOrNull()?.jsonPrimitive?.long
            when (name) {
                "get_all_account_ids" -> arg(listOf(2L, 1L, 4L))
                "get_account_info" -> {
                    if (id == 1L && unavailable) throw IOException()
                    wire.encodeToJsonElement(AccountInfo(requireNotNull(id), if (id == 4L) "Unconfigured" else "Configured",
                        if (id == 1L) "Updated" else "B"))
                }
                "get_contact" -> throw IOException()
                "get_fresh_msgs" -> if (id == 1L) throw IOException() else arg(listOf(51, 52))
                else -> error(name)
            }
        }
        val initial = client.profilesKeeping(listOf(first))
        assertEquals(first, initial.last())
        assertEquals(listOf(2L, 1L), initial.map { it.id })
        assertEquals(2, initial.first().unread)
        assertNull(initial.first().bio)
        unavailable = false
        val fresh = client.profilesKeeping(initial)
        assertEquals(4, fresh.last().unread)
        assertEquals("Updated", fresh.last().name)
        assertEquals("Travelling", fresh.last().bio)
    }

    @Test fun coldInventoryFailureCannotBeMistakenForAnEmptyAccountStore() = runBlocking {
        val client = FakeCoreClient { name, _ ->
            when (name) {
                "get_all_account_ids" -> arg(listOf(7))
                "get_account_info" -> throw IOException()
                else -> error(name)
            }
        }
        assertTrue(runCatching { client.profilesKeeping(emptyList()) }.exceptionOrNull() is IOException)
    }

    @Test fun removingOneProfileErasesOnlyItsOwnCacheAndNeverFollowsLinks() {
        val root = Files.createTempDirectory("digues-profile").toFile()
        try {
            val cache = File(root, "cache")
            val files = File(root, "files")
            val prefs = File(root, "prefs")
            fun put(base: File, path: String) = File(base, path).apply { requireNotNull(parentFile).mkdirs(); writeText("a") }
            fun samples(id: Long) = listOf(put(cache, "shared/$id/card/test.txt"),
                put(cache, "apps/$id/index"), put(files, "apps/$id/pin.xdc"),
                put(prefs, "filters/$id-abc"), put(prefs, "drafts/$id/44.json"), put(prefs, "wallpapers/$id/a.jpg"),
                put(cache, "links/$id-photo.jpeg"), put(cache, "voice-$id-fragment.wav"))
            val keep = samples(10)
            val delete = samples(1)
            Files.createSymbolicLink(File(cache, "shared/1/sibling").toPath(), File(cache, "shared/10").toPath())
            val account = put(files, "accounts/1/core")
            removeProfileFiles(1, cache, files, prefs)
            removeProfileFiles(1, cache, files, prefs)
            assertTrue(account.isFile)
            assertTrue(keep.all { it.isFile })
            assertTrue(delete.none { it.exists() })
            assertFalse(File(cache, "shared/1").exists())
        } finally {
            root.deleteRecursively()
        }
    }

    @Test fun removingTheImportingProfileKeepsPhotosUsedByASavedThemeAndOtherChats() {
        val root = Files.createTempDirectory("digues-profile-photos").toFile()
        try {
            val prefs = File(root, "prefs")
            val cache = File(root, "cache").apply { mkdir() }
            val files = File(root, "files").apply { mkdir() }
            val directory = File(prefs, "wallpapers/3").apply { mkdirs() }
            fun photo() = File(directory, "${java.util.UUID.randomUUID()}.jpg").apply { writeText("picture") }
            fun File.appearance() = Appearance(wallpaper = "photo", image = path)
            val global = photo()
            val reused = photo()
            val local = photo()
            val before = UserOptions().setStyle(false, null, global.appearance(), true).saveTheme("Green")
                .setStyle(true, ChatKey(3, 5), local.appearance(), true)
                .setStyle(false, ChatKey(3, 8), reused.appearance(), true)
                .setStyle(true, ChatKey(4, 8), reused.appearance(), true)
            val after = before.copy(profiles = before.profiles - 3L)
            assertEquals(global.path, after.resolve(false).image)
            assertEquals(reused.path, after.resolve(true, ChatKey(4, 8)).image)
            removeProfileFiles(3, cache, files, prefs, after.wallpaperFiles())
            assertTrue(global.isFile)
            assertTrue(reused.isFile)
            assertFalse(local.exists())
        } finally { root.deleteRecursively() }
    }
}
