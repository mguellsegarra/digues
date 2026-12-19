// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import kotlin.math.ceil

internal class PhotoCropFrame(density: Float) {
    private val line = ceil(2 * density).toInt()
    private val length = ceil(16 * density).toInt()
    private val grip = ceil(3 * density).toInt()
    private val frame = Paint().apply { color = 0xb2ffffff.toInt() }
    private val handles = Paint().apply { color = Color.WHITE }
    private val shade = Paint().apply { color = 0x80000000.toInt() }
    private val shadow = Paint().apply { color = Color.BLACK; strokeWidth = line.toFloat() }
    private val grid = Paint().apply { color = Color.WHITE; strokeWidth = ceil(density) }

    fun draw(canvas: Canvas, crop: RectF, width: Int, height: Int, progress: Float, show: Boolean) {
        val x = crop.left.toInt() - line
        val y = crop.top.toInt() - line
        val w = crop.width().toInt() + 2 * line
        val h = crop.height().toInt() + 2 * line
        fun fill(left: Int, top: Int, right: Int, bottom: Int, paint: Paint) {
            canvas.drawRect(left.toFloat(), top.toFloat(), right.toFloat(), bottom.toFloat(), paint)
        }
        shade.alpha = if (show) 128 else 150
        fill(0, 0, width, y + line, shade)
        fill(0, y + line, x + line, y + h - line, shade)
        fill(x + w - line, y + line, width, y + h - line, shade)
        fill(0, y + h - line, width, height, shade)
        if (!show) return
        val inset = grip - line
        val right = x + w
        val bottom = y + h
        fill(x + inset, y + inset, right - inset, y + inset + line, frame)
        fill(x + inset, y + inset, x + inset + line, bottom - inset, frame)
        fill(x + inset, bottom - inset - line, right - inset, bottom - inset, frame)
        fill(right - inset - line, y + inset, right - inset, bottom - inset, frame)
        if (progress > 0) {
            val gridWidth = w - 2 * grip
            val gridHeight = h - 2 * grip
            shadow.alpha = (progress * 26).toInt()
            grid.alpha = (progress * 178).toInt()
            fun segment(a: Int, b: Int, c: Int, d: Int) {
                canvas.drawLine(a.toFloat(), b.toFloat(), c.toFloat(), d.toFloat(), shadow)
                canvas.drawLine(a.toFloat(), b.toFloat(), c.toFloat(), d.toFloat(), grid)
            }
            for (i in 1..2) {
                val column = x + grip + gridWidth / 3 * i
                val row = y + grip + gridHeight / 3 * i
                segment(column, y + grip, column, bottom - grip)
                segment(x + grip, row, right - grip, row)
            }
        }
        fill(x, y, x + length, y + grip, handles)
        fill(x, y, x + grip, y + length, handles)
        fill(right - length, y, right, y + grip, handles)
        fill(right - grip, y, right, y + length, handles)
        fill(x, bottom - grip, x + length, bottom, handles)
        fill(x, bottom - length, x + grip, bottom, handles)
        fill(right - length, bottom - grip, right, bottom, handles)
        fill(right - grip, bottom - length, right, bottom, handles)
    }
}
