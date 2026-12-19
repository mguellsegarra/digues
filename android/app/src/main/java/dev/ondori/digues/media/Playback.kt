package dev.ondori.digues.media

import android.net.Uri
import android.view.TextureView
import androidx.compose.runtime.*
import androidx.media3.common.*
import androidx.media3.exoplayer.ExoPlayer
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.domain.VoicePlaybackRate
import java.io.File

internal class Playback(private val store: AppStore, private val onEnd: () -> Unit) {
    var completed: () -> Unit = onEnd
    var file by mutableStateOf<MediaFile?>(null)
        private set
    var playing by mutableStateOf(false)
        private set
    var speed by mutableFloatStateOf(1f)
        private set
    var position by mutableLongStateOf(0)
        private set
    var duration by mutableLongStateOf(0)
        private set
    var failed by mutableStateOf<MediaFile?>(null)
        private set
    var firstFrame by mutableStateOf(false)
        private set
    private var player: ExoPlayer? = null
    private var texture: TextureView? = null
    private var resumeAfterScrub = false
    private var scrubStart: Long? = null
    val progress get() = (position.toFloat() / duration.coerceAtLeast(1)).coerceIn(0f, 1f)

    fun open(value: MediaFile, autoplay: Boolean = true, from: Long = 0, to: Long = Long.MAX_VALUE,
             rate: Float = speed) {
        if (value.account != store.accountId) return
        val engine = player ?: ExoPlayer.Builder(store.app).build().also { p ->
            p.setAudioAttributes(AudioAttributes.DEFAULT, true)
            p.setHandleAudioBecomingNoisy(true)
            p.addListener(object : Player.Listener {
                override fun onIsPlayingChanged(isPlaying: Boolean) { if (p === player) playing = isPlaying }
                override fun onRenderedFirstFrame() { if (p === player) firstFrame = true }
                override fun onPlaybackStateChanged(state: Int) {
                    if (p !== player) return
                    tick()
                    if (state == Player.STATE_ENDED) completed()
                }
                override fun onPlayerError(error: PlaybackException) {
                    if (p !== player) return
                    val current = file ?: return
                    stop()
                    failed = current
                    if (!current.video) store.error = if (current.type == "Audio") R.string.android_audio_unavailable
                        else R.string.d_couldn_t_play_this_voice_message
                }
            })
            player = p
        }
        scrubStart = null
        resumeAfterScrub = false
        firstFrame = false
        failed = null
        file = value
        position = 0
        duration = (minOf(value.durationMs, to) - from).coerceAtLeast(0)
        val media = MediaItem.Builder().setUri(Uri.fromFile(File(value.path))).apply {
            if (from != 0L || to < Long.MAX_VALUE) {
                val clip = MediaItem.ClippingConfiguration.Builder().setStartPositionMs(from)
                if (to < Long.MAX_VALUE) clip.setEndPositionMs(to)
                setClippingConfiguration(clip.build())
            }
        }.build()
        if (value.video) engine.setVideoTextureView(texture)
        engine.setMediaItem(media)
        speed = VoicePlaybackRate.valid(rate)
        engine.setPlaybackSpeed(speed)
        engine.prepare()
        engine.playWhenReady = autoplay
    }

    fun attach(view: TextureView) {
        texture = view
        player?.setVideoTextureView(view)
    }

    fun detach(view: TextureView) {
        if (texture === view) {
            texture = null
            player?.clearVideoTextureView(view)
        }
    }

    fun tick() {
        val p = player ?: return
        if (scrubStart == null) position = p.currentPosition.coerceAtLeast(0)
        if (p.duration > 0) duration = p.duration
    }

    fun toggle() {
        val p = player ?: return
        if (scrubStart != null) return
        if (p.isPlaying) pause() else {
            if (p.playbackState == Player.STATE_ENDED) p.seekTo(0)
            p.play()
        }
    }

    fun pause() {
        resumeAfterScrub = false
        player?.pause()
    }

    fun beginScrub() {
        if (scrubStart != null) return
        val p = player ?: return
        tick()
        scrubStart = position
        resumeAfterScrub = p.isPlaying
        p.pause()
    }

    fun endScrub(cancelled: Boolean) {
        val old = scrubStart ?: return
        scrubStart = null
        if (cancelled) seekTo(old)
        if (resumeAfterScrub) player?.play()
        resumeAfterScrub = false
    }

    fun seek(fraction: Float) {
        if (fraction.isFinite()) seekTo((fraction.coerceIn(0f, 1f) * duration).toLong())
    }

    fun seekTo(millis: Long) {
        position = millis.coerceIn(0, duration)
        player?.seekTo(position)
    }

    fun faster() {
        speed = VoicePlaybackRate.next(speed)
        player?.setPlaybackSpeed(speed)
    }

    fun stop() {
        failed = null
        file = null
        scrubStart = null
        resumeAfterScrub = false
        duration = 0
        playing = false
        position = 0
        firstFrame = false
        val previous = player
        player = null
        previous?.release()
    }
}
