// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 6.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2020.
 */


package dev.ondori.digues.domain

import kotlin.math.ceil
import kotlin.math.min

internal class GalleryLayout(
    width: Int,
    private val density: Float,
    landscape: Boolean,
    val count: Int,
    val camera: Boolean,
) {
    private fun dp(value: Int) = ceil(value * density).toInt()
    val columns = if (landscape || width >= dp(600)) 4 else 3
    val gap = dp(2)
    // Share rounding across all gaps on a four-column sheet instead of cutting the last image.
    val side = min(width - 2 * dp(4), width - (columns + 1) * gap).coerceAtLeast(columns) / columns
    val inset = (width - columns * side - (columns - 1) * gap).coerceAtLeast(0) / 2
    val cameraRows = when {
        !camera -> 0
        count >= columns -> 2
        else -> 1
    }
    val besideCamera = min(count, cameraRows * (columns - 1))
    val plainRows = (count - besideCamera + columns - 1) / columns
    val height = gap + (plainRows + cameraRows).coerceAtLeast(1) * (side + gap)
    fun plainStart(row: Int) = besideCamera + row * columns
}
