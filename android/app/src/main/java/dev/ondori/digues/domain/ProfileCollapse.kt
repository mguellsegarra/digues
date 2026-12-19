// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.domain

import kotlin.math.ceil

internal class ProfileCollapse(
    private val expandedY: Float,
    private val hiddenY: Float,
    private val fullSize: Float,
    private val smallSize: Float
) {
    private val range = (expandedY - hiddenY).coerceAtLeast(1f)
    fun visible(scroll: Int): Float = ((expandedY - scroll - hiddenY) / range).coerceIn(0f, 1f)

    fun scale(visible: Float) = (smallSize + (fullSize - smallSize) * visible) / fullSize

    fun cameraAlpha(visible: Float) = ((visible - .75f) / .25f).coerceIn(0f, 1f)

    fun settle(scroll: Int): Int? {
        val shown = visible(scroll)
        return when {
            shown <= 0f || shown >= 1f -> null
            shown >= .5f -> 0
            else -> ceil(range).toInt()
        }
    }
}
