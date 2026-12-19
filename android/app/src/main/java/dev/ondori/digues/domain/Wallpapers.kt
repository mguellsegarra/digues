package dev.ondori.digues.domain

private val lightGradients = listOf(
    listOf(0xDBDDBB, 0x6BA587, 0xD5D88D, 0x88B884),
    listOf(0xFFE6C9, 0xF7B5A5, 0xFFD8A8, 0xE8A0BF),
    listOf(0xC6E2FF, 0xA3C9F9, 0xD8D2FF, 0x9DB8F0),
    listOf(0xF3D9FA, 0xD3B8F5, 0xFBE2F0, 0xC1A5E8),
    listOf(0xE3F4D7, 0xB8E0C8, 0xF6EFC4, 0xA9D6BF),
    listOf(0xD4EDE5, 0xA8D0D5, 0xEDE6C9, 0xBEDDCB),
    listOf(0xF5D6BF, 0xE9BBB2, 0xF6E7CE, 0xE5C9A9),
    listOf(0xD4E2B6, 0xB8CDC4, 0xF4E9C8, 0xCBDAB2),
    listOf(0xE4D9F3, 0xCFCCEA, 0xF0DDD6, 0xD9CCE9),
    listOf(0xF4E9AC, 0xE2E6B8, 0xFAE7BB, 0xD5DCB2),
    listOf(0xE2EAF2, 0xBFD8E3, 0xEDE8DF, 0xCFDBEE),
    listOf(0xF5E2D7, 0xE8C6CA, 0xF4DFDE, 0xD7C4D3),
    listOf(0xF4EBDD, 0xE5D6BC, 0xECE0CA, 0xD9CBBC),
)

private val darkGradients = listOf(
    listOf(0x954A86, 0x7A5EEF, 0xD67CFF, 0xF38B58),
    listOf(0x542B4E, 0x2B1929, 0x3E213A, 0x241522),
    listOf(0x1D3557, 0x457B9D, 0x2A9D8F, 0x264653),
    listOf(0x3C096C, 0x5A189A, 0x9D4EDD, 0x240046),
    listOf(0x7F5539, 0x9C6644, 0xB08968, 0x582F0E),
    listOf(0x8893EC, 0x866DA4, 0x5CA7BC, 0xA19BC6),
    listOf(0xCF895E, 0xB86564, 0xD6A271, 0x996C75),
    listOf(0x3A9CA8, 0x5988B0, 0x6DB5A6, 0x427A99),
    listOf(0x8A9AAB, 0x849195, 0x9D9DAF, 0x718A98),
    listOf(0xB66F60, 0xBC935C, 0xAF7157, 0x955877),
    listOf(0x78986A, 0x8AAB94, 0x919B60, 0x597F74),
    listOf(0x68AF9D, 0x8388CA, 0xA678BB, 0x6496C0),
    listOf(0xA46880, 0xC28B93, 0xAB657C, 0x865677),
)

private val lightSolids = listOf(
    0xFFFFFF, 0xF2EFE9, 0xDCEBDD, 0xD6E6F5, 0xF5DDE6, 0xE8E0F5, 0xF7EBC9,
    0xF8F6EF, 0xEAE2D4, 0xD9EBE6, 0xDBE8F1, 0xF0DADC, 0xE5DDED,
)

private val darkSolids = listOf(
    0x000000, 0x1C1C1E, 0x1B2A1F, 0x14213D, 0x2A1626, 0x231B33, 0x2E2414,
    0x16191D, 0x121B30, 0x172921, 0x302321, 0x291E2C, 0x112A31,
)

internal fun defaultMesh(palette: String): List<Int> = when (palette) {
    "night" -> darkGradients[0]
    "nightBlue" -> darkGradients[1]
    else -> lightGradients[0]
}.map(::argb)

internal fun Appearance.backdropColors(night: Boolean): List<Int> = backgroundColors.ifEmpty {
    when {
        wallpaper == "solid" -> listOf(topColor ?: argb(if (night) 0x181117 else 0xFFFFFF))
        topColor != null || bottomColor != null -> listOfNotNull(topColor, bottomColor)
        else -> defaultMesh(if (night) "nightBlue" else "classic")
    }
}

internal fun Appearance.painted(colors: List<Int>, pattern: String = wallpaper) = copy(
    wallpaper = if (pattern in patternNames || pattern == "pattern") pattern else if (colors.size == 1) "solid" else "gradient",
    topColor = colors.first(), bottomColor = colors.last(), backgroundColors = colors,
    blurred = false, dimmed = false, image = null
)

internal fun wallpaperChoices(night: Boolean): List<Appearance> {
    val gradients = if (night) darkGradients else lightGradients
    val patterns = if (night) gradients.takeLast(8) else gradients
    val solids = if (night) darkSolids else lightSolids
    val plain = Appearance(wallpaper = "solid")
    return patternNames.mapIndexed { i, id ->
        plain.painted(patterns[i % patterns.size].map(::argb), id).copy(intensity = if (night) -.50f else .50f)
    } + scenery.map { Appearance(wallpaper = it, dimmed = night) } +
        gradients.map { plain.painted(it.map(::argb)) } + solids.map { plain.painted(listOf(argb(it))) }
}

internal fun UserOptions.pruneGallery(night: Boolean, key: dev.ondori.digues.core.ChatKey?, removed: Set<Appearance>): UserOptions {
    val keep = backgrounds(night, key).filterNot { it in removed }
    fun <T> Map<T, List<Appearance>>.save(id: T) = if (keep.isEmpty()) this - id else this + (id to keep)
    if (key == null) return copy(wallpaperGallery = wallpaperGallery.save(variant(night)))
    val p = profile(key.accountId)
    return copy(profiles = profiles + (key.accountId to p.copy(savedWallpapers = p.savedWallpapers.save(key.chatId))))
}
