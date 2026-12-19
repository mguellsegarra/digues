package dev.ondori.digues

import dev.ondori.digues.core.*
import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

// Each core request issues a new invite. Keep just this setup's code across activity recreation.
internal class WelcomeSession(val account: Long) {
    private val lock = Mutex()
    private var code: String? = null

    suspend fun invite(client: CoreClient): String = lock.withLock {
        code ?: client.getChatSecurejoinQrCode(account).also { code = it }
    }
}

internal data class Profile(
    val id: Long, val name: String, val address: String, val color: String?, val photo: String?,
    val unread: Int, val bio: String?
)

// Compare to what the editor displayed, even if a linked device has changed the profile in the meantime.
internal data class ProfileDraft(
    val original: Profile,
    val name: String = original.name,
    val bio: String = original.bio.orEmpty(),
    val photo: String? = original.photo
) {
    val pickedPhoto get() = photo?.takeUnless { it == original.photo }

    fun changes(): Map<String, String?> = buildMap {
        if (name != original.name) put("displayname", name.trim())
        if (bio != original.bio && (original.bio != null || bio.isNotBlank())) put("selfstatus", bio.trim())
        if (photo != original.photo) put("selfavatar", photo)
    }
}

internal suspend fun CoreClient.profilesKeeping(previous: List<Profile>): List<Profile> =
    getAllAccountIds().mapNotNull { id ->
        val old = previous.firstOrNull { it.id == id }
        val info = if (old == null) getAccountInfo(id) else optional { getAccountInfo(id) } ?: return@mapNotNull old
        if (info.kind != "Configured") return@mapNotNull null
        val self = optional { getContact(id, 1) }
        val address = self?.address ?: old?.address.orEmpty()
        val unread = optional { rpc<List<Long>>("get_fresh_msgs", id).size } ?: old?.unread ?: 0
        Profile(id, info.displayName?.takeIf(String::isNotBlank) ?: address, address, info.color, info.profileImage, unread,
            self?.status ?: old?.bio)
    }

internal fun removeProfileFiles(id: Long, cache: File, files: File, preferences: File, retainedPhotos: Set<String> = emptySet()) {
    require(id > 0)
    // Only descend into app-managed namespaces. Never follow links out of this account.
    fun prune(file: File, wallpapers: Boolean = false): Boolean {
        val path = file.toPath()
        if (wallpapers && file.path in retainedPhotos) return false
        if (Files.isDirectory(path, NOFOLLOW_LINKS)) {
            var empty = true
            Files.newDirectoryStream(path).use { children ->
                children.forEach { if (!prune(it.toFile(), wallpapers)) empty = false }
            }
            if (!empty) return false
        }
        Files.deleteIfExists(path)
        return true
    }
    fun folder(root: File, name: String, prefix: String? = null) {
        val base = File(root, name)
        if (!Files.isDirectory(base.toPath(), NOFOLLOW_LINKS)) return
        if (prefix == null) prune(File(base, id.toString()), name == "wallpapers")
        else Files.newDirectoryStream(base.toPath(), "$prefix*").use { children -> children.forEach { prune(it.toFile()) } }
    }
    for (name in listOf("outgoing", "shared", "stickers", "apps", "tiles")) folder(cache, name)
    folder(files, "apps")
    folder(preferences, "wallpapers")
    folder(preferences, "drafts")
    folder(preferences, "filters", "$id-")
    folder(cache, "links", "$id-")
    for (prefix in listOf("share-$id-", "app-$id-", "narrate-$id-", "voice-$id-")) {
        Files.newDirectoryStream(cache.toPath(), "$prefix*").use { children -> children.forEach { prune(it.toFile()) } }
    }
}
