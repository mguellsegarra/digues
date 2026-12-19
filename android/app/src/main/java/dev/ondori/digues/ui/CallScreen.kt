// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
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
import android.Manifest.permission.*
import android.os.SystemClock
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.platform.LocalAccessibilityManager
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.Dp
import androidx.compose.material.icons.automirrored.outlined.VolumeUp
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.style.TextAlign
import dev.ondori.digues.calls.*
import kotlin.math.*

@Composable
internal fun CallHost(call: ActiveCall?, content: @Composable () -> Unit) {
    val minimized = call?.minimized == true
    Column(Modifier.fillMaxSize()) {
        if (minimized) {
            Row(Modifier.fillMaxWidth().background(Color(0xFF10764F)).statusBarsPadding().heightIn(min = 36.dp)
                .clickable { call.minimized = false }.padding(horizontal = 12.dp, vertical = 5.dp),
                horizontalArrangement = Arrangement.spacedBy(7.dp, Alignment.CenterHorizontally),
                verticalAlignment = Alignment.CenterVertically) {
                val label = if (call.camera || call.remote.videoEnabled) R.string.d_video_call else R.string.d_audio_call
                Icon(if (call.muted) Icons.Outlined.MicOff else Icons.Outlined.Call, s(label),
                    Modifier.size(18.dp), tint = Color.White)
                Text(call.chat.name, Modifier.weight(1f, fill = false), color = Color.White, fontWeight = FontWeight.Medium,
                    maxLines = 1, overflow = TextOverflow.Ellipsis, fontSize = 14.sp)
                CallStatus(call, small = true)
            }
        }
        val insets = if (minimized) Modifier.consumeWindowInsets(WindowInsets.statusBars) else Modifier
        Box(Modifier.weight(1f).fillMaxWidth().then(insets).behindOverlay(call != null && !minimized, opaque = true)) {
            content()
        }
    }
    if (call != null) key(call.uri) { CallLayer(call) }
}

@Composable
private fun CallLayer(call: ActiveCall) {
    val store = LocalStore.current
    val calls = store.calls
    val context = LocalContext.current
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        calls.granted(call)
    }
    LaunchedEffect(call.permission) {
        val request = call.permission ?: return@LaunchedEffect
        val required = buildList {
            add(RECORD_AUDIO)
            if (call.hasVideo || request == CallPermission.Video) add(CAMERA)
        }.filterNot { context.granted(it) }
        if (required.isEmpty()) calls.granted(call) else permission.launch(required.toTypedArray())
    }
    val position = remember(call) { PreviewPosition() }
    if (call.minimized) return
    val view = LocalView.current
    DisposableEffect(view) {
        val wasOn = view.keepScreenOn
        view.keepScreenOn = true
        onDispose { view.keepScreenOn = wasOn }
    }
    val active = call.phase == CallPhase.Active
    val remote = active && call.remote.videoEnabled && call.egl != null
    val both = remote && call.camera
    var swapped by remember(both) { mutableStateOf(false) }
    var comparing by rememberSaveable { mutableStateOf(false) }
    var visible by remember(remote) { mutableStateOf(true) }
    var touched by remember { mutableIntStateOf(0) }
    val timeout = LocalAccessibilityManager.current?.calculateRecommendedTimeoutMillis(
        3000, containsIcons = true, containsText = true, containsControls = true
    ) ?: 3000L
    LaunchedEffect(remote, visible, comparing, touched, timeout) {
        if (remote && visible && !comparing) {
            delay(timeout)
            visible = false
        }
    }
    val animate = !store.power.reduceMotion
    val progress = animateFloatAsState(if (visible) 1f else 0f,
        if (animate) tween(150, easing = DefaultEase) else snap(), label = "call controls")
    BackHandler { if (!visible) visible = true else call.minimized = true }
    Box(Modifier.fillMaxSize().background(Color(0xFF1B354E)).pointerInput(call) {
        awaitEachGesture {
            awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            touched++
        }
    }) {
        if (remote) {
            val rtc = requireNotNull(call.rtc)
            VideoSurface(requireNotNull(call.egl), if (swapped) rtc.local else rtc.remote, false,
                swapped && call.front, Modifier.fillMaxSize())
            SystemBarShade(progress)
            val label = s(if (visible) R.string.android_hide_call_controls else R.string.android_show_call_controls)
            Box(Modifier.fillMaxSize().semantics { contentDescription = label }
                .clickable(interactionSource = null, indication = null, onClickLabel = label) { visible = !visible }
                .graphicsLayer { alpha = progress.value }.background(Brush.verticalGradient(
                    0f to Color.Black.copy(.66f), .20f to Color.Black.copy(.59f), .38f to Color.Transparent,
                    .64f to Color.Transparent, .83f to Color.Black.copy(.59f), 1f to Color.Black.copy(.67f)
                )))
        } else CallBackdrop(active, store.power.reduceMotion)
        BoxWithConstraints(Modifier.fillMaxSize().safeDrawingPadding()) {
            val compact = maxHeight < 540.dp
            val radius = when {
                remote || maxHeight < 355.dp || (call.camera && maxHeight < 460.dp) -> 0.dp
                compact -> 90.dp
                maxHeight < 675.dp -> 152.dp
                else -> 204.dp
            }
            CallPanels(position, progress, call, swapped, if (both) ({ swapped = !swapped }) else null, heading = {
                CallHeading(call, radius, compact) { comparing = true }
            }, controls = { CallButtons(call, compact) })
        }
    }
    if (comparing) KeyComparison(call.comparison) { comparing = false }
}

@Composable
private fun SystemBarShade(progress: State<Float>) {
    val bar = Color.Black.copy(.62f)
    val insets = WindowInsets.systemBars.asPaddingValues()
    val top = insets.calculateTopPadding()
    val bottom = insets.calculateBottomPadding()
    Box(Modifier.fillMaxSize().graphicsLayer { alpha = 1f - progress.value }) {
        if (top > 0.dp) Box(Modifier.fillMaxWidth().height(top + 22.dp).background(Brush.verticalGradient(
            0f to bar, top / (top + 22.dp) to bar, 1f to Color.Transparent)))
        if (bottom > 0.dp) Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(bottom + 22.dp)
            .background(Brush.verticalGradient(0f to Color.Transparent, 22.dp / (bottom + 22.dp) to bar, 1f to bar)))
    }
}

@Composable
private fun CallHeading(call: ActiveCall, radius: Dp, compact: Boolean, compare: () -> Unit) {
    val store = LocalStore.current
    val active = call.phase == CallPhase.Active
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.fillMaxWidth()) {
            Tool(Icons.Outlined.KeyboardArrowDown, R.string.d_minimize, Modifier.padding(6.dp), tint = Color.White) {
                call.minimized = true
            }
            if (active) Surface(onClick = compare, modifier = Modifier.align(Alignment.TopCenter)
                .padding(start = 54.dp, end = 54.dp, top = 7.dp), color = Color.Black.copy(.28f), shape = CircleShape) {
                Row(Modifier.padding(horizontal = 13.dp, vertical = 6.dp),
                    horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.Lock, s(R.string.d_compare_message_keys), Modifier.size(16.dp), tint = Color.White)
                    Text(call.comparison?.emojiCode?.substringBefore('\n') ?: s(R.string.d_compare_message_keys),
                        maxLines = 1, overflow = TextOverflow.Ellipsis, fontSize = 17.sp, color = Color.White)
                }
            }
        }
        if (radius > 0.dp) {
            if (!compact) Spacer(Modifier.height(33.dp))
            Box(contentAlignment = Alignment.Center) {
                if (!store.power.reduceMotion) Pulse(Modifier.size(radius), active)
                Avatar(call.chat.name, call.chat.color, call.chat.profileImage, radius)
            }
            Spacer(Modifier.height(if (compact) 7.dp else 24.dp))
        }
        Text(call.chat.name, Modifier.padding(horizontal = 20.dp), maxLines = 1, overflow = TextOverflow.Ellipsis,
            color = Color.White, fontWeight = FontWeight.Medium, fontSize = if (compact) 22.sp else 28.sp,
            lineHeight = if (compact) 26.sp else 33.sp)
        Row(Modifier.padding(top = 5.dp), horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically) {
            if (active && !call.remote.audioEnabled) Icon(Icons.Outlined.MicOff, s(R.string.d_muted),
                Modifier.size(16.dp), tint = Color.White)
            CallStatus(call)
        }
        if (store.profiles.size > 1) store.profiles.firstOrNull { it.id == call.key.accountId }?.let {
            Text(it.name, color = Color.White.copy(.93f), fontSize = 14.sp, lineHeight = 19.sp, maxLines = 1,
                overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 4.dp))
        }
    }
}

@Composable
private fun CallButtons(call: ActiveCall, compact: Boolean) {
    val calls = LocalStore.current.calls
    val controls = Modifier.fillMaxWidth().padding(bottom = if (compact) 10.dp else 42.dp)
    if (call.waiting) Row(controls.padding(horizontal = 44.dp), horizontalArrangement = Arrangement.SpaceBetween) {
        Control(Icons.Outlined.CallEnd, R.string.d_decline, fill = CallRed, large = true) { calls.end(call) }
        Control(if (call.hasVideo) Icons.Outlined.Videocam else Icons.Outlined.Call, R.string.d_answer,
            fill = Color(0xFF31C36C), large = true) { calls.answer(call) }
    } else Row(controls.padding(horizontal = 6.dp), horizontalArrangement = Arrangement.SpaceEvenly) {
        Control(Icons.AutoMirrored.Outlined.VolumeUp, R.string.d_speaker, call.speaker,
            enabled = call.egl != null, modifier = Modifier.weight(1f)) { calls.speaker(call) }
        Control(if (call.camera) Icons.Outlined.Videocam else Icons.Outlined.VideocamOff, R.string.d_video,
            call.camera, enabled = call.egl != null, modifier = Modifier.weight(1f)) { calls.camera(call) }
        if (call.camera && call.canFlip) Control(Icons.Outlined.Cameraswitch, R.string.d_flip, modifier = Modifier.weight(1f)) {
            call.rtc?.flip()
        }
        Control(if (call.muted) Icons.Outlined.MicOff else Icons.Outlined.Mic,
            if (call.muted) R.string.d_unmute else R.string.d_mute, call.muted, modifier = Modifier.weight(1f)) {
            calls.mute(call)
        }
        Control(Icons.Outlined.CallEnd, R.string.d_end, fill = CallRed, modifier = Modifier.weight(1f)) { calls.end(call) }
    }
}

private val CallRed = Color(0xFFEE4747)

@Composable
private fun CallStatus(call: ActiveCall, small: Boolean = false) {
    val text = when (call.phase) {
        CallPhase.Ringing -> s(when {
            !call.waiting -> R.string.d_ringing
            call.hasVideo -> R.string.d_incoming_video_call_eda8b675
            else -> R.string.d_incoming_call_a31650d8
        })
        CallPhase.Connecting -> s(R.string.d_connecting)
        CallPhase.Active -> {
            val since = call.connectedAt
            val elapsed by produceState(SystemClock.elapsedRealtime() - since, since) {
                while (isActive) {
                    value = SystemClock.elapsedRealtime() - since
                    delay(1000 - value % 1000)
                }
            }
            DisplayTime.duration(elapsed / 1000)
        }
    }
    Text(text, color = Color.White.copy(.91f), fontSize = if (small) 14.sp else 17.sp, maxLines = 1)
}

@Composable
private fun Control(icon: ImageVector, label: Int, on: Boolean = false, fill: Color? = null,
                    large: Boolean = false, enabled: Boolean = true, modifier: Modifier = Modifier, click: () -> Unit) {
    val background by animateColorAsState(fill ?: if (on) Color.White else Color.White.copy(.22f),
        tween(180), label = "button")
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(if (large) 76.dp else 60.dp).clip(CircleShape).background(background)
            .clickable(enabled = enabled, onClick = click), contentAlignment = Alignment.Center) {
            Icon(icon, s(label), Modifier.size(if (large) 33.dp else 27.dp),
                tint = (if (on) Color(0xFF1E4459) else Color.White).copy(if (enabled) 1f else .5f))
        }
        Text(s(label), Modifier.padding(top = 8.dp), color = Color.White, fontWeight = FontWeight.Medium,
            fontSize = if (large) 15.sp else 13.sp, maxLines = 2, textAlign = TextAlign.Center, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun CallBackdrop(active: Boolean, still: Boolean) {
    val cycle = if (still) remember { mutableFloatStateOf(.1f) } else
        rememberInfiniteTransition(label = "sky").animateFloat(0f, 1f,
            infiniteRepeatable(tween(21_000, easing = LinearEasing)), label = "drift")
    val surface by animateColorAsState(if (active) Color(0xFF2D60D6) else Color(0xFF6A2BDD), tween(500), label = "sky")
    val tint by animateColorAsState(if (active) Color(0xFF009595) else Color(0xFFA736D0), tween(500), label = "hue")
    Canvas(Modifier.fillMaxSize()) {
        val angle = cycle.value * PI.toFloat() * 2f
        val w = size.width
        val h = size.height
        drawRect(Brush.linearGradient(listOf(surface, Color(0xFF0F95C9), Color(0xFF287AE1)),
            Offset(w * (.5f + cos(angle) * .5f), 0f), Offset(w * (.5f + sin(angle) * .5f), h)))
        drawRect(Brush.radialGradient(listOf(tint, tint.copy(0f)), Offset(w * (.5f - cos(angle) * .5f),
            h * (.35f + .3f * sin(angle))), max(w, h) * .85f))
        drawRect(Brush.verticalGradient(listOf(Color.Black.copy(.07f), Color.Black.copy(.23f))))
    }
}

@Composable
private fun Pulse(modifier: Modifier, active: Boolean) {
    val transition = rememberInfiniteTransition(label = "voice")
    val cycle by transition.animateFloat(0f, 1f, infiniteRepeatable(tween(if (active) 2350 else 1560,
        easing = LinearEasing)), label = "pulse")
    Canvas(modifier) {
        repeat(2) { i ->
            val t = (cycle + i * .5f) % 1f
            drawCircle(Color.White.copy((1f - t) * .21f), size.minDimension * (.5f + t * .14f))
        }
    }
}
