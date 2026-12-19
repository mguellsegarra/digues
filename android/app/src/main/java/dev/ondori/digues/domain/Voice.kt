package dev.ondori.digues.domain

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

internal data class Waveform(val peaks: List<Float>, val durationMs: Long)

internal class PeakMeter(private val frames: Long, private val bins: Int = 128) {
    private val peaks = FloatArray(bins)
    private var count = 0L
    init { require(frames > 0 && bins > 0) }

    fun sample(amplitude: Float) {
        val bin = ((count++ * bins) / frames).coerceIn(0, bins - 1L).toInt()
        if (amplitude.isFinite()) peaks[bin] = max(peaks[bin], abs(amplitude))
    }

    fun finish(durationMs: Long): Waveform {
        val scale = max(.001f, peaks.sorted()[(bins * .95f).toInt().coerceAtMost(bins - 1)])
        return Waveform(peaks.map { min(1f, it / scale) }, durationMs)
    }
}

internal data class VoiceTrim(val duration: Long, val start: Long = 0, val end: Long = duration) {
    init { require(duration > 0 && start in 0 until end && end <= duration) }
    private val minimum = min(500L, duration)
    fun left(value: Long) = copy(start = value.coerceIn(0, end - minimum))
    fun right(value: Long) = copy(end = value.coerceIn(start + minimum, duration))
    val changed get() = start != 0L || end != duration
}

internal enum class RecordingGesture {
    Cancel, Lock;
    companion object {
        fun action(x: Float, y: Float, vx: Float? = null, vy: Float? = null): RecordingGesture? {
            val left = max(0f, -x)
            val up = max(0f, -y)
            if (vx != null && vy != null) {
                val flickLeft = max(0f, -vx)
                val flickUp = max(0f, -vy)
                if (max(flickLeft, flickUp) > 400) return if (flickUp >= flickLeft) Lock else Cancel
                if (left > up && left > 100) return Cancel
                if (up >= left && up > 60) return Lock
            } else {
                if (left > 150 && left > up) return Cancel
                if (up >= left && up > 110) return Lock
            }
            return null
        }
    }
}
