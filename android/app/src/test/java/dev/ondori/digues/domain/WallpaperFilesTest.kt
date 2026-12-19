package dev.ondori.digues.domain

import org.junit.Test
import org.junit.Assert.*
import dev.ondori.digues.core.ChatKey
import java.io.File
import java.nio.file.Files
import java.util.UUID

class WallpaperFilesTest {
    @Test fun persistedReferencesAcrossProfilesAndThemeCopiesProtectImagesUntilLastRemoval() {
        val root = Files.createTempDirectory("digues-wallpapers").toFile()
        try {
            val photos = File(root, "wallpapers/21").apply { mkdirs() }
            val wallpaper = File(photos, "${UUID.randomUUID()}.jpg").apply { writeText("old") }
            val other = File(photos, "${UUID.randomUUID()}.jpg").apply { writeText("next") }
            val orphan = File(photos, "${UUID.randomUUID()}.jpg").apply { writeText("interrupted") }
            val a = Appearance(wallpaper = "photo", image = wallpaper.path)
            val b = Appearance(wallpaper = "photo", image = other.path)
            val key = ChatKey(21, 14)
            val global = UserOptions().setStyle(false, null, a, true)
            val copy = global.saveTheme("Camins").setStyle(true, key, a, true).setStyle(true, key, b, true)
            val storage = WallpaperFiles(root)
            storage.afterLoad(copy)
            assertFalse(orphan.exists())
            assertTrue(wallpaper.exists() && other.exists())
            val noCopies = copy.removeTheme(copy.themeId).setStyle(false, null, null).pruneGallery(false, null, setOf(a))
            storage.afterWrite(noCopies)
            assertTrue(wallpaper.exists())
            val pruned = noCopies.pruneGallery(true, key, setOf(a, b))
            storage.afterWrite(pruned)
            assertFalse(wallpaper.exists())
            assertTrue(other.exists())
            storage.afterWrite(pruned.setStyle(true, key, null))
            assertFalse(other.exists())
        } finally { root.deleteRecursively() }
    }

    @Test fun unexpectedFilesLinksAndPathsOutsideTheManagedNamespaceSurvive() {
        val root = Files.createTempDirectory("digues-wallpaper-scope").toFile()
        try {
            val directory = File(root, "wallpapers/1").apply { mkdirs() }
            val outside = File(root, "elsewhere/1").apply { mkdirs() }
            val private = File(outside, "${UUID.randomUUID()}.jpg").apply { writeText("outside") }
            val legitimate = File(directory, "shared.jpg").apply { writeText("outside library") }
            val symlink = File(root, "wallpapers/2")
            Files.createSymbolicLink(symlink.toPath(), outside.toPath())
            val toFile = File(directory, "${UUID.randomUUID()}.jpg")
            Files.createSymbolicLink(toFile.toPath(), private.toPath())
            val previous = listOf(private, legitimate, toFile, File(symlink, private.name)).map {
                Appearance(wallpaper = "photo", image = it.path)
            }
            val storage = WallpaperFiles(root)
            storage.afterLoad(UserOptions(wallpaperGallery = mapOf("test" to previous)))
            storage.afterWrite(UserOptions())
            storage.afterLoad(UserOptions())
            assertTrue(previous.all { File(requireNotNull(it.image)).isFile })
        } finally {
            File(root, "wallpapers/2").delete()
            root.deleteRecursively()
        }
    }
}
