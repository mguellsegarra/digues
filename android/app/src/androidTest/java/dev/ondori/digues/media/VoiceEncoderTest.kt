package dev.ondori.digues.media

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import dev.ondori.digues.domain.VoiceTrim
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import kotlin.math.*

class VoiceEncoderTest {
    @Test fun onlyTheSelectedSilentSamplesReachTheAacFile() = runBlocking {
        val root = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, "voice-check-" + UUID.randomUUID())
        check(root.mkdir())
        try {
            val hz = 48000
            val samples = ByteBuffer.allocate(4 * hz).order(ByteOrder.LITTLE_ENDIAN).apply {
                repeat(hz * 2) { frame ->
                    val amplitude = if (frame in 24000 until 72000) 0.0 else 0.75
                    putShort((sin(frame * 2.0 * PI * 440.0 / hz) * amplitude * 32767).toInt().toShort())
                }
            }
            val wav = File(root, "source.wav")
            wav.writeBytes(waveHeader(hz, samples.capacity()) + samples.array())
            val m4a = File(root, "note.m4a")
            encodeVoice(wav, m4a, VoiceTrim(2000, 500, 1500), hz)
            val file = requireNotNull(MediaCache.describe(99, m4a.path, "Voice"))
            var frames = 0L
            var maxPeak = 0
            AudioDecoding.decode(file) { data, channels, hzRead, _ ->
                assertEquals(1, channels)
                assertEquals(hz, hzRead)
                frames += data.size
                maxPeak = max(maxPeak, data.maxOf { abs(it.toInt()) })
            }
            assertTrue("Unexpected duration ${file.durationMs}", file.durationMs in 980..1050)
            assertTrue("Unexpected sample count $frames", frames in 47_000L..50_500L)
            assertTrue("Heard trimmed samples $maxPeak", maxPeak < 328)
            val original = requireNotNull(MediaCache.describe(99, wav.path, "Voice"))
            assertTrue(AudioDecoding.waveform(original).peaks.max() > .9f)
        } finally { root.deleteRecursively() }
        Unit
    }
}
