package dev.ondori.digues.media

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.util.LruCache
import dev.ondori.digues.domain.PeakMeter
import dev.ondori.digues.domain.Waveform
import java.nio.ByteOrder
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlin.math.abs
import kotlin.math.max

internal object AudioDecoding {
    private val waves = LruCache<ThumbnailKey, Waveform>(256)
    private val lock = Mutex()
    fun warm(file: MediaFile): Waveform? = waves[file.key(128)]
    fun clear() = waves.evictAll()

    suspend fun waveform(file: MediaFile): Waveform = withContext(Dispatchers.IO) {
        lock.withLock {
            warm(file)?.let { return@withLock it }
            var meter: PeakMeter? = null
            var durationMs = file.durationMs
            decode(file) { data, channels, hz, duration ->
                durationMs = max(durationMs, duration)
                val peaks = meter ?: PeakMeter((durationMs * hz / 1000).coerceAtLeast(1)).also { meter = it }
                var pos = 0
                while (pos + channels <= data.size) {
                    var value = 0f
                    repeat(channels) { value = max(value, abs(data[pos++].toInt()) / 32768f) }
                    peaks.sample(value)
                }
            }
            val waveform = requireNotNull(meter).finish(durationMs)
            waves.put(file.key(128), waveform)
            waveform
        }
    }

    suspend fun decode(file: MediaFile, consume: suspend (ShortArray, Int, Int, Long) -> Unit) = withContext(Dispatchers.IO) {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(file.path)
            val index = (0 until extractor.trackCount).first { i ->
                extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            }
            val format = extractor.getTrackFormat(index)
            val duration = if (format.containsKey(MediaFormat.KEY_DURATION)) format.getLong(MediaFormat.KEY_DURATION) / 1000 else file.durationMs
            extractor.selectTrack(index)
            val codec = MediaCodec.createDecoderByType(requireNotNull(format.getString(MediaFormat.KEY_MIME)))
            try {
                codec.configure(format, null, null, 0)
                codec.start()
                var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                var hz = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                var floating = false
                var finished = false
                var idle = 0
                val info = MediaCodec.BufferInfo()
                while (true) {
                    currentCoroutineContext().ensureActive()
                    if (!finished) {
                        val input = codec.dequeueInputBuffer(5000L)
                        if (input >= 0) {
                            val buffer = requireNotNull(codec.getInputBuffer(input))
                            val count = extractor.readSampleData(buffer, 0)
                            if (count < 0) {
                                codec.queueInputBuffer(input, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                finished = true
                            } else {
                                codec.queueInputBuffer(input, 0, count, extractor.sampleTime, 0)
                                extractor.advance()
                            }
                        }
                    }
                    val output = codec.dequeueOutputBuffer(info, 10_000L)
                    if (output == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val newFormat = codec.outputFormat
                        channels = newFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        hz = newFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        floating = newFormat.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                            newFormat.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                    }
                    if (output < 0) {
                        check(++idle < 600)
                        continue
                    }
                    idle = 0
                    try {
                        if (info.size > 0) {
                            require(channels in 1..32 && hz in 1..768_000)
                            val buffer = requireNotNull(codec.getOutputBuffer(output)).order(ByteOrder.LITTLE_ENDIAN)
                            buffer.position(info.offset)
                            buffer.limit(info.offset + info.size)
                            val samples = if (floating) ShortArray(info.size / 4) {
                                (buffer.float.coerceIn(-1f, 1f) * 32767).toInt().toShort()
                            } else ShortArray(info.size / 2).also { buffer.asShortBuffer().get(it) }
                            consume(samples, channels, hz, duration)
                        }
                    } finally { codec.releaseOutputBuffer(output, false) }
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            } finally { codec.release() }
        } finally { extractor.release() }
    }
}
