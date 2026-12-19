package dev.ondori.digues.domain

import kotlin.math.roundToInt

internal enum class VideoQuality(val maximum: Int, val bitrate: Int) {
    Standard(848, 1_600_000), High(1920, 5_000_000);

    fun outputSize(source: MediaSize): MediaSize {
        require(source.width > 0 && source.height > 0)
        val factor = minOf(1.0, maximum.toDouble() / maxOf(source.width, source.height))
        fun even(dimension: Int) = (dimension * factor / 2.0).roundToInt().coerceAtLeast(1) * 2
        return MediaSize(even(source.width), even(source.height))
    }

    fun rate(sourceRate: Int?) = sourceRate?.takeIf { it > 0 }?.coerceAtMost(bitrate) ?: bitrate

    companion object {
        fun from(name: String) = if (name == "high") High else Standard
    }
}
