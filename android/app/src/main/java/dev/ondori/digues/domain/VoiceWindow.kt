// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.domain

import kotlin.math.*

internal enum class VoiceTarget { Start, End, Playback, Position }

internal class VoiceWindow(val clip: VoiceTrim, private val width: Int, val density: Float) {
    private fun dp(value: Int) = ceil(density * value)
    val handle = dp(10)
    val inset = handle + dp(4)
    val span = max(1f, width - inset - inset)
    val count = max(12, (span / dp(4)).toInt())
    val pitch = span / count
    val barWidth = min(dp(2), pitch * .5f)
    val start = clip.start.toFloat() / clip.duration
    val end = clip.end.toFloat() / clip.duration
    val left = inset + span * start - dp(4)
    val right = inset + span * end + dp(4)
    val center = (left + right) * .5f
    val startKnob = left - handle * .5f
    val endKnob = right + handle * .5f
    val fitsPlay = right - left >= dp(24) + dp(6)

    // A half-second cut can be shorter than the play chip. Keep both handles and the button reachable.
    private val before = left - handle
    private val after = width - right - handle
    val playCenter = when {
        fitsPlay -> center
        before >= after -> before * .5f
        else -> width - after * .5f
    }
    private val room = if (fitsPlay) right - left else max(before, after)
    fun fitsTime(textWidth: Float) = room - dp(8) >= dp(33) + textWidth

    fun hit(x: Float, y: Float, chipWidth: Float): VoiceTarget {
        if (abs(x - playCenter) <= min(chipWidth, room) * .5f && abs(y) <= dp(22) * .5f) return VoiceTarget.Playback
        val dl = abs(x - startKnob)
        val dr = abs(x - endKnob)
        if (min(dl, dr) < dp(22)) return if (dl <= dr) VoiceTarget.Start else VoiceTarget.End
        return VoiceTarget.Position
    }

    fun move(target: VoiceTarget, delta: Float): VoiceTrim {
        if (!delta.isFinite()) return clip
        val millis = ((delta / span).coerceIn(-1f, 1f) * clip.duration).roundToLong()
        return when (target) {
            VoiceTarget.Start -> clip.left(clip.start + millis)
            VoiceTarget.End -> clip.right(clip.end + millis)
            else -> clip
        }
    }

    fun position(x: Float): Float {
        if (!x.isFinite()) return 0f
        val ratio = (x - inset) / span
        return ((ratio - start) / max(end - start, .000001f)).coerceIn(0f, 1f)
    }

    fun levels(samples: List<Float>): FloatArray {
        val low = samples.minOrNull() ?: 0f
        val high = samples.maxOrNull() ?: 0f
        if (!low.isFinite() || !high.isFinite() || high <= low) return FloatArray(count)
        return FloatArray(count) { i ->
            val t = (i + .5f) / count
            val v = samples[min(samples.lastIndex, (t * samples.size).toInt())]
            ((v - low) / (high - low)).coerceIn(0f, 1f)
        }
    }
}
