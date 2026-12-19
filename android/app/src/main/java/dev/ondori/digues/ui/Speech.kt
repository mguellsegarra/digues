package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import dev.ondori.digues.R
import android.os.Build
import android.view.textclassifier.TextClassificationManager
import android.view.textclassifier.TextLanguage
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.util.Locale
import java.io.File
import dev.ondori.digues.media.*

internal class MessageReader(private val store: AppStore, private val account: Long, val remote: Playback) {
    private var request: Job? = null
    private var serverFile: MediaFile? = null
    private var fromServer by mutableStateOf(false)
    val progress get() = if (fromServer) remote.progress else localProgress
    var current by mutableStateOf<ChatMessage?>(null)
        private set
    var playing by mutableStateOf(false)
        private set
    var speed by mutableFloatStateOf(1f)
        private set
    private var localProgress by mutableFloatStateOf(0f)
    private var engine: TextToSpeech? = null
    private var generation = 0L
    private var position = 0
    private var ready = false

    fun speak(message: ChatMessage) {
        stop()
        current = message
        playing = true
        val token = generation
        val options = store.options
        if (options.transcription == "server" && options.narrationOrigin != null &&
            options.narrationOrigin == SpeechServer.parse(options.transcriptionUrl)?.origin) {
            fromServer = true
            request = store.action {
                try {
                    val file = Transcription.narrate(store, account, message.text)
                    if (token != generation || account != store.accountId) {
                        withContext(Dispatchers.IO) { File(file.path).delete() }
                    } else {
                        serverFile = file
                        remote.open(file, playing, rate = speed)
                    }
                } finally {
                    if (serverFile == null && token == generation) stop()
                }
            }
            return
        }
        request = store.action {
            val language = withContext(Dispatchers.Default) { detectLanguage(message.text) }
            if (token != generation || account != store.accountId) return@action
            startReader(token, language)
        }
    }

    private suspend fun detectLanguage(text: String): Locale {
        val preferred = store.options.language
        val fallback = if (preferred.isEmpty()) Locale.getDefault() else Locale.forLanguageTag(preferred)
        if (Build.VERSION.SDK_INT < 29 || text.length < 6) return fallback
        return optional {
            val classifier = store.app.getSystemService(TextClassificationManager::class.java)?.textClassifier
            val detection = classifier?.detectLanguage(TextLanguage.Request.Builder(text.take(500)).build())
            if (detection == null || detection.localeHypothesisCount == 0) return@optional null
            val match = detection.getLocale(0)
            match.takeIf { detection.getConfidenceScore(it) >= .6f }?.toLocale()
        } ?: fallback
    }

    private fun startReader(token: Long, locale: Locale) {
        engine = TextToSpeech(store.app) { status ->
            store.scope.launch {
                if (token != generation || account != store.accountId) return@launch
                if (status != TextToSpeech.SUCCESS) fail() else {
                    ready = true
                    if ((engine?.isLanguageAvailable(locale) ?: -1) >= 0) engine?.language = locale
                    if (playing) resume()
                }
            }
        }
    }

    private fun resume() {
        val msg = current ?: return
        playing = true
        val tts = engine ?: return
        if (!ready) return
        val start = position
        val token = ++generation
        val text = msg.text
        var end = minOf(text.length, start + TextToSpeech.getMaxSpeechInputLength() - 1)
        if (end < text.length) {
            val space = text.lastIndexOf(' ', end)
            if (space > start) end = space + 1
            if (text[end - 1].isHighSurrogate()) end--
        }
        tts.setSpeechRate(speed)
        tts.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            private fun deliver(id: String?, apply: () -> Unit) {
                store.scope.launch { if (id == token.toString() && token == generation) apply() }
            }
            override fun onStart(id: String?) = deliver(id) { playing = true }
            override fun onRangeStart(id: String?, from: Int, to: Int, frame: Int) = deliver(id) {
                position = start + from
                localProgress = position.toFloat() / text.length
            }
            override fun onDone(id: String?) = deliver(id) {
                position = end
                if (end < text.length) resume() else stop()
            }
            @Suppress("OVERRIDE_DEPRECATION")
            override fun onError(id: String?) = deliver(id) { fail() }
        })
        if (tts.speak(text.substring(start, end), TextToSpeech.QUEUE_FLUSH, null, token.toString()) == TextToSpeech.ERROR) fail()
    }

    private fun fail() {
        stop()
        store.error = R.string.d_something_went_wrong
    }

    fun toggle() {
        if (fromServer) {
            playing = !playing
            remote.toggle()
            return
        }
        if (playing) {
            if (ready) generation++
            playing = false
            engine?.stop()
        } else resume()
    }

    fun faster() {
        speed = VoicePlaybackRate.next(speed)
        if (fromServer) remote.faster() else if (playing && ready) resume()
    }

    fun stop() {
        generation++
        request?.cancel()
        request = null
        remote.stop()
        fromServer = false
        serverFile?.let { store.scope.launch(Dispatchers.IO) { File(it.path).delete() } }
        serverFile = null
        current = null
        position = 0
        localProgress = 0f
        playing = false
        ready = false
        engine?.stop()
        engine?.shutdown()
        engine = null
    }
}

@Composable
internal fun rememberReader(): MessageReader {
    val store = LocalStore.current
    val account = LocalNav.current.accountId
    val remote = rememberPlayback()
    val reader = remember(account) { MessageReader(store, account, remote).also { remote.completed = it::stop } }
    DisposableEffect(reader) { onDispose { reader.stop() } }
    return reader
}

@Composable
internal fun ReadingBar(reader: MessageReader, reveal: (Long) -> Unit) {
    val message = reader.current ?: return
    PlaybackPanel(message, s(R.string.d_read_aloud), reader.playing, reader.speed, { reader.progress },
        reader::toggle, reader::faster, reader::stop) { reveal(message.id) }
}

internal fun speedLabel(speed: Float) = speed.toString().removeSuffix(".0") + "×"
