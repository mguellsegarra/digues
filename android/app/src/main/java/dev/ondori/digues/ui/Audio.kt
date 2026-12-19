// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */

package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import dev.ondori.digues.R
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.input.pointer.*
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.*
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.constrainWidth
import androidx.compose.ui.draw.clipToBounds
import dev.ondori.digues.media.*
import kotlin.math.*

internal class AudioQueue(val player: Playback, val chat: ChatController, private val reader: MessageReader) {
    var message by mutableStateOf<ChatMessage?>(null)
        private set

    fun beginCapture() {
        chat.capturingAudio = true
        stop()
        reader.stop()
        chat.inlineVideo = null
    }

    fun play(m: ChatMessage, seek: Float? = null) {
        if (!chat.canPlay) return
        val file = chat.media[m.id] ?: return
        reader.stop()
        chat.inlineVideo = null
        if (message?.id == m.id && player.file == file) {
            if (seek == null) player.toggle()
        } else {
            message = m
            player.open(file, rate = chat.store.options.voicePlaybackSpeed)
        }
        if (seek != null) player.seek(seek)
    }

    fun stop() {
        message = null
        player.stop()
    }

    fun next() {
        val current = message ?: return
        val list = chat.rows.asReversed().flatMap { it.messages }
        val index = list.indexOfFirst { it.id == current.id }
        val next = list.getOrNull(index + 1)
        if (index >= 0 && next != null && next.viewType == current.viewType && next.id in chat.media) play(next)
        else stop()
    }
}

internal val LocalAudio = staticCompositionLocalOf<AudioQueue> { error("Missing playback queue") }

@Composable
internal fun rememberAudioQueue(c: ChatController, reader: MessageReader): AudioQueue {
    val player = rememberPlayback()
    val queue = remember(player) { AudioQueue(player, c, reader).also { player.completed = it::next } }
    LaunchedEffect(c.store.inCall) {
        if (c.store.inCall) {
            queue.stop()
            reader.stop()
            c.inlineVideo = null
        }
    }
    LaunchedEffect(reader.current, c.inlineVideo, c.viewing) {
        if (reader.current != null || c.inlineVideo != null || c.viewing != null) queue.stop()
        if (c.inlineVideo != null || c.viewing != null) reader.stop()
    }
    LaunchedEffect(c.rows, queue.message, player.file) {
        val m = queue.message ?: return@LaunchedEffect
        if (player.file == null || c.media[m.id] != player.file) queue.stop()
    }
    return queue
}

@Composable
internal fun AudioBar(c: ChatController, audio: AudioQueue) {
    val m = audio.message ?: return
    val p = audio.player
    PlaybackPanel(m, if (m.viewType == "Voice") s(R.string.d_voice_message) else p.file?.music?.title ?: m.fileName.orEmpty(),
        p.playing, p.speed, { p.progress }, p::toggle, {
            p.faster()
            c.store.update { it.copy(voicePlaybackSpeed = p.speed) }
        }, audio::stop) { c.reveal(m.id) }
}

@Composable
internal fun PlaybackPanel(
    message: ChatMessage, label: String, playing: Boolean, speed: Float, progress: () -> Float,
    toggle: () -> Unit, faster: () -> Unit, stop: () -> Unit, reveal: () -> Unit
) {
    val ink = accent
    val sender = if (message.isOutgoing) s(R.string.d_you) else message.senderName
    val detail = secondary
    val speedTitle = s(R.string.d_playback_speed)
    val title = remember(sender, label, detail) {
        buildAnnotatedString {
            withStyle(SpanStyle(fontWeight = FontWeight.Medium)) { append(sender) }
            if (label.isNotBlank()) withStyle(SpanStyle(color = detail)) { append(" "); append(label) }
        }
    }
    GlassPanel(Modifier.padding(horizontal = 7.dp, vertical = 2.dp)) {
        Row(Modifier.fillMaxWidth().padding(start = 3.dp, end = 4.dp).heightIn(min = 36.dp),
            verticalAlignment = Alignment.CenterVertically) {
            PlaybackControl(playing, Modifier.size(36.dp), ink, toggle)
            Text(title, Modifier.weight(1f).clickable(onClick = reveal).padding(vertical = 5.dp),
                fontSize = 15.sp, lineHeight = 19.sp, letterSpacing = 0.sp,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            Box(Modifier.sizeIn(minWidth = 44.dp, minHeight = 36.dp).clickable(role = Role.Button, onClick = faster)
                .semantics { contentDescription = speedTitle }, contentAlignment = Alignment.Center) {
                Text(speedLabel(speed), color = ink, fontWeight = FontWeight.SemiBold, fontSize = 14.sp,
                    letterSpacing = 0.sp, maxLines = 1)
            }
            IconButton(stop, Modifier.size(36.dp)) {
                Icon(Icons.Outlined.Close, s(R.string.d_stop), Modifier.size(20.dp), tint = detail)
            }
        }
        Canvas(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(2.dp).semantics {
            progressBarRangeInfo = ProgressBarRangeInfo(progress().coerceIn(0f, 1f), 0f..1f)
        }) {
            drawRect(ink.copy(.18f))
            drawRect(ink, size = Size(size.width * progress().coerceIn(0f, 1f), size.height))
        }
    }
}

@Composable
internal fun ScrubArea(
    progress: () -> Float, onHold: (() -> Unit)?, onSeek: ((Float) -> Unit)?, inset: Dp = 0.dp, voiceMs: Long? = null,
    content: @Composable (Modifier, () -> Float, Boolean) -> Unit
) {
    val label = s(if (voiceMs == null) R.string.d_playback_position else R.string.d_voice_message_position)
    val latest by rememberUpdatedState(onSeek)
    val hold by rememberUpdatedState(onHold)
    val haptic = LocalHapticFeedback.current
    val threshold = LocalView.current.resources.displayMetrics.xdpi * .2f / 2.54f
    var preview by remember { mutableStateOf<Float?>(null) }
    val input = if (onSeek == null) Modifier else Modifier.semantics(mergeDescendants = true) {
        contentDescription = label
        val current = (preview ?: progress()).coerceIn(0f, 1f)
        if (voiceMs != null) stateDescription = DisplayTime.duration((current * voiceMs).toLong() / 1000)
        val steps = if (voiceMs != null) ((voiceMs - 1) / 5000).coerceIn(0, 10000).toInt() else 0
        progressBarRangeInfo = ProgressBarRangeInfo(current, 0f..1f, steps)
        setProgress { value ->
            if (!value.isFinite()) return@setProgress false
            val seek = latest ?: return@setProgress false
            seek(value.coerceIn(0f, 1f))
            true
        }
    }.pointerInput(threshold, haptic, inset) {
        awaitEachGesture {
            val down = awaitFirstDown()
            down.consume()
            val timeout = viewConfiguration.longPressTimeoutMillis
            val margin = min(inset.toPx(), size.width / 2f)
            fun fraction(x: Float) = ((x - margin) / max(1f, size.width - 2 * margin)).coerceIn(0f, 1f)
            fun menu() {
                hold?.let {
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    it()
                }
            }
            // Defer opening the player until release. A list scroll or a cancelled drag must stay silent.
            try {
                while (true) {
                    val event = if (preview != null) awaitPointerEvent() else {
                        val remaining = timeout - (currentEvent.changes.first().uptimeMillis - down.uptimeMillis)
                        if (remaining <= 0) null else withTimeoutOrNull(remaining) { awaitPointerEvent() }
                    }
                    if (event == null) {
                        menu()
                        break
                    }
                    val change = event.changes.singleOrNull()?.takeIf { it.id == down.id && !it.isConsumed } ?: break
                    val delta = change.position - down.position
                    if (preview == null && abs(delta.y) > viewConfiguration.touchSlop && abs(delta.y) >= abs(delta.x)) break
                    if (change.changedToUp()) {
                        change.consume()
                        if (preview == null && change.uptimeMillis - down.uptimeMillis >= timeout) menu()
                        else latest?.invoke(fraction(change.position.x))
                        break
                    }
                    if (preview != null || abs(delta.x) > threshold) {
                        change.consume()
                        preview = fraction(change.position.x)
                    } else if (awaitPointerEvent(PointerEventPass.Final).changes.any { it.isConsumed }) break
                }
            } finally {
                preview = null
            }
        }
    }
    content(input, { preview ?: progress() }, preview != null)
}

@Composable
internal fun WaveformView(peaks: List<Float>, progress: () -> Float, tint: Color, modifier: Modifier,
                          track: Color = tint.copy(.4f), onHold: (() -> Unit)? = null, onSeek: ((Float) -> Unit)? = null,
                          voiceMs: Long? = null) {
    val motion = !LocalStore.current.power.reduceMotion
    val shown = remember { androidx.compose.animation.core.Animatable(if (peaks.isEmpty() && onSeek != null && motion) 0f else 1f) }
    val ready = peaks.isNotEmpty()
    LaunchedEffect(ready, motion) {
        if (ready && shown.value < 1f) {
            if (motion) shown.animateTo(1f, androidx.compose.animation.core.tween(600, delayMillis = 125, easing = EaseOut))
            else shown.snapTo(1f)
        }
    }
    ScrubArea(progress, onHold, onSeek, voiceMs = voiceMs) { input, current, _ ->
        Spacer(modifier.then(input).waveBars(peaks, current, tint, track) { if (ready) shown.value else 1f })
    }
}

@Composable
internal fun AudioBubble(c: ChatController, m: ChatMessage, file: MediaFile, inlineStamp: Boolean, grouped: Boolean,
                         style: Appearance, stamp: MessageStamp) {
    val audio = if (c.preview || !c.canPlay) null else LocalAudio.current
    val p = audio?.player?.takeIf { audio.message?.id == m.id }
    val playing = p?.playing == true
    val tone = messageAction
    val glyph = if (m.isOutgoing && LocalContentColor.current == Color.White)
        bubbleColor(true, style) else colors.onPrimary
    if (m.viewType == "Audio") {
        MusicBubble(c, m, file, audio, p, inlineStamp, stamp, tone, glyph)
        return
    }
    val wave by produceState(AudioDecoding.warm(file), file) {
        value = optional { AudioDecoding.waveform(file) }
    }
    val duration = maxOf(file.durationMs, wave?.durationMs ?: 0L)
    val transcript = c.transcripts[file]
    val expanded = transcript != null && file in c.expanded
    val reduced = c.store.power.reduceMotion || !LocalAnimateMedia.current
    val progress by animateFloatAsState(if (expanded) 1f else 0f, if (reduced) snap()
        else tween(250, easing = MessageEase), label = "voice transcript")
    val folded = voiceWidth(m.timestamp, duration)
    val full = 285.dp
    val width = Modifier.layout { measurable, bounds ->
        val px = bounds.constrainWidth(androidx.compose.ui.unit.lerp(folded, full, progress).roundToPx())
        val row = measurable.measure(bounds.copy(minWidth = px, maxWidth = px))
        layout(row.width, row.height) { row.placeRelative(0, 0) }
    }
    val area = if (audio == null) width else width.combinedClickable(onClick = { audio.play(m) },
        onLongClick = { c.focused = m }, interactionSource = null, indication = null)
    val hold = { c.focused = m }
    val seek: ((Float) -> Unit)? = if (audio != null) { fraction -> audio.play(m, fraction) } else null
    val peaks = wave?.peaks.orEmpty()
    val seconds = ((p?.position ?: duration) + 499) / 1000
    val transcribe = !c.preview && c.canTranscribe
    val track = when {
        style.customMessageColors -> tone.copy(.4f)
        !m.isOutgoing && !dark -> Color(0xFFCACACA)
        !m.isOutgoing -> tone.copy(.5f)
        bubbleColor(true, style) == Color(0xFFE1FFC7) -> Color(0xFF93D987)
        bubbleColor(true, style) == Color(0xFF7A396F) -> stamp.label.copy(.58f)
        else -> tone.copy(if (dark) .5f else .65f)
    }
    val controls = Modifier.offset(y = if (grouped) 1.dp else 0.dp)
    Box(area) {
        PlaybackGlyph(playing, glyph, controls.padding(start = .75.dp, top = 3.667.dp)
            .size(44.dp).background(tone, CircleShape), voice = true)
        Column(Modifier.fillMaxWidth().padding(top = 3.667.dp)) {
            Box(controls.fillMaxWidth()) {
                WaveformView(peaks, { p?.progress ?: 0f }, tone, Modifier
                    .padding(start = 57.dp, end = if (transcribe) 33.67.dp else 0.dp)
                    .fillMaxWidth().height(30.dp), track, hold, seek, duration)
                if (transcribe) TranscriptionControl(c, m, file, expanded, tone,
                    Modifier.align(Alignment.TopEnd).padding(top = 3.dp))
            }
            Text(voiceDuration(seconds), color = stamp.label, fontSize = messageTimeSize, letterSpacing = 0.sp,
                lineHeight = 13.sp, modifier = controls.offset(y = .75.dp).padding(start = 53.67.dp))
            if (inlineStamp) MessageTime(m, Modifier.align(Alignment.End).offset(y = (-.33).dp).graphicsLayer { alpha = 1f - progress })
        }
    }
    if (transcript != null && (expanded || progress > 0f)) {
        // Lay out at the final width once so words do not wrap again during the reveal.
        Box(Modifier.clipToBounds().layout { measurable, bounds ->
            val block = measurable.measure(bounds)
            val px = bounds.constrainWidth(androidx.compose.ui.unit.lerp(folded, full, progress).roundToPx())
            layout(px, (progress * block.height).roundToInt()) {
                block.placeRelativeWithLayer(0, 0) { alpha = progress }
            }
        }.width(full).padding(top = 5.dp)) {
            androidx.compose.foundation.text.selection.SelectionContainer {
                if (inlineStamp) TimedParagraph(m, androidx.compose.ui.text.AnnotatedString(transcript),
                    LocalContentColor.current, stretch = true)
                else Text(transcript, fontSize = 16.sp, lineHeight = 21.sp)
            }
        }
    }
}

private fun voiceDuration(seconds: Long) = DisplayTime.duration(seconds).padStart(5, '0')

@Composable
private fun voiceWidth(timestamp: Long, duration: Long): Dp {
    val density = LocalDensity.current
    val locale = appLocale()
    return remember(timestamp, duration, density, locale) {
        with(density) {
            val paint = android.text.TextPaint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply { textSize = ceil(12.sp.toPx()) }
            val time = ceil(paint.measureText(DisplayTime.time(timestamp, locale)))
            val length = ceil(paint.measureText(voiceDuration((duration + 499) / 1000)))
            val bubble = min(ceil(270.dp.toPx()), ceil(174.dp.toPx()) + time + length)
            (bubble - floor(36.dp.toPx())).toDp()
        }
    }
}

@Composable
private fun TranscriptionControl(c: ChatController, m: ChatMessage, file: MediaFile, expanded: Boolean, tone: Color,
                                 modifier: Modifier) {
    val permission = android.Manifest.permission.RECORD_AUDIO
    val recorder = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.RequestPermission()) { allowed ->
        if (allowed && c.account == c.store.accountId && c.media[m.id] == file &&
            c.store.options.transcription == "device") c.transcript(file)
        else if (!allowed) c.store.error = R.string.d_allow_microphone_access_in_settings_to_use_voice_dictation
    }
    val running = file in c.transcribing
    TranscribeButton(expanded, running, tone, modifier) {
        if (file !in c.transcripts && c.store.options.transcription == "device" &&
            c.store.app.checkSelfPermission(permission) != android.content.pm.PackageManager.PERMISSION_GRANTED)
            recorder.launch(permission)
        else c.transcript(file)
    }
}
