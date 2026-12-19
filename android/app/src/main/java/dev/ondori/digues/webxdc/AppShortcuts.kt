package dev.ondori.digues.webxdc

import android.net.Uri
import android.graphics.Bitmap
import android.util.LruCache
import dev.ondori.digues.media.MediaCache
import java.io.ByteArrayOutputStream
import java.nio.file.Files
import android.util.AtomicFile
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.domain.*
import java.io.File
import java.security.MessageDigest
import java.util.UUID
import kotlinx.coroutines.*

internal class AppShortcuts(private val store: AppStore) {
    private val error = R.string.d_this_app_is_already_in_the_attachment_bar_or_the_bar_is_full

    private fun path(account: Long, token: String): File {
        require(token.matches(Regex("[a-f0-9-]{36}")))
        return File(store.app.filesDir, "apps/$account/$token.xdc")
    }

    suspend fun file(account: Long, pin: AppPin) = withContext(Dispatchers.IO) {
        require(pin.valid && !pin.isPoll)
        path(account, pin.token).also { AppLibrary.validate(it) }
    }

    private val icons = LruCache<Pair<Long, String>, Bitmap>(AppPin.LIMIT * 3)
    fun icon(account: Long, pin: AppPin): Bitmap? = icons[account to pin.token]

    private fun iconFile(account: Long, token: String) = path(account, token).resolveSibling("$token.png")

    private suspend fun thumbnail(bytes: ByteArray?) = bytes?.let { optional { MediaCache.firstFrame(it, 216, 4096) } }

    private suspend fun embedded(file: File): Bitmap? = optional {
        val bytes = AppArchive.open(file.path) { archive ->
            listOf("icon.png", "icon.jpg").firstOrNull { it in archive.entries }?.let { archive.read(it, 1_000_000) }
        }
        thumbnail(bytes)
    }

    suspend fun prepare(account: Long, pins: List<AppPin>): List<AppPin> = withContext(Dispatchers.IO) {
        pins.filter { pin ->
            if (!pin.valid || pin.isPoll) return@filter pin.valid
            val file = path(account, pin.token)
            if (Files.notExists(file.toPath())) return@filter false
            if (icon(account, pin) == null) {
                val data = optional { AtomicFile(iconFile(account, pin.token)).readIfPresent() }
                val icon = thumbnail(data) ?: embedded(file)
                ensureActive()
                if (icon != null) icons.put(account to pin.token, icon)
            }
            true
        }.distinctBy { it.appId }.take(AppPin.LIMIT)
    }

    private suspend fun saveIcon(account: Long, token: String, bitmap: Bitmap) {
        val bytes = ByteArrayOutputStream()
        if (bitmap.compress(Bitmap.CompressFormat.PNG, 100, bytes)) {
            optional { AtomicFile(iconFile(account, token)).replace(bytes.toByteArray()) }
        }
        icons.put(account to token, bitmap)
    }

    private fun discard(account: Long, token: String) {
        icons.remove(account to token)
        AtomicFile(path(account, token)).delete()
        AtomicFile(iconFile(account, token)).delete()
    }

    suspend fun add(account: Long, catalog: CatalogApp?, uri: Uri?, replacing: String?): AppPin {
        check(store.accountId == account)
        val token = UUID.randomUUID().toString()
        var inserted = false
        var temporary: File? = null
        try {
            val entry = when {
                catalog?.id == AppPin.POLL_ID || (uri == null && catalog == null) -> AppPin.poll
                else -> {
                    val source = if (uri != null) store.app.copyFile(uri, AppCatalog.maxApp.toLong()) else {
                        val item = requireNotNull(catalog)
                        PickedFile(store.appLibrary.app(account, item), item.file.substringAfterLast('/'), "application/webxdc+zip")
                    }
                    temporary = source.file
                    withContext(Dispatchers.IO) {
                        AppLibrary.validate(source.file)
                        val filename = source.name.takeIf {
                            it.endsWith(".xdc", true) && AppArchive.validPath(it) && '/' !in it && it.length <= 180
                        } ?: "$token.xdc"
                        val data = source.file.readBytes()
                        val id = catalog?.id ?: MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it) }
                        val meta = optional { AppArchive.open(source.file.path) { it.read("manifest.toml", 32 * 1024).decodeToString() } }
                        val title = catalog?.name ?: meta?.let { Regex("""(?m)^name\s*=\s*['"]([^'"\r\n]+)['"]""").find(it)?.groupValues?.get(1) }
                            ?: filename.substringBeforeLast('.')
                        AtomicFile(path(account, token)).replace(data)
                        val icon = thumbnail(catalog?.icon?.let { store.appLibrary.icon(account, it) }) ?: embedded(source.file)
                        if (icon != null) saveIcon(account, token, icon)
                        AppPin(token, id, title, filename, catalog?.summary)
                    }
                }
            }
            currentCoroutineContext().ensureActive()
            ensureAccount(account)
            val pins = store.options.profile(account).pins
            val next = AppPin.place(pins, entry, replacing) ?: throw UserError(error)
            change(account, next)
            inserted = true
            return entry
        } finally {
            withContext(NonCancellable + Dispatchers.IO) {
                temporary?.delete()
                if (!inserted) discard(account, token)
            }
        }
    }

    private fun ensureAccount(account: Long) {
        check(!store.changing && store.accountId == account && store.profiles.any { it.id == account })
    }

    fun change(account: Long, pins: List<AppPin>) {
        ensureAccount(account)
        val previous = store.options.profile(account).pins
        val removed = previous.filter { pin -> pin.valid && !pin.isPoll && pins.none { it.token == pin.token } }
        store.updateProfile(account) { it.copy(pins = pins) }
        if (removed.isNotEmpty()) store.scope.launch(Dispatchers.IO) {
            for (pin in removed) discard(account, pin.token)
        }
    }

    fun forget(account: Long) {
        for (key in icons.snapshot().keys) if (key.first == account) icons.remove(key)
    }
}
