// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.domain

import dev.ondori.digues.core.ChatKey

internal data class ChatBars(val key: ChatKey, val icons: WallpaperBars)

internal data class WallpaperBars(val lightStatusBar: Boolean, val lightNavigationBar: Boolean) {
    companion object {
        private fun brightness(color: Int) = ((color shr 16 and 255) * .2126f +
            (color shr 8 and 255) * .7152f + (color and 255) * .0722f) / 255f

        fun solid(color: Int): WallpaperBars {
            val light = brightness(color)
            return WallpaperBars(light > .721f, light > .9f)
        }

        fun from(pixels: IntArray, width: Int): WallpaperBars {
            require(width > 0 && pixels.isNotEmpty() && pixels.size % width == 0)
            val height = pixels.size / width
            fun band(first: Int, end: Int): Float {
                var sum = 0f
                for (i in first * width until end * width) sum += brightness(pixels[i])
                return sum / ((end - first) * width)
            }
            return WallpaperBars(band(0, maxOf(1, height / 10)) > .721f, band(height * 9 / 10, height) > .9f)
        }
    }
}
