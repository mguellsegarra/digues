// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.domain

import kotlin.math.ceil
import kotlin.math.roundToInt

internal class AttachmentStrip(labels: List<Int>, density: Float, private val viewport: Int) {
    val widths: List<Int>
    private val offsets: List<Int>

    init {
        require(labels.isNotEmpty())
        fun dp(value: Int) = ceil(value * density).toInt()
        val natural = labels.map { text ->
            val t = ((text - dp(40)).toFloat() / dp(16)).coerceIn(0f, 1f)
            val padding = 16f * density * (1f - t) + dp(8) * t
            (text + 2 * padding).toInt().coerceIn(dp(48), dp(84))
        }
        // If that would leave a tab partly covered on a compact phone, try the 8 dp inset first.
        val compact = labels.map { label ->
            (label + 16 * density).coerceIn(48 * density, 84 * density).roundToInt()
        }
        val base = if (natural.sum() > viewport && compact.sum() <= viewport) compact else natural
        val spare = (viewport - base.sum()).coerceAtLeast(0)
        val add = spare / base.size
        widths = base.mapIndexed { i, width -> width + add + if (i == base.lastIndex) spare % base.size else 0 }
        offsets = widths.runningFold(0, Int::plus)
    }

    fun left(index: Int) = offsets[index]
    fun reveal(index: Int) = (left(index) - (viewport - widths[index]) / 2)
        .coerceIn(0, (offsets.last() - viewport).coerceAtLeast(0))
}
