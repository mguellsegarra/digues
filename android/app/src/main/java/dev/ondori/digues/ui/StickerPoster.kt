// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 1.3.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import androidx.compose.foundation.layout.Spacer
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.semantics.*
import kotlin.math.max

@Composable
internal fun StickerPoster(image: Bitmap, label: String?, modifier: Modifier) {
    val described = if (label == null) modifier else modifier.semantics { contentDescription = label }
    Spacer(described.drawWithCache {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        val frame = RectF()
        if (!size.isEmpty()) {
            val scale = max(image.width / size.width, image.height / size.height)
            val w = (image.width / scale).toInt()
            val h = (image.height / scale).toInt()
            frame.set((size.width - w) / 2, (size.height - h) / 2, (size.width + w) / 2, (size.height + h) / 2)
            val matrix = Matrix().apply {
                setTranslate(frame.left.toInt().toFloat(), frame.top.toInt().toFloat())
                preScale(1f / scale, 1f / scale)
            }
            paint.shader = BitmapShader(image, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply {
                setLocalMatrix(matrix)
            }
        }
        onDrawBehind { drawContext.canvas.nativeCanvas.drawRect(frame, paint) }
    })
}
