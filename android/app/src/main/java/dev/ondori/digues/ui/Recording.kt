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
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import dev.ondori.digues.media.*
import kotlin.math.*

internal enum class RecordingPhase { Idle, Arming, Holding, Locked, Preparing, Preview, Sending, Transcribing }

internal class Recording(private val c: ChatController, private val audio: AudioQueue, val player: Playback,
                         private val scope: CoroutineScope) {
    var phase by mutableStateOf(RecordingPhase.Idle)
        private set
    var duration by mutableLongStateOf(0)
        private set
    var levels by mutableStateOf(emptyList<Float>())
        private set
    var file by mutableStateOf<MediaFile?>(null)
        private set
    var selection by mutableStateOf<VoiceTrim?>(null)
        private set
    var slide by mutableStateOf(Offset.Zero)
        private set
    var dictating by mutableStateOf(false)
        private set
    private var lockWhenReady = false
    private var session: VoiceCapture? = null
    private var recorder: Job? = null
    private var work: Job? = null
    private var abandoned = false

    val active get() = phase != RecordingPhase.Idle
    val isLocked get() = phase == RecordingPhase.Locked || phase == RecordingPhase.Arming && lockWhenReady
    val busy get() = phase == RecordingPhase.Preparing || phase == RecordingPhase.Sending
    val canDictate get() = c.store.options.dictationEnabled && c.canTranscribe
    val dictationMode get() = canDictate && c.store.options.dictationMode

    private val available get() = !active && !c.sending && !c.store.inCall && c.account == c.store.accountId &&
        c.editing == null && c.input.text.isBlank() && c.attachments.isEmpty()

    fun switchMode(toDictation: Boolean): Boolean {
        if (!available || !canDictate) return false
        c.store.update { it.copy(dictationMode = toDictation) }
        return true
    }

    fun start(locked: Boolean = false) {
        if (!available) return
        dictating = dictationMode
        val input = VoiceCapture(c.store.app, c.account, dictating)
        session = input
        lockWhenReady = locked
        abandoned = false
        playInput(input, delayStart = !locked)
    }

    private fun playInput(input: VoiceCapture, delayStart: Boolean) {
        phase = RecordingPhase.Arming
        recorder = scope.launch {
            if (delayStart) delay(190)
            audio.beginCapture()
            try {
                input.record().collect { tick ->
                    if (input !== session) return@collect
                    if (phase == RecordingPhase.Arming) phase = if (lockWhenReady) RecordingPhase.Locked else RecordingPhase.Holding
                    duration = tick.elapsed
                    levels = levels.takeLast(95) + tick.peak
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (session === input) {
                    c.store.error = e.userMessage(R.string.d_couldn_t_start_the_microphone_try_recording_again)
                    discard()
                }
            }
        }
    }

    fun move(distance: Offset): Boolean {
        if (isLocked || phase != RecordingPhase.Holding && phase != RecordingPhase.Arming) return false
        slide = distance
        return applyGesture(RecordingGesture.action(distance.x, distance.y))
    }

    private fun applyGesture(action: RecordingGesture?): Boolean {
        when (action) {
            RecordingGesture.Cancel -> discard()
            RecordingGesture.Lock -> {
                lockWhenReady = true
                slide = Offset.Zero
                if (phase == RecordingPhase.Holding) phase = RecordingPhase.Locked
            }
            null -> return false
        }
        return true
    }

    fun release(velocity: Offset) {
        if (isLocked || phase != RecordingPhase.Holding && phase != RecordingPhase.Arming) return
        if (applyGesture(RecordingGesture.action(slide.x, slide.y, velocity.x, velocity.y))) return
        if (phase == RecordingPhase.Arming) {
            discard()
            switchMode(!dictationMode)
        } else finish(true)
    }

    fun interrupt() {
        when (phase) {
            RecordingPhase.Arming -> discard()
            RecordingPhase.Holding, RecordingPhase.Locked -> finish(false)
            RecordingPhase.Preview -> player.pause()
            else -> Unit
        }
    }

    fun finish(send: Boolean) {
        if (phase != RecordingPhase.Locked && phase != RecordingPhase.Holding) return
        val input = session ?: return
        val activeJob = recorder
        phase = RecordingPhase.Preparing
        c.capturingAudio = false
        slide = Offset.Zero
        work = scope.launch {
            activeJob?.cancelAndJoin()
            ensureActive()
            if (duration < if (dictating) 250L else 500L) {
                discard()
                return@launch
            }
            try {
                val value = input.preview()
                file = value
                duration = value.durationMs.takeIf { it > 0 } ?: duration
                selection = VoiceTrim(duration)
                phase = RecordingPhase.Preview
                if (dictating) {
                    if (send) dictate()
                } else if (send) send()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                c.store.error = e.userMessage(R.string.d_couldn_t_play_this_voice_message)
                discard()
            }
        }
    }

    private fun dictate() {
        val audio = file ?: return
        phase = RecordingPhase.Transcribing
        work = scope.launch {
            try {
                val text = Transcription.transcribe(c.store, audio, true)
                ensureActive()
                if (c.store.accountId == c.account) {
                    val previous = c.input
                    val range = previous.selection
                    val prefix = if (range.min > 0 && !previous.text[range.min - 1].isWhitespace()) " " else ""
                    val value = previous.text.replaceRange(range.min, range.max, prefix + text)
                    c.change(TextFieldValue(value, TextRange(range.min + prefix.length + text.length)))
                }
                discard()
            } catch (e: CancellationException) {
                if (isActive) phase = RecordingPhase.Preview
                throw e
            } catch (e: Exception) {
                phase = RecordingPhase.Preview
                c.store.alert = e.errorText()
            }
        }
    }

    fun trim(value: VoiceTrim) {
        if (phase != RecordingPhase.Preview || value.duration != selection?.duration || value == selection) return
        player.stop()
        selection = value
    }

    fun preview(fraction: Float? = null) {
        if (phase != RecordingPhase.Preview || !c.canPlay || c.account != c.store.accountId) return
        val source = file ?: return
        val clip = selection ?: return
        if (player.file != source) player.open(source, autoplay = fraction == null, from = clip.start, to = clip.end)
        else if (fraction == null) player.toggle()
        if (fraction != null) player.seek(fraction)
    }

    fun resume() {
        val input = session ?: return
        if (phase != RecordingPhase.Preview || c.store.inCall || selection?.changed == true) return
        player.stop()
        file = null
        selection = null
        lockWhenReady = true
        playInput(input, false)
    }

    fun send() {
        if (phase != RecordingPhase.Preview) return
        if (dictating) return dictate()
        val clip = selection ?: return
        val input = session ?: return
        phase = RecordingPhase.Sending
        player.stop()
        work = c.store.action(R.string.d_couldn_t_send_the_recording_tap_send_to_retry) {
            var sent = false
            try {
                val output = input.export(clip)
                if (!abandoned) {
                    c.sendVoice(output.path)
                    sent = true
                }
            } finally {
                phase = RecordingPhase.Preview
                if (sent || abandoned) clear()
            }
        }
    }

    fun discard() {
        if (phase == RecordingPhase.Sending) {
            abandoned = true
            return
        }
        work?.cancel()
        clear()
    }

    private fun clear() {
        c.capturingAudio = false
        player.stop()
        val old = session
        val job = recorder
        recorder = null
        session = null
        job?.cancel()
        if (old != null) c.store.scope.launch {
            job?.join()
            old.discard()
        }
        duration = 0
        levels = emptyList()
        selection = null
        file = null
        lockWhenReady = false
        slide = Offset.Zero
        phase = RecordingPhase.Idle
    }
}
