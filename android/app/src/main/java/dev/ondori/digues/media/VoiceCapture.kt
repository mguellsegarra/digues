package dev.ondori.digues.media

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.media.*
import androidx.core.content.ContextCompat
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.domain.VoiceTrim
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import kotlin.math.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*

internal data class SoundLevel(val elapsed: Long, val peak: Float)

internal class VoiceCapture(private val context: Context, private val account: Long, dictation: Boolean) {
    private val hz = if (dictation) 16_000 else 48_000
    private val name = "voice-$account-${UUID.randomUUID()}"
    private val directory get() = context.cacheDir
    val wav get() = File(directory, "$name.wav")
    val encoded get() = File(directory, "$name.m4a")

    fun record(): Flow<SoundLevel> = flow {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED)
            throw UserError(R.string.d_allow_microphone_access_in_settings_to_record_a_voice_message)
        val format = AudioFormat.Builder().setSampleRate(hz).setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .setChannelMask(AudioFormat.CHANNEL_IN_MONO).build()
        val block = hz * 32 / 1000
        val minimum = AudioRecord.getMinBufferSize(hz, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val recorder = AudioRecord.Builder().setAudioSource(MediaRecorder.AudioSource.VOICE_RECOGNITION)
            .setAudioFormat(format).setBufferSizeInBytes(max(minimum, block * 12)).build()
        try {
            check(recorder.state == AudioRecord.STATE_INITIALIZED)
            RandomAccessFile(wav, "rw").use { output ->
                if (output.length() < 44) output.setLength(44)
                output.seek(output.length())
                val data = ShortArray(block)
                val bytes = ByteBuffer.allocate(block * 2).order(ByteOrder.LITTLE_ENDIAN)
                recorder.startRecording()
                check(recorder.recordingState == AudioRecord.RECORDSTATE_RECORDING)
                try {
                    while (currentCoroutineContext().isActive) {
                        val read = recorder.read(data, 0, block)
                        check(read > 0)
                        bytes.clear()
                        bytes.asShortBuffer().put(data, 0, read)
                        output.write(bytes.array(), 0, read * 2)
                        var amplitude = 0
                        for (i in 0 until read) amplitude = max(amplitude, abs(data[i].toInt()))
                        val frames = (output.filePointer - 44L) / 2L
                        check(frames < 0x7ffffff0L)
                        emit(SoundLevel(frames * 1000L / hz, (amplitude / 16384f).coerceIn(0f, 1f)))
                    }
                } finally {
                    recorder.stop()
                    val dataSize = (output.length() - 44).toInt()
                    output.seek(0)
                    output.write(waveHeader(hz, dataSize))
                }
            }
        } finally { recorder.release() }
    }.flowOn(Dispatchers.IO).conflate()

    suspend fun preview(): MediaFile = requireNotNull(MediaCache.describe(account, wav.path, "Voice"))

    suspend fun export(trim: VoiceTrim): File = withContext(Dispatchers.IO) {
        encodeVoice(wav, encoded, trim, hz)
        encoded
    }

    suspend fun discard() = withContext(NonCancellable + Dispatchers.IO) {
        wav.delete()
        encoded.delete()
    }
}

internal fun waveHeader(hz: Int, bytes: Int) = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
    put("RIFF".toByteArray())
    putInt(36 + bytes)
    put("WAVEfmt ".toByteArray())
    putInt(16)
    putShort(1)
    putShort(1)
    putInt(hz)
    putInt(hz * 2)
    putShort(2)
    putShort(16)
    put("data".toByteArray())
    putInt(bytes)
}.array()

/** Start the encoder at the selected PCM frame. Unselected samples never enter the outgoing bitstream. */
internal suspend fun encodeVoice(wav: File, output: File, trim: VoiceTrim, hz: Int) = withContext(Dispatchers.IO) {
    val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
    try {
        val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, hz, 1).apply {
            setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            setInteger(MediaFormat.KEY_BIT_RATE, 48_000)
        }
        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        codec.start()
        val muxer = MediaMuxer(output.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        try {
            var track = -1
            var finished = false
            val info = MediaCodec.BufferInfo()
            var fed = 0L
            val available = (wav.length() - 44) / 2
            val first = trim.start * hz / 1000
            val count = minOf(trim.end * hz / 1000, available) - first
            require(count > 0)
            RandomAccessFile(wav, "r").use { file ->
                file.seek(44 + first * 2)
                var idle = 0
                val scratch = ByteArray(16_384)
                while (true) {
                    ensureActive()
                    if (!finished) {
                        val index = codec.dequeueInputBuffer(5_000)
                        if (index >= 0) {
                            val buffer = requireNotNull(codec.getInputBuffer(index))
                            val n = minOf(scratch.size.toLong(), buffer.remaining().toLong(), (count - fed) * 2).toInt() and -2
                            if (n > 0) {
                                file.readFully(scratch, 0, n)
                                buffer.put(scratch, 0, n)
                            }
                            finished = n == 0
                            codec.queueInputBuffer(index, 0, n, fed * 1_000_000L / hz,
                                if (finished) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
                            fed += n / 2
                        }
                    }
                    val index = codec.dequeueOutputBuffer(info, 10_000)
                    if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        track = muxer.addTrack(codec.outputFormat)
                        muxer.start()
                    } else if (index >= 0) {
                        idle = 0
                        try {
                            if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                                check(track >= 0)
                                muxer.writeSampleData(track, requireNotNull(codec.getOutputBuffer(index)), info)
                            }
                        } finally { codec.releaseOutputBuffer(index, false) }
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                    } else check(++idle < 600)
                }
                muxer.stop()
            }
        } finally { muxer.release() }
    } finally { codec.release() }
}
