package dev.ondori.digues.domain

import dev.ondori.digues.core.ChatKey
import java.util.UUID
import kotlin.math.*
import kotlinx.serialization.Serializable

@Serializable
internal data class SavedTheme(val id: String, val name: String, val base: String)

internal data class ThemeChoice(
    val id: String, val emoji: String, val pattern: String = "doodles", val tint: Int = 0,
    val colors: List<Int> = emptyList()
)

internal val builtIns = listOf(
    ThemeChoice("home", "🏠"),
    ThemeChoice("spring", "🐥", "botanical", 0x4DCB58, listOf(0x18842E, 0x779329)),
    ThemeChoice("snow", "☃️", "ocean", 0x49ADCC, listOf(0x418CBD, 0x24878D)),
    ThemeChoice("gem", "💎", "space", 0x9E86E9, listOf(0x4568AC, 0xC75AB3)),
    ThemeChoice("studio", "🧑‍🏫", "geometric", 0x5CB6AB, listOf(0x287967, 0x4E95A3)),
    ThemeChoice("tulip", "🌷", "mediterranean", 0xEE935D, listOf(0xD16455, 0xDF9D36)),
    ThemeChoice("heart", "💜", "cats", 0xCE82C8, listOf(0xA04D98, 0xAE557F)),
    ThemeChoice("forest", "🎄", "travel", 0xDCA054, listOf(0xAD5427, 0xD89E2D)),
    ThemeChoice("arcade", "🎮", "music", 0xA58AF7, listOf(0x4498B4, 0x8B56B3, 0xED6F57))
)

internal val palettes = listOf("classic", "day", "night", "nightBlue")
internal val patternNames = listOf("doodles", "cats", "space", "food", "travel", "music", "botanical",
    "ocean", "mediterranean", "geometric")
internal val scenery = listOf("nebula", "forest", "coffee")

internal fun argb(rgb: Int) = rgb or 0xff000000.toInt()
internal fun rgb(color: Int) = color and 0xffffff
internal fun diguesAccent(night: Boolean) = argb(if (night) 0xD860C4 else 0xA9309A)

internal fun blend(color: Int, other: Int, amount: Float): Int {
    fun channel(shift: Int): Int {
        val x = color shr shift and 255
        val y = other shr shift and 255
        return (x + (y - x) * amount).roundToInt().coerceIn(0, 255) shl shift
    }
    return argb(channel(16) or channel(8) or channel(0))
}

internal fun UserOptions.nightAt(minute: Int, brightness: Float?, wasNight: Boolean, system: Boolean): Boolean = when (night) {
    "light" -> false
    "dark" -> true
    "scheduled" -> if (nightFrom <= nightUntil) minute in nightFrom until nightUntil else minute >= nightFrom || minute < nightUntil
    "brightness" -> brightness?.let { it < min(1f, brightnessThreshold + if (wasNight) .03f else 0f) } ?: system
    else -> system
}

internal fun UserOptions.palette(night: Boolean) = if (night) darkPalette else lightPalette
internal fun UserOptions.base(id: String) = themes.firstOrNull { it.id == id }?.base ?: id
internal fun UserOptions.variant(night: Boolean) = "$themeId/${palette(night)}"

internal fun UserOptions.themeFor(palette: String, id: String = themeId): Appearance {
    overrides["$id/$palette"]?.let { return it }
    val dark = palette == "night" || palette == "nightBlue"
    val defaults = style.copy(preset = id, accent = style.accent ?: diguesAccent(dark))
    val initial = when (palette) {
        "day" -> defaults.copy(incoming = argb(0xF1F1F4), outgoing = argb(0x9A4AD6),
            messageColors = listOf(argb(0x9A4AD6), argb(0xB5309A)), wallpaper = "solid", topColor = argb(0xFFFFFF))
        "night" -> defaults.copy(incoming = argb(0x1D1D1D), outgoing = argb(0x8F45D0),
            messageColors = listOf(argb(0x8F45D0), argb(0xA02C8A)), intensity = -.34f,
            backgroundColors = defaultMesh(palette))
        "nightBlue" -> defaults.copy(incoming = argb(0x2C1E2B), outgoing = argb(0x7A396F),
            messageColors = listOf(argb(0x7A396F), argb(0x5D2754)), intensity = -.40f,
            backgroundColors = defaultMesh(palette))
        else -> defaults.copy(intensity = .50f, outgoing = argb(0xE1FFC7), backgroundColors = defaultMesh(palette))
    }
    val choice = builtIns.firstOrNull { it.id == base(id) && it.colors.isNotEmpty() } ?: return initial
    val shades = choice.colors.map { if (palette != "classic") argb(it) else blend(it, 0xffffff, .77f) }
    val backgrounds = listOf(choice.colors.first(), choice.tint, choice.colors.last(), choice.tint)
        .map { if (dark) argb(it) else blend(it, 0xffffff, .74f) }
    return initial.copy(accent = if (dark) argb(choice.tint) else blend(choice.tint, 0, .30f),
        wallpaper = choice.pattern, intensity = if (dark) -.46f else .56f,
        incoming = if (dark) blend(0x181A17, choice.tint, .07f) else initial.incoming,
        messageColors = shades, outgoing = shades.first(), backgroundColors = backgrounds,
        topColor = backgrounds.first(), bottomColor = backgrounds.last())
}

// Holding the hue constant, rescale each channel between the new minimum and maximum.
private fun Int.bubbleShade(dark: Boolean): Int {
    val channels = intArrayOf(this shr 16 and 255, this shr 8 and 255, this and 255)
    val max = channels.max()
    val span = max - channels.min()
    val saturation = if (max == 0) 0f else span.toFloat() / max
    val richness = if (dark) saturation.coerceIn(.3f, .6f) else (saturation * .3f).coerceIn(.12f, .3f)
    val value = 255 * if (dark) .52f else .96f
    fun channel(index: Int): Int {
        val fraction = if (span == 0) 0f else (max - channels[index]).toFloat() / span
        return (value * (1f - fraction * richness)).roundToInt()
    }
    return argb((channel(0) shl 16) or (channel(1) shl 8) or channel(2))
}

internal fun Appearance.withAccent(palette: String, tint: Int): Appearance {
    if (customMessageColors) return copy(accent = tint)
    val dark = palette.startsWith("night")
    val shades = when {
        tint == diguesAccent(dark) -> UserOptions().themeFor(palette).let { it.messageColors.ifEmpty { listOfNotNull(it.outgoing) } }
        palette == "day" -> listOf(blend(tint, 0xffffff, .12f), blend(tint, 0, .08f))
        else -> listOf(tint.bubbleShade(dark))
    }
    return copy(accent = tint, messageColors = shades, outgoing = shades.first())
}

internal fun UserOptions.resolve(night: Boolean, key: ChatKey? = null): Appearance {
    if (key != null) {
        val user = profile(key.accountId)
        val chat = if (night) user.darkChatStyles else user.chatStyles
        chat[key.chatId]?.let { return it }
    }
    return themeFor(palette(night))
}

internal fun UserOptions.setStyle(night: Boolean, key: ChatKey?, value: Appearance?, keep: Boolean = false): UserOptions {
    fun Map<Long, Appearance>.setting(id: Long) = if (value == null) this - id else this + (id to value)
    fun gallery(old: List<Appearance>?) = (listOfNotNull(value) + old.orEmpty()).distinctBy {
        listOf(it.wallpaper, it.topColor, it.bottomColor, it.backgroundColors, it.intensity, it.image, it.blurred, it.dimmed)
    }.take(18)
    if (key == null) {
        val variant = variant(night)
        val changes = if (value == null) overrides - variant else overrides + (variant to value)
        return copy(overrides = changes, wallpaperGallery = if (keep && value != null)
            wallpaperGallery + (variant to gallery(wallpaperGallery[variant])) else wallpaperGallery)
    }
    val user = profile(key.accountId)
    val profile = user.copy(
        chatStyles = if (night) user.chatStyles else user.chatStyles.setting(key.chatId),
        darkChatStyles = if (!night) user.darkChatStyles else user.darkChatStyles.setting(key.chatId),
        savedWallpapers = if (keep && value != null)
            user.savedWallpapers + (key.chatId to gallery(user.savedWallpapers[key.chatId])) else user.savedWallpapers)
    return copy(profiles = profiles + (key.accountId to profile))
}

internal fun UserOptions.backgrounds(night: Boolean, key: ChatKey?): List<Appearance> =
    if (key != null) profile(key.accountId).savedWallpapers[key.chatId].orEmpty() else wallpaperGallery[variant(night)].orEmpty()

internal fun Appearance.withBackdrop(other: Appearance) = copy(
    wallpaper = other.wallpaper, image = other.image, topColor = other.topColor, bottomColor = other.bottomColor,
    backgroundColors = other.backgroundColors, intensity = other.intensity, blurred = other.blurred, dimmed = other.dimmed
)

internal fun UserOptions.saveTheme(name: String, base: String = base(themeId),
                                   paints: Map<String, Appearance> = palettes.associateWith { themeFor(it) }): UserOptions {
    require(name.isNotBlank() && paints.keys == palettes.toSet() && builtIns.any { it.id == base })
    val id = UUID.randomUUID().toString()
    val theme = SavedTheme(id, name.trim(), base)
    val colors = paints.map { (key, value) -> "$id/$key" to value.copy(preset = id) }
    return copy(themeId = id, themes = themes + theme, overrides = overrides + colors)
}

internal fun UserOptions.removeTheme(id: String): UserOptions {
    require(themes.any { it.id == id })
    return copy(themes = themes.filterNot { it.id == id }, themeId = if (themeId == id) "home" else themeId,
        overrides = overrides.filterKeys { !it.startsWith("$id/") },
        wallpaperGallery = wallpaperGallery.filterKeys { !it.startsWith("$id/") })
}
