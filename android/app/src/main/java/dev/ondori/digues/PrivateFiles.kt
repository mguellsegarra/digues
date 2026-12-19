package dev.ondori.digues

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import android.webkit.MimeTypeMap
import dev.ondori.digues.domain.RecoveryKey
import java.io.File
import java.io.IOException
import java.security.KeyStore
import java.security.MessageDigest
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlinx.coroutines.*

internal data class PickedFile(val file: File, val name: String, val mime: String)

internal suspend fun Context.copyFile(uri: Uri, maxBytes: Long = Long.MAX_VALUE): PickedFile = withContext(Dispatchers.IO) {
    require(uri.scheme == "content")
    val resolver = contentResolver
    val mime = resolver.getType(uri) ?: "application/octet-stream"
    val displayName = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
        if (it.moveToFirst()) it.getString(0) else null
    }?.substringAfterLast('/')?.substringAfterLast('\\')?.take(240)
    val ext = displayName?.substringAfterLast('.', "")?.takeIf { it.matches(Regex("[A-Za-z0-9]{1,12}")) }
        ?: MimeTypeMap.getSingleton().getExtensionFromMimeType(mime) ?: "bin"
    val file = File(cacheDir, "picked-${UUID.randomUUID()}.$ext")
    try {
        val input = resolver.openInputStream(uri) ?: throw IOException("Unreadable file")
        input.use { source ->
            file.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                var total = 0L
                while (true) {
                    ensureActive()
                    val count = source.read(buffer)
                    if (count < 0) break
                    total += count
                    if (total > maxBytes) throw IOException("File too large")
                    output.write(buffer, 0, count)
                }
            }
        }
        PickedFile(file, displayName?.takeIf { it.isNotBlank() } ?: file.name, mime)
    } catch (e: Exception) {
        file.delete()
        throw e
    }
}

internal fun AtomicFile.readIfPresent(): ByteArray? {
    // Older Android versions keep the recoverable previous value under a .bak name.
    val backup = File(baseFile.path + ".bak")
    if (java.nio.file.Files.notExists(baseFile.toPath()) && java.nio.file.Files.notExists(backup.toPath())) return null
    return readFully()
}

internal fun AtomicFile.replace(bytes: ByteArray) {
    val stream = startWrite()
    try {
        stream.write(bytes)
        finishWrite(stream)
    } catch (e: Exception) {
        failWrite(stream)
        throw e
    }
}

internal class DeviceSecrets(private val context: Context, private val directory: File? = null) {
    private val lock = Any()

    private fun file(name: String): AtomicFile {
        val hash = MessageDigest.getInstance("SHA-256").digest(name.toByteArray()).joinToString("") { "%02x".format(it) }
        return AtomicFile(File(directory ?: context.noBackupFilesDir, "secret-$hash"))
    }

    private fun key(create: Boolean): SecretKey {
        val alias = "dev.ondori.digues.local"
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        check(create)
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build()
        )
        return generator.generateKey()
    }

    private fun read(name: String): String? {
        val source = file(name)
        val encrypted = source.readIfPresent() ?: return null
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(false), GCMParameterSpec(128, encrypted, 0, 12))
        cipher.updateAAD(name.toByteArray())
        return cipher.doFinal(encrypted, 12, encrypted.size - 12).decodeToString()
    }

    private fun write(name: String, value: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key(true))
        cipher.updateAAD(name.toByteArray())
        file(name).replace(cipher.iv + cipher.doFinal(value.toByteArray()))
    }

    suspend fun get(name: String) = withContext(Dispatchers.IO) { synchronized(lock) { read(name) } }
    suspend fun set(name: String, value: String?) = withContext(Dispatchers.IO) {
        synchronized(lock) {
            if (value.isNullOrEmpty()) file(name).delete() else write(name, value)
        }
    }

    suspend fun replaceSecret(name: String, expected: String, value: String) = withContext(Dispatchers.IO) {
        synchronized(lock) {
            check(read(name).orEmpty() == expected)
            if (value.isEmpty()) file(name).delete() else write(name, value)
        }
    }

    suspend fun switchServer(previous: String?, next: String, token: String?) = withContext(Dispatchers.IO) {
        synchronized(lock) {
            // Validate existing entries before changing either one. A failed read must leave both untouched.
            val old = previous?.let { read(it) }
            val saved = if (previous != next) read(next) else old
            if (token != null) write(next, token) else if (saved != null && previous != next) file(next).delete()
            if (previous != null && previous != next && old != null) file(previous).delete()
        }
    }

    suspend fun backupKey(address: String, adopt: String? = null) = withContext(Dispatchers.IO) {
        require(address.isNotEmpty())
        val name = "backup." + address.lowercase()
        synchronized(lock) {
            read(name) ?: (adopt?.let(RecoveryKey::parse) ?: RecoveryKey.generate()).also { write(name, it) }
        }
    }
}
