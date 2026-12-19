package dev.ondori.digues.domain

import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS

internal fun UserOptions.wallpaperFiles(): Set<String> = buildSet {
    fun remember(style: Appearance) {
        if (style.wallpaper == "photo") style.image?.let(::add)
    }
    remember(style)
    overrides.values.forEach(::remember)
    wallpaperGallery.values.forEach { it.forEach(::remember) }
    profiles.values.forEach { profile ->
        profile.chatStyles.values.forEach(::remember)
        profile.darkChatStyles.values.forEach(::remember)
        profile.savedWallpapers.values.forEach { it.forEach(::remember) }
    }
}

/** Only the preferences writer may retire a wallpaper. A failed write must leave the previous set readable. */
internal class WallpaperFiles(preferences: File) {
    private val root = File(preferences, "wallpapers")
    private val owned = Regex("""[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\.jpg(?:\.new|\.bak)?""")
    private var retained = emptySet<String>()

    private fun managed(directory: File) = directory.parentFile == root && directory.name.toLongOrNull()?.let { it > 0 } == true &&
        Files.isDirectory(directory.toPath(), NOFOLLOW_LINKS)

    fun afterLoad(options: UserOptions) {
        val keep = options.wallpaperFiles()
        retained = keep
        if (!Files.isDirectory(root.toPath(), NOFOLLOW_LINKS)) return
        // A crash between saving the JPEG and persisting preferences can leave an orphan.
        root.listFiles().orEmpty().filter(::managed).forEach { folder ->
            folder.listFiles().orEmpty().forEach { photo ->
                if (photo.path !in keep) discard(photo)
            }
        }
    }

    fun afterWrite(options: UserOptions) {
        val next = options.wallpaperFiles()
        if (next == retained) return
        if (Files.isDirectory(root.toPath(), NOFOLLOW_LINKS)) {
            for (path in retained - next) {
                val photo = File(path)
                if (photo.parentFile?.let(::managed) == true) discard(photo)
            }
        }
        retained = next
    }

    private fun discard(photo: File) {
        if (owned.matches(photo.name) && Files.isRegularFile(photo.toPath(), NOFOLLOW_LINKS))
            photo.delete()
    }
}
