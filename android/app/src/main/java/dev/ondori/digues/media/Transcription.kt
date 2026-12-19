package dev.ondori.digues.media

import android.content.Intent
import android.media.AudioFormat
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.annotation.RequiresApi
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.domain.*
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.*
import kotlinx.serialization.json.*
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.asRequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import kotlin.coroutines.resumeWithException

internal object Transcription {
    private val http = OkHttpClient.Builder().callTimeout(90, TimeUnit.SECONDS)
        .readTimeout(75, TimeUnit.SECONDS).followRedirects(false).followSslRedirects(false).build()

    fun deviceAvailable(store: AppStore) = Build.VERSION.SDK_INT >= 33 &&
        SpeechRecognizer.isOnDeviceRecognitionAvailable(store.app)

    fun available(store: AppStore) = if (store.options.transcription == "server")
        SpeechServer.parse(store.options.transcriptionUrl) != null else store.deviceSpeech

    suspend fun transcribe(store: AppStore, audio: MediaFile, dictation: Boolean = false): String {
        val options = store.options
        require(store.accountId == audio.account)
        val text = if (options.transcription == "server") {
            val file = File(audio.path)
            val extension = file.extension.lowercase().takeIf { it.matches(Regex("[a-z0-9]{1,10}")) } ?: "bin"
            val mime = when (extension) {
                "wav" -> "audio/wav"
                "m4a", "mp4" -> "audio/mp4"
                "ogg", "oga", "opus" -> "audio/ogg"
                "mp3" -> "audio/mpeg"
                "webm" -> "audio/webm"
                "flac" -> "audio/flac"
                else -> "application/octet-stream"
            }
            val body = multipart(options, file.asRequestBody(mime.toMediaType()), "voice.$extension")
            val raw = send(store, options, body, false, audio.account).decodeToString().trim()
            if (raw.startsWith('{')) Json.parseToJsonElement(raw).jsonObject["text"]?.jsonPrimitive?.contentOrNull.orEmpty() else raw
        } else {
            if (Build.VERSION.SDK_INT < 33 || !available(store)) throw UserError(R.string.d_transcription_isn_t_available_for_your_language)
            onDevice(store, audio, options.transcriptionLanguage)
        }
        if (text.isBlank()) throw UserError(R.string.d_no_speech_detected)
        return DictationFormatter.format(text.trim(), dictation && options.dictationCasual, options.transcriptionLanguage)
    }

    private fun multipart(options: UserOptions, body: RequestBody, filename: String) = MultipartBody.Builder()
        .setType(MultipartBody.FORM)
        .addFormDataPart("model", options.transcriptionModel.trim().ifBlank { "whisper-large-v3-turbo" })
        .apply {
            val lang = options.transcriptionLanguage.substringBefore('-').trim()
            if (lang.isNotBlank()) addFormDataPart("language", lang)
        }
        .addFormDataPart("response_format", "json")
        .addFormDataPart("file", filename, body)
        .build()

    suspend fun test(store: AppStore, options: UserOptions) {
        val sample = ByteBuffer.allocate(8044).put(waveHeader(16_000, 8000))
        send(store, options, multipart(options, sample.array().toRequestBody("audio/wav".toMediaType()), "test.wav"), false)
    }

    suspend fun narrate(store: AppStore, account: Long, text: String): MediaFile {
        val options = store.options
        require(account == store.accountId && options.transcription == "server")
        val body = buildJsonObject {
            put("input", text)
            put("model", "tts-1")
            put("voice", "auto")
            put("response_format", "mp3")
            put("speed", 1.0)
        }.toString().toRequestBody("application/json".toMediaType())
        val data = send(store, options, body, true, account)
        if (data.isEmpty()) throw UserError(R.string.d_the_server_returned_no_audio)
        var temporary: File? = null
        try {
            val audio = withContext(Dispatchers.IO) {
                val file = File.createTempFile("narrate-$account-", ".mp3", store.app.cacheDir)
                temporary = file
                file.writeBytes(data)
                requireNotNull(MediaCache.describe(account, file.path, "Audio"))
            }
            checkRequest(store, options, account, speech = true)
            return audio
        } catch (e: Exception) {
            // Cancellation can arrive while the result is being dispatched back to the reader.
            withContext(NonCancellable + Dispatchers.IO) { temporary?.delete() }
            throw e
        }
    }

    private fun checkRequest(store: AppStore, options: UserOptions, account: Long?, speech: Boolean) {
        val current = store.options
        if (account != store.accountId || current.transcription != "server" ||
            current.transcriptionUrl != options.transcriptionUrl ||
            current.transcriptionLanguage != options.transcriptionLanguage ||
            current.transcriptionModel != options.transcriptionModel ||
            speech && current.narrationOrigin != options.narrationOrigin)
            throw CancellationException("Speech settings changed")
        if (current.offline) throw UserError(R.string.d_offline_mode)
    }

    private suspend fun send(store: AppStore, options: UserOptions, body: RequestBody, speech: Boolean,
                             account: Long? = store.accountId): ByteArray {
        if (store.options.offline) throw UserError(R.string.d_offline_mode)
        val server = SpeechServer.parse(options.transcriptionUrl)
            ?: throw UserError(R.string.d_enter_a_valid_transcription_server_url_in_settings)
        if (speech) require(options.narrationOrigin == server.origin)
        val secret = store.secrets.get(server.key)
        checkRequest(store, options, account, speech)
        val request = Request.Builder().url(server.endpoint(speech)).post(body).apply {
            if (!secret.isNullOrBlank()) header("Authorization", "Bearer $secret")
        }.build()
        val result = suspendCancellableCoroutine<ByteArray> { continuation ->
            val call = http.newCall(request)
            continuation.invokeOnCancellation { call.cancel() }
            call.enqueue(object : Callback {
                override fun onFailure(call: Call, e: IOException) = continuation.resumeWithException(e)
                override fun onResponse(call: Call, response: Response) {
                    val result = runCatching {
                        response.use {
                            if (it.code == 401 || it.code == 403)
                                throw UserError(R.string.d_the_transcription_server_rejected_your_api_key)
                            if (!it.isSuccessful) throw UserError(if (speech) R.string.d_speech_server_returned_http_count
                                else R.string.d_transcription_server_returned_http_count, it.code)
                            val source = requireNotNull(it.body).source()
                            val limit = if (speech) 24L shl 20 else 1L shl 20
                            if (source.request(limit + 1)) throw IOException("Response too large")
                            source.readByteArray()
                        }
                    }
                    continuation.resumeWith(result)
                }
            })
        }
        checkRequest(store, options, account, speech)
        return result
    }

    @RequiresApi(33)
    private suspend fun onDevice(store: AppStore, file: MediaFile, language: String): String {
        val pcm = withContext(Dispatchers.IO) { File.createTempFile("recognizer-", ".pcm", store.app.cacheDir) }
        try {
            withContext(Dispatchers.IO) {
                var accumulated = 0L
                var bytes = 0L
                pcm.outputStream().buffered().use { output ->
                    AudioDecoding.decode(file) { samples, channels, hz, _ ->
                        var i = 0
                        while (i + channels <= samples.size) {
                            var value = 0
                            repeat(channels) { value += samples[i++].toInt() }
                            value /= channels
                            accumulated += 16000
                            while (accumulated >= hz) {
                                output.write(value and 255)
                                output.write(value shr 8 and 255)
                                accumulated -= hz
                                bytes += 2
                                require(bytes <= 96L shl 20)
                            }
                        }
                    }
                }
            }
            val descriptor = withContext(Dispatchers.IO) { ParcelFileDescriptor.open(pcm, ParcelFileDescriptor.MODE_READ_ONLY) }
            descriptor.use {
                return withContext(Dispatchers.Main.immediate) {
                    val result = CompletableDeferred<String>()
                    val recognizer = SpeechRecognizer.createOnDeviceSpeechRecognizer(store.app)
                    try {
                        val input = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                            .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, descriptor)
                            .putExtra(RecognizerIntent.EXTRA_SEGMENTED_SESSION, RecognizerIntent.EXTRA_AUDIO_SOURCE)
                            .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
                            .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                            .putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, 16000)
                            .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                        if (language.isNotBlank()) input.putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
                        recognizer.setRecognitionListener(object : RecognitionListener {
                            private val segments = mutableListOf<String>()
                            private fun best(results: Bundle?) = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                                ?.firstOrNull { it.isNotBlank() }?.trim()

                            override fun onSegmentResults(segmentResults: Bundle) {
                                best(segmentResults)?.let(segments::add)
                            }

                            override fun onEndOfSegmentedSession() {
                                result.complete(segments.joinToString(" "))
                            }

                            override fun onResults(results: Bundle?) {
                                result.complete(best(results) ?: segments.joinToString(" "))
                            }
                            override fun onError(error: Int) {
                                val message = when (error) {
                                    SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> R.string.d_no_speech_detected
                                    SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> R.string.d_allow_speech_recognition_for_digues_in_settings_to_transcribe_voice_me_240b2677
                                    else -> R.string.d_transcription_isn_t_available_for_your_language
                                }
                                result.completeExceptionally(UserError(message))
                            }
                            override fun onReadyForSpeech(params: Bundle?) = Unit
                            override fun onBeginningOfSpeech() = Unit
                            override fun onRmsChanged(rmsdB: Float) = Unit
                            override fun onBufferReceived(buffer: ByteArray?) = Unit
                            override fun onEndOfSpeech() = Unit
                            override fun onPartialResults(partialResults: Bundle?) = Unit
                            override fun onEvent(eventType: Int, params: Bundle?) = Unit
                        })
                        recognizer.startListening(input)
                        withTimeoutOrNull(120_000L) { result.await() } ?: throw UserError(R.string.d_no_speech_detected)
                    } finally {
                        recognizer.destroy()
                    }
                }
            }
        } finally { withContext(NonCancellable + Dispatchers.IO) { pcm.delete() } }
    }
}
