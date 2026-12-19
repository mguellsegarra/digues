package dev.ondori.digues.domain

import kotlinx.serialization.*
import kotlinx.serialization.json.*

internal object ThemeExchange {
    const val LIMIT = 64 * 1024
    private val codec = Json { explicitNulls = false }
    @Serializable private data class FileData(val name: String, val base: String, val paints: Map<String, Paint>)
    @Serializable private data class Paint(
        val accent: Int? = null,
        val messages: List<Int>? = null,
        val background: JsonObject? = null
    )

    private fun checked(value: Int): Int {
        require(value in 0..0xFFFFFF)
        return argb(value)
    }

    private fun colors(source: List<Int>): List<Int> {
        require(source.size in 1..4)
        return source.map(::checked)
    }

    private fun Paint.applied(to: Appearance, palette: String): Appearance {
        val shades = messages?.let(::colors)
        val tinted = accent?.let(::checked)?.takeIf { it != to.accent }?.let { to.withAccent(palette, it) } ?: to
        val base = if (shades == null) tinted else tinted.copy(messageColors = shades, outgoing = shades.first(),
            customMessageColors = shades != tinted.messageColors.ifEmpty { listOfNotNull(tinted.outgoing) })
        val kind = background?.keys?.single() ?: return base
        val values = background.getValue(kind).jsonObject
        val clear = base.copy(image = null, blurred = false, dimmed = false, intensity = null,
            backgroundColors = emptyList(), topColor = null, bottomColor = null)
        return when (kind) {
            "solid" -> clear.copy(wallpaper = kind, topColor = checked(values.getValue("_0").jsonPrimitive.int))
            "scenery" -> {
                val name = values.getValue("_0").jsonPrimitive.content
                require(name in scenery)
                clear.copy(wallpaper = name, blurred = values.getValue("blurred").jsonPrimitive.boolean,
                    dimmed = values.getValue("dimmed").jsonPrimitive.boolean)
            }
            "gradient", "pattern" -> {
                val swatches = colors(codec.decodeFromJsonElement<List<Int>>(values.getValue("colors")))
                val result = clear.copy(wallpaper = kind, topColor = swatches.first(), bottomColor = swatches.last(),
                    backgroundColors = swatches)
                if (kind == "gradient") result else {
                    val pattern = values.getValue("id").jsonPrimitive.content
                    val amount = values.getValue("intensity").jsonPrimitive.float
                    require(pattern in patternNames && amount.isFinite())
                    result.copy(wallpaper = pattern, intensity = amount.coerceIn(-1f, 1f))
                }
            }
            else -> throw SerializationException("Unsupported background")
        }
    }

    fun import(bytes: ByteArray, options: UserOptions): UserOptions {
        require(bytes.size in 1..LIMIT)
        val data = codec.decodeFromString<FileData>(bytes.decodeToString(throwOnInvalidSequence = true))
        val defaults = UserOptions(themeId = data.base)
        require(data.name.isNotBlank() && data.paints.keys == palettes.toSet() && builtIns.any { it.id == data.base })
        return options.saveTheme(data.name, data.base, data.paints.mapValues { (palette, paint) ->
            paint.applied(defaults.themeFor(palette), palette)
        })
    }

    private fun Appearance.background(night: Boolean): JsonObject? {
        val type = wallpaper
        if (type == "photo") return null
        val values = backgroundColors.ifEmpty { listOfNotNull(topColor, bottomColor) }
        return buildJsonObject {
            when {
                type in scenery -> putJsonObject("scenery") {
                    put("_0", type)
                    put("blurred", blurred)
                    put("dimmed", dimmed)
                }
                values.isEmpty() -> return null
                type == "solid" -> putJsonObject(type) { put("_0", rgb(values.first())) }
                type == "gradient" -> putJsonObject(type) { put("colors", codec.encodeToJsonElement(values.map(::rgb))) }
                else -> putJsonObject("pattern") {
                    put("id", type.takeIf { it in patternNames } ?: "doodles")
                    put("colors", codec.encodeToJsonElement(values.map(::rgb)))
                    put("intensity", intensity ?: if (night) -.4f else .5f)
                }
            }
        }
    }

    fun export(theme: SavedTheme, options: UserOptions): ByteArray {
        val paints = palettes.associateWith { key ->
            val style = options.themeFor(key, theme.id)
            val colors = style.messageColors.ifEmpty { listOfNotNull(style.outgoing) }
            Paint(style.accent?.let(::rgb), colors.takeIf { it.isNotEmpty() }?.map(::rgb), style.background(key.startsWith("night")))
        }
        val bytes = codec.encodeToString(FileData(theme.name, theme.base, paints)).encodeToByteArray()
        require(bytes.size <= LIMIT)
        return bytes
    }
}
