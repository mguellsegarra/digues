// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import androidx.compose.foundation.layout.Spacer
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import dev.ondori.digues.R
import kotlin.math.ceil

@Composable
internal fun FileGlyph(paper: Color, fill: Color, modifier: Modifier) {
    val label = s(R.string.d_file)
    Spacer(modifier.semantics { contentDescription = label }.drawWithCache {
        fun px(value: Int) = ceil(value.dp.toPx())
        val radius = px(2)
        val sheet = Path().apply {
            moveTo(px(7), px(3))
            lineTo(px(14), px(3))
            lineTo(px(21), px(10))
            lineTo(px(21), px(20))
            arcTo(Rect(px(21) - radius * 2, px(19) - radius, px(21), px(19) + radius), 0f, 90f, false)
            lineTo(px(6), px(21))
            arcTo(Rect(px(5), px(19) - radius, px(5) + radius * 2, px(19) + radius), 90f, 90f, false)
            lineTo(px(5), px(4))
            arcTo(Rect(px(5), px(3), px(5) + radius * 2, px(3) + radius * 2), 180f, 90f, false)
            close()
        }
        val fold = Path().apply {
            moveTo(px(14), px(5))
            lineTo(px(19), px(10))
            lineTo(px(14), px(10))
            close()
        }
        val half = px(24).toInt() / 2
        onDrawBehind {
            drawCircle(fill)
            translate(center.x - half, center.y - half) {
                drawPath(sheet, paper)
                drawPath(fold, fill)
            }
        }
    })
}
