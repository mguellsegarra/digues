// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.graphics.CornerPathEffect
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.*
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*
import dev.ondori.digues.R
import dev.ondori.digues.domain.*
import dev.ondori.digues.media.AudioDecoding
import dev.ondori.digues.optional
import kotlin.math.*

private fun time(ms: Long) = DisplayTime.duration(ms / 1000) + "." + (ms / 100) % 10

private fun Modifier.adjustableTime(
    label: String, from: Long, to: Long, step: Long, value: () -> Long, set: (Long) -> Unit
) = semantics {
    val now = value().coerceIn(from, to)
    contentDescription = label
    stateDescription = time(now)
    val intervals = ((to - from) / step).coerceIn(1, Int.MAX_VALUE.toLong())
    progressBarRangeInfo = ProgressBarRangeInfo(now.toFloat(), from.toFloat()..to.toFloat(), intervals.toInt() - 1)
    if (to > from) setProgress { requested ->
        if (!requested.isFinite()) return@setProgress false
        val next = requested.roundToLong().coerceIn(from, to)
        if (next == now) return@setProgress false
        set(next)
        true
    }
}

@Composable
internal fun TrimPreview(recording: Recording, modifier: Modifier) {
    val file = recording.file ?: return
    val clip = recording.selection ?: return
    val wave by produceState(AudioDecoding.warm(file), file) {
        if (value == null) value = optional { AudioDecoding.waveform(file) }
    }
    val peaks = wave?.peaks ?: recording.levels
    val store = LocalStore.current
    val motion = !store.power.reduceMotion && store.foreground
    val tint = accent.toArgb()
    val night = dark
    val density = LocalDensity.current.density
    val haptic = LocalHapticFeedback.current
    val player = recording.player
    val playing = player.playing
    val positionLabel = s(R.string.d_voice_message_position)
    val playLabel = s(if (playing) R.string.d_pause_voice_message else R.string.d_play_voice_message)
    val startLabel = s(R.string.d_trim_start)
    val endLabel = s(R.string.d_trim_end)
    var target by remember(file) { mutableStateOf<VoiceTarget?>(null) }
    val pressed = target == VoiceTarget.Playback || target == VoiceTarget.Position
    val handlePress = animateFloatAsState(if (target != null && !pressed) 1f else 0f,
        if (motion) tween(200, easing = EaseOut) else snap(), label = "handle")
    val press = animateFloatAsState(if (pressed) 1f else 0f,
        if (motion) tween(220, easing = EaseOut) else snap(), label = "play press")
    val played = animateFloatAsState(if (player.file == file) 1f else 0f,
        if (motion) tween(260, easing = EaseOut) else snap(), label = "played")
    val duration = clip.end - clip.start
    val seconds by remember(player, clip) {
        derivedStateOf {
            if (player.playing || player.position in 31 until duration - 60) player.position / 1000
            else max(1L, (duration + 500) / 1000)
        }
    }
    val text = remember(seconds) { DisplayTime.duration(seconds) }
    val chip = remember(density) { VoicePill(density) }
    val textWidth = remember(chip, text) { chip.widthOf(text) }
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        BoxWithConstraints(modifier.height(48.dp)) {
            val width = constraints.maxWidth
            val window = remember(clip, density, width) { VoiceWindow(clip, width, density) }
            val track = remember(file, density, tint, night, width, motion) { VoiceTrack(window, tint, night, motion) }
            val levels = remember(peaks, width, density) { window.levels(peaks) }
            val full = animateFloatAsState(if (window.fitsTime(textWidth)) 1f else 0f,
                if (motion) tween(260, easing = EaseOut) else snap(), label = "duration")
            val pause = animateFloatAsState(if (playing) 1f else 0f,
                if (motion) tween(260, easing = LinearEasing) else snap(), label = "pause")
            val current by rememberUpdatedState(window)
            val lastWidth by rememberUpdatedState(textWidth)
            val clock = remember(track) { mutableLongStateOf(0L) }
            LaunchedEffect(track, clip) {
                if (!motion) return@LaunchedEffect
                val start = withFrameMillis { it }
                do {
                    val now = withFrameMillis { it }
                    clock.longValue = now
                } while (now - start < 340L)
                if (clip.changed) while (true) withInfiniteAnimationFrameMillis { clock.longValue = it }
            }
            val paintClock = remember(track) { longArrayOf(0L) }
            val area = Modifier.matchParentSize().pointerInput(file, density, width, haptic) {
                awaitEachGesture {
                    val down = awaitFirstDown()
                    val original = current
                    val hit = original.hit(down.position.x, down.position.y - size.height * .5f,
                        chip.width(lastWidth, full.value))
                    val trim = hit == VoiceTarget.Start || hit == VoiceTarget.End
                    val wasPlaying = player.playing
                    var scrubbing = false
                    var complete = false
                    down.consume()
                    target = hit
                    if (trim) {
                        player.pause()
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                    }
                    try {
                        complete = drag(down.id) { change ->
                            change.consume()
                            val distance = change.position.x - down.position.x
                            if (trim) recording.trim(original.move(hit, distance))
                            else if (scrubbing || abs(distance) > viewConfiguration.touchSlop) {
                                if (!scrubbing) {
                                    player.pause()
                                    scrubbing = true
                                }
                                recording.preview(original.position(change.position.x))
                            }
                        }
                    } finally {
                        target = null
                        if (!complete && trim) recording.trim(original.clip)
                        if (complete && !trim && !scrubbing) recording.preview()
                        else if (complete && wasPlaying && (trim || scrubbing)) recording.preview()
                    }
                }
            }
            Canvas(area) {
                val now = clock.longValue
                val dt = if (paintClock[0] == 0L) 16f else (now - paintClock[0]).toFloat()
                paintClock[0] = now
                track.draw(drawContext.canvas.nativeCanvas, window, size.height, levels, player.progress,
                    played.value, target, handlePress.value, dt)
                chip.draw(drawContext.canvas.nativeCanvas, window.playCenter, center.y, text, textWidth,
                    full.value, press.value, track.handleColor, pause.value)
            }
            Spacer(Modifier.matchParentSize().adjustableTime(positionLabel, 0, duration, 1_000, { player.position }) {
                recording.preview(it.toFloat() / duration)
            })
            Spacer(Modifier.align(Alignment.CenterStart).offset { IntOffset((window.playCenter - 48.dp.roundToPx() / 2f).roundToInt(), 0) }
                .size(48.dp).semantics {
                    contentDescription = playLabel
                    role = Role.Button
                    onClick { recording.preview(); true }
                })
            val minimum = min(500L, clip.duration)
            val handle = Modifier.align(Alignment.CenterStart).size(36.dp, 44.dp)
            Spacer(handle.offset { IntOffset((window.startKnob - 36.dp.roundToPx() / 2f).roundToInt(), 0) }
                .adjustableTime(startLabel, 0, clip.end - minimum, 100, { clip.start }) { recording.trim(clip.left(it)) })
            Spacer(handle.offset { IntOffset((window.endKnob - 36.dp.roundToPx() / 2f).roundToInt(), 0) }
                .adjustableTime(endLabel, clip.start + minimum, clip.duration, 100, { clip.end }) { recording.trim(clip.right(it)) })
        }
    }
}

internal class VoicePill(private val density: Float) {
    private fun dp(value: Float) = ceil(value * density)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textSize = dp(14f)
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        color = android.graphics.Color.WHITE
    }
    private val glyph = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = android.graphics.Color.WHITE
        pathEffect = CornerPathEffect(1.6f * density)
    }
    private val symbol = Path().apply {
        val w = 9.6f * density
        val h = 11f * density
        val left = dp(12f) / 2f - w * .5f + density
        moveTo(left, -h * .5f)
        lineTo(left + w, 0f)
        lineTo(left, h * .5f)
        close()
    }
    private val animated = RecordedPlayIcon(density)
    private val baseline = -(textPaint.ascent() + textPaint.descent()) * .5f - dp(1f)
    fun widthOf(text: String): Float = textPaint.measureText(text)
    fun width(textWidth: Float, full: Float) = dp(24f) + (dp(33f) + textWidth - dp(24f)) * full
    fun iconX(center: Float, textWidth: Float, full: Float) =
        center + (-width(textWidth, full) / 2f + dp(7f) + dp(12f) / 2f) * full

    fun draw(canvas: android.graphics.Canvas, cx: Float, cy: Float, text: String, textWidth: Float,
             full: Float, press: Float, color: Int, pause: Float) {
        val size = width(textWidth, full)
        val r = dp(22f) * .5f
        val scale = 1f - .06f * press
        canvas.save()
        canvas.scale(scale, scale, cx, cy)
        paint.color = color
        canvas.drawRoundRect(cx - size * .5f, cy - r, cx + size * .5f, cy + r, r, r, paint)
        canvas.save()
        canvas.translate(iconX(cx, textWidth, full) - dp(12f) / 2f, cy)
        if (pause <= 0f) canvas.drawPath(symbol, glyph)
        else animated.draw(canvas, pause, 255)
        canvas.restore()
        if (full > 0) {
            textPaint.alpha = (255 * full).toInt().coerceIn(0, 255)
            canvas.drawText(text, cx - size * .5f + dp(24f), cy + baseline, textPaint)
        }
        canvas.restore()
    }
}
