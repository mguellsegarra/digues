package dev.ondori.digues.calls

import android.content.Context
import android.media.*
import android.os.Build
import kotlinx.coroutines.*

internal class CallAudio(context: Context, private val lostFocus: () -> Unit) {
    private val audio = requireNotNull(context.getSystemService(AudioManager::class.java))
    private var previous: Int? = null
    private var previousSpeaker: Boolean? = null
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
        .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
        .setOnAudioFocusChangeListener { change -> if (change == AudioManager.AUDIOFOCUS_LOSS) lostFocus() }
        .build()

    @Suppress("DEPRECATION")
    fun start(speaker: Boolean) {
        if (previous != null) return
        check(audio.requestAudioFocus(focus) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED)
        previous = audio.mode
        if (Build.VERSION.SDK_INT < 31) previousSpeaker = audio.isSpeakerphoneOn
        audio.mode = AudioManager.MODE_IN_COMMUNICATION
        route(speaker)
    }

    @Suppress("DEPRECATION")
    fun route(speaker: Boolean): Boolean {
        if (previous == null) return false
        if (Build.VERSION.SDK_INT >= 31) {
            if (speaker) {
                val device = audio.availableCommunicationDevices.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
                return device != null && audio.setCommunicationDevice(device)
            }
            audio.clearCommunicationDevice()
        } else audio.isSpeakerphoneOn = speaker
        return true
    }

    @Suppress("DEPRECATION")
    fun stop() {
        val mode = previous ?: return
        previous = null
        try {
            if (Build.VERSION.SDK_INT >= 31) audio.clearCommunicationDevice()
            else previousSpeaker?.let { audio.isSpeakerphoneOn = it }
        } finally {
            audio.mode = mode
            audio.abandonAudioFocusRequest(focus)
        }
    }

    suspend fun ringback(): Unit = withContext(Dispatchers.IO) {
        val tone = try { ToneGenerator(AudioManager.STREAM_VOICE_CALL, 42) } catch (_: RuntimeException) {
            return@withContext
        }
        try {
            tone.startTone(ToneGenerator.TONE_SUP_RINGTONE)
            awaitCancellation()
        } finally {
            tone.stopTone()
            tone.release()
        }
    }
}
