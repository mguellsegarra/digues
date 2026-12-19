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
import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.gestures.*
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.*
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.*
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import dev.ondori.digues.media.*
import kotlin.math.*

@Composable
internal fun rememberRecording(c: ChatController): Recording {
    val player = rememberPlayback()
    val audio = LocalAudio.current
    val scope = rememberCoroutineScope()
    val recording = remember(c) { Recording(c, audio, player, scope) }
    LaunchedEffect(recording, c.store.inCall, c.viewing) {
        if (c.store.inCall || c.viewing != null) recording.interrupt()
    }
    DisposableEffect(recording) { onDispose { recording.discard() } }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) {
        recording.interrupt()
    }
    BackHandler(enabled = recording.active) { recording.discard() }
    return recording
}

@Composable
internal fun RecordControl(c: ChatController, recording: Recording, hasContent: Boolean) {
    val context = LocalContext.current
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        if (allowed && !recording.active && !c.store.inCall && c.account == c.store.accountId) recording.start(locked = true)
        else if (!allowed) c.store.error = R.string.d_allow_microphone_access_in_settings_to_record_a_voice_message
    }
    val haptics = LocalHapticFeedback.current
    val permissionName = Manifest.permission.RECORD_AUDIO
    val permissionGranted = { ContextCompat.checkSelfPermission(context, permissionName) == PackageManager.PERMISSION_GRANTED }
    val canSend = hasContent || c.editing != null
    val phase = recording.phase
    val ready = phase == RecordingPhase.Preview || phase == RecordingPhase.Locked
    val waiting = recording.busy || phase == RecordingPhase.Transcribing || c.sending
    val progress by produceState(false, waiting) {
        if (waiting) delay(200)
        value = waiting
    }
    val dictation = if (recording.active) recording.dictating else recording.dictationMode
    val label = when {
        c.editing != null -> R.string.d_done
        ready && dictation -> R.string.d_finish_dictation
        ready || canSend -> R.string.d_send
        dictation -> R.string.d_dictate_message
        else -> R.string.d_record_voice_message
    }
    val icon = when {
        c.editing != null || ready && dictation -> Icons.Outlined.Done
        ready || canSend -> Icons.AutoMirrored.Outlined.Send
        dictation -> Icons.Outlined.RecordVoiceOver
        else -> Icons.Outlined.Mic
    }
    if (!ready && !canSend && c.store.inCall) return
    val microphone = !ready && !waiting && !canSend
    val switchMode = if (microphone && !recording.active && recording.canDictate) {
        s(if (dictation) R.string.d_switch_to_voice_messages else R.string.d_switch_to_dictation)
    } else null
    val activate = if (microphone && !dictation) s(R.string.d_lock_recording) else null
    val action = when {
        c.editing != null -> s(R.string.d_save_edit)
        ready && dictation -> s(R.string.d_insert_dictated_text)
        ready -> s(R.string.d_send_voice_message)
        else -> null
    }
    val interaction = if (microphone) Modifier.semantics(mergeDescendants = true) {
        role = Role.Button
        if (switchMode != null) {
            customActions = listOf(CustomAccessibilityAction(switchMode) { recording.switchMode(!dictation) })
        }
        onClick(activate) {
            if (permissionGranted()) recording.start(true) else permission.launch(permissionName)
            true
        }
    }.pointerInput(recording) {
        awaitEachGesture {
            val down = awaitFirstDown()
            down.consume()
            if (!permissionGranted()) {
                permission.launch(permissionName)
                return@awaitEachGesture
            }
            recording.start()
            val tracker = VelocityTracker()
            tracker.addPosition(down.uptimeMillis, down.position)
            while (true) {
                val point = awaitPointerEvent().changes.firstOrNull { it.id == down.id }
                if (point == null || point.isConsumed) {
                    if (!recording.isLocked) recording.discard()
                    break
                }
                val delta = (point.position - down.position) / density
                tracker.addPosition(point.uptimeMillis, point.position)
                point.consume()
                if (recording.move(delta)) {
                    haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                    break
                }
                if (!point.pressed) {
                    val velocity = tracker.calculateVelocity()
                    recording.release(Offset(velocity.x / density, velocity.y / density))
                    break
                }
            }
        }
    } else Modifier.clip(CircleShape).clickable(
        enabled = !waiting && (ready || hasContent), role = Role.Button, onClickLabel = action
    ) {
        when (phase) {
            RecordingPhase.Locked -> recording.finish(true)
            RecordingPhase.Preview -> recording.send()
            else -> c.submit()
        }
    }
    Box(Modifier.size(44.dp).then(interaction), contentAlignment = Alignment.Center) {
        if (phase != RecordingPhase.Holding) Spacer(Modifier.size(38.dp).background(accent, CircleShape))
        if (phase == RecordingPhase.Holding) VoiceBlob(recording)
        if (waiting && progress) CircularProgressIndicator(Modifier.size(23.dp), color = colors.onPrimary, strokeWidth = 2.dp)
        else SendGlyph(icon, label, phase == RecordingPhase.Idle)
    }
}

@Composable
private fun VoiceBlob(r: Recording) {
    val color = accent
    val peak by animateFloatAsState(r.levels.lastOrNull() ?: 0f, tween(88), label = "microphone")
    val lock = (-r.slide.y / 110f).coerceIn(0f, 1f)
    Box(Modifier.size(48.dp)) {
        Box(Modifier.align(Alignment.TopCenter).offset(y = (-112).dp)
            .size(39.dp, 72.dp).background(colors.surface, CircleShape), contentAlignment = Alignment.Center) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Icon(Icons.Outlined.KeyboardArrowUp, null, tint = secondary)
                Icon(if (lock > .72f) Icons.Outlined.Lock else Icons.Outlined.LockOpen, s(R.string.d_lock_recording),
                    Modifier.size(20.dp), tint = accent)
            }
        }
        Canvas(Modifier.matchParentSize()) {
            val amplitude = sqrt(peak)
            drawCircle(color.copy(.20f), (51 + amplitude * 16).dp.toPx())
            drawCircle(color.copy(.32f), (44 + amplitude * 12).dp.toPx())
            drawCircle(color, (39 + amplitude * 3).dp.toPx())
        }
    }
}

@Composable
internal fun RecordingPanel(recording: Recording, modifier: Modifier) {
    val r = recording
    val phase = r.phase
    Row(modifier.heightIn(min = 50.dp), verticalAlignment = Alignment.CenterVertically) {
        when (phase) {
            RecordingPhase.Preview -> {
                Tool(Icons.Outlined.DeleteOutline, R.string.d_discard_voice_message, tint = colors.error, onClick = r::discard)
                TrimPreview(r, Modifier.weight(1f))
                val selection = r.selection
                if (selection?.changed == true) {
                    Tool(Icons.Outlined.Restore, R.string.d_reset, tint = accent) { r.trim(VoiceTrim(selection.duration)) }
                } else Tool(Icons.Outlined.Mic, R.string.d_record_voice_message, tint = accent,
                    enabled = !LocalStore.current.inCall, onClick = r::resume)
            }
            RecordingPhase.Locked -> {
                Tool(Icons.Outlined.DeleteOutline, R.string.d_discard_voice_message, tint = colors.error, onClick = r::discard)
                RecorderTimer(r)
                WaveformView(r.levels, { 1f }, accent, Modifier.weight(1f).padding(horizontal = 8.dp).height(32.dp))
                val preview = s(R.string.d_stop_and_preview)
                val hint = s(R.string.d_pause_to_trim_or_replay)
                Tool(Icons.Outlined.PauseCircleOutline, R.string.d_pause, tint = colors.error, modifier = Modifier.semantics {
                    stateDescription = hint
                    onClick(label = preview, action = null)
                }) { r.finish(false) }
            }
            RecordingPhase.Transcribing, RecordingPhase.Sending, RecordingPhase.Preparing -> {
                if (phase == RecordingPhase.Transcribing) {
                    Tool(Icons.Outlined.Close, R.string.d_cancel_dictation, onClick = r::discard)
                    Text(s(R.string.d_transcribing_47c6addb), color = secondary, modifier = Modifier.weight(1f))
                } else WaveformView(r.levels, { 1f }, accent, Modifier.weight(1f).padding(horizontal = 10.dp).height(30.dp))
            }
            else -> {
                Box(Modifier.padding(13.dp).size(12.dp).background(colors.error, CircleShape))
                RecorderTimer(r)
                Text(s(R.string.d_slide_to_cancel), Modifier.weight(1f).padding(horizontal = 18.dp)
                    .graphicsLayer { translationX = r.slide.x.coerceIn(-150f, 0f).dp.toPx() * .28f },
                    fontSize = 14.sp, color = secondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
private fun RecorderTimer(r: Recording) {
    Text(DisplayTime.duration(r.duration / 1000) + "." + (r.duration / 100) % 10, fontSize = 16.sp,
        color = ink, fontWeight = FontWeight.Medium, maxLines = 1)
}

