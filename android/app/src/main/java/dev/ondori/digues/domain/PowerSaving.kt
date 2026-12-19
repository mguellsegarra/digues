package dev.ondori.digues.domain

import kotlin.math.roundToInt

internal data class PowerSaving(
    val active: Boolean, val videos: Boolean, val gifs: Boolean, val stickers: Boolean, val preload: Boolean,
    val reduceMotion: Boolean
) {
    companion object {
        fun percent(level: Int, scale: Int) =
            if (scale > 0 && level in 0..scale) (level.toDouble() * 100 / scale).roundToInt() else null
    }
}

internal fun UserOptions.powerAt(battery: Int?): PowerSaving {
    val active = powerThreshold >= 100 || battery != null && battery in 0..100 && battery < powerThreshold
    return PowerSaving(active, !active && autoPlayVideos, !active && autoPlay,
        !active && animateStickers, !active && preloadMedia, active || reduceMotion)
}
