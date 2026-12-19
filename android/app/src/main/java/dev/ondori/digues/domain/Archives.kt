package dev.ondori.digues.domain

import dev.ondori.digues.core.wire
import java.io.*
import java.util.zip.*
import kotlinx.serialization.json.*

internal fun InputStream.bounded(maximum: Int): ByteArray {
    val bytes = ByteArrayOutputStream()
    val buffer = ByteArray(16384)
    while (true) {
        val n = read(buffer, 0, minOf(buffer.size, maximum - bytes.size() + 1))
        if (n < 0) break
        require(n > 0 && bytes.size() + n <= maximum)
        bytes.write(buffer, 0, n)
    }
    return bytes.toByteArray()
}

internal class AppArchive private constructor(private val zip: ZipFile) {
    val entries: Map<String, ZipEntry> = buildMap {
        require(zip.size() <= 4096)
        for (entry in zip.entries().asSequence()) {
            if (entry.isDirectory) continue
            require(validPath(entry.name) && entry.method in setOf(ZipEntry.STORED, ZipEntry.DEFLATED))
            require(put(entry.name, entry) == null)
        }
    }

    fun read(name: String, limit: Int): ByteArray {
        val entry = requireNotNull(entries[name])
        require(entry.size in 0..limit.toLong())
        val data = zip.getInputStream(entry).use { it.bounded(limit) }
        require(entry.size == data.size.toLong() && CRC32().apply { update(data) }.value == entry.crc)
        return data
    }

    fun json(name: String, limit: Int) = wire.parseToJsonElement(read(name, limit).decodeToString(throwOnInvalidSequence = true))

    companion object {
        fun <T> open(path: String, block: (AppArchive) -> T): T = ZipFile(path).use { block(AppArchive(it)) }
        fun validPath(name: String): Boolean = name.isNotEmpty() && name.length <= 640 && '\\' !in name &&
            !name.any(Char::isISOControl) && name.split('/').none { it.isEmpty() || it == "." || it == ".." }
    }
}

internal fun JsonObject.string(name: String) = (this[name] as? JsonPrimitive)?.contentOrNull
internal fun JsonObject.int(name: String) = (this[name] as? JsonPrimitive)?.intOrNull
internal fun JsonObject.number(name: String) = (this[name] as? JsonPrimitive)?.doubleOrNull?.takeIf(Double::isFinite)
internal fun JsonObject.array(name: String) = this[name] as? JsonArray
internal fun JsonObject.field(name: String) = this[name] as? JsonObject
internal fun JsonObject.flag(name: String) = (this[name] as? JsonPrimitive)?.booleanOrNull
