package dev.ondori.digues.domain

import dev.ondori.digues.core.*
import java.io.File
import java.net.URLDecoder
import java.util.zip.GZIPInputStream
import kotlinx.serialization.json.*

internal object StickerFiles {
    const val maxAnimation = 128 * 1024
    const val maxImage = 512 * 1024
    val extensions = setOf("gif", "webp", "png", "jpg", "jpeg", "heic", "tgs")
    fun limit(file: String) = if (file.endsWith(".tgs", true)) maxAnimation else maxImage
    fun accepts(name: String) = name.substringAfterLast('.', "").lowercase() in extensions
    fun validName(name: String) = name.isNotBlank() && !name.startsWith('.') && name.toByteArray().size <= 64 &&
        "__" !in name && '/' !in name && '\\' !in name && name.none { it.isISOControl() || it.category == CharCategory.FORMAT }
    fun title(value: String) = value.trim().takeIf { it.isNotEmpty() && it.length <= 64 && it.toByteArray().size <= 128 &&
        it.first() != '.' && '/' !in it && '\\' !in it && "__" !in it && it.none { c -> c.isISOControl() || c in '\u202A'..'\u202E' } }
    fun packName(value: String): String? {
        val clean = value.filterNot { it.isISOControl() || it.category == CharCategory.FORMAT }.trim()
        val clipped = clean.take(64).dropLastWhile { it.isHighSurrogate() }
        var end = clipped.length
        while (end > 0 && clipped.substring(0, end).toByteArray().size > 128)
            end = clipped.offsetByCodePoints(end, -1)
        return title(clipped.substring(0, end))
    }
    fun emoji(fileName: String?): String? = fileName?.split("__", limit = 3)?.takeIf { it.size == 3 }?.get(1)
        ?.trim()?.takeIf { it.isNotBlank() && it.toByteArray().size <= 32 && it.none { c -> c.isISOControl() || c in '\u202A'..'\u202E' } }
    fun vectorSource(m: ChatMessage) = m.fileName?.endsWith(".tgs", true) == true ||
        m.file?.endsWith(".tgs", true) == true || m.fileMime == "application/x-tgsticker"
    fun looksAnimated(m: ChatMessage) = m.viewType == "File" && m.text.isEmpty() && m.file != null &&
        vectorSource(m) && m.fileBytes in 1..maxAnimation.toLong()
    fun pack(name: String?) = name?.endsWith(".stickers.xdc", true) == true
    fun catalog(name: String?) = name.equals("catalog.xdc", true) || name?.endsWith(".catalog.xdc", true) == true
}

internal data class StickerRef(val pack: String, val part: String, val number: String?, val bot: BotInvite?) {
    val command = if (number == null) "/pack $part" else "/pack $pack $number"
    companion object {
        private val slug = Regex("[a-z0-9](?:[a-z0-9-]{0,62}[a-z0-9])?")
        fun parse(source: JsonObject): StickerRef? {
            val item = source.field("meta")?.field("stickerPack") ?: return null
            if (item.int("v") != 1) return null
            val pack = item.string("pack")?.takeIf { slug.matches(it) } ?: return null
            val part = item.string("part")?.takeIf { slug.matches(it) } ?: return null
            val number = item.string("n")
            if (number != null && !number.matches(Regex("[0-9]{1,6}"))) return null
            return StickerRef(pack, part, number, item.string("bot")?.let(BotInvite::parse))
        }
    }
}

internal data class BotInvite(val code: String, val fingerprint: String, val address: String) {
    override fun toString() = "BotInvite(…)"

    companion object {
        fun parse(text: String): BotInvite? {
            val link = (DeepLink.parse(text.trim()) as? DeepLink.Qr)?.code ?: return null
            val open = link.startsWith("openpgp4fpr:", true)
            if (!open && !link.startsWith("https://", true)) return null
            val value = if (open) link.substringAfter(':') else link.substringAfter('#')
            val delimiter = if (open) '#' else '&'
            val fingerprint = value.substringBefore(delimiter).uppercase()
            if (!fingerprint.matches(Regex("[A-F0-9]{40}"))) return null
            val params = mutableMapOf<String, String>()
            for (pair in value.substringAfter(delimiter, "").split('&')) {
                if ('=' !in pair) continue
                val field = pair.substringBefore('=').lowercase()
                val raw = pair.substringAfter('=')
                val decoded = runCatching { URLDecoder.decode(raw, "UTF-8") }.getOrNull() ?: return null
                if (field in setOf("g", "x", "j", "b") || params.put(field, decoded) != null) return null
            }
            if (params["i"].isNullOrEmpty() || params["s"].isNullOrEmpty()) return null
            val address = params["a"] ?: return null
            return if (address.matches(Regex("""[^\s@]+@[^\s@]+""")) && address.none(Char::isISOControl))
                BotInvite(link, fingerprint, address) else null
        }
    }
}

internal object AnimatedStickers {
    fun unpack(data: ByteArray): JsonObject {
        require(data.size in 1..StickerFiles.maxAnimation)
        val raw = GZIPInputStream(data.inputStream()).use { it.bounded(1 shl 20) }
        val text = raw.decodeToString(throwOnInvalidSequence = true)
        var depth = 0
        var literal = false
        var escaped = false
        for (ch in text) {
            if (escaped) escaped = false
            else if (ch == '\\' && literal) escaped = true
            else if (ch == '"') literal = !literal
            else if (!literal && (ch == '{' || ch == '[')) require(++depth <= 32)
            else if (!literal && (ch == '}' || ch == ']')) depth--
        }
        val obj = wire.parseToJsonElement(text).jsonObject
        val frames = requireNotNull(obj.number("op")) - requireNotNull(obj.number("ip"))
        val rate = requireNotNull(obj.number("fr"))
        val w = requireNotNull(obj.number("w"))
        val h = requireNotNull(obj.number("h"))
        require(w > 0 && h > 0 && w <= 1536 && h <= 1536 && rate in 1.0..360.0 &&
            frames > 0 && frames <= 600 && frames / rate <= 9)
        fun checkValue(value: JsonElement) {
            when (value) {
                is JsonArray -> value.forEach(::checkValue)
                is JsonObject -> {
                    require((value["x"] as? JsonPrimitive)?.isString != true)
                    value.values.forEach(::checkValue)
                }
                else -> Unit
            }
        }
        checkValue(obj)
        val assets = obj.array("assets").orEmpty().associate {
            val asset = it.jsonObject
            require(asset.string("p") == null)
            requireNotNull(asset.string("id")) to requireNotNull(asset.array("layers"))
        }
        var shapeBudget = 10_000
        var layerBudget = 2_000
        fun shapes(list: JsonArray?) {
            if (list == null) return
            shapeBudget -= list.size
            require(shapeBudget >= 0)
            for (entry in list) {
                require(entry.jsonObject.string("ty") != "rp")
                shapes(entry.jsonObject.array("it"))
            }
        }
        fun expand(layers: JsonArray, nesting: Int) {
            layerBudget -= layers.size
            require(layerBudget >= 0 && nesting <= 8)
            for (element in layers) {
                val layer = element.jsonObject
                shapes(layer.array("shapes"))
                layer.string("refId")?.let { assets[it] }?.let { expand(it, nesting + 1) }
            }
        }
        expand(requireNotNull(obj.array("layers")), 0)
        return obj
    }
    fun read(path: String) = unpack(File(path).inputStream().use { it.bounded(StickerFiles.maxAnimation) })
}
