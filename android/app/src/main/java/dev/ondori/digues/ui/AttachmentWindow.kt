// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import android.view.WindowManager
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.nestedscroll.*
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.*
import androidx.core.view.WindowCompat
import kotlinx.coroutines.*

internal const val AttachmentDamping = .75f
internal const val AttachmentStiffness = 350f

private class PullDown(private val scope: CoroutineScope, val minimumVelocity: Float) {
    var height = 0
    var offset by mutableFloatStateOf(0f)
        private set
    var closing by mutableStateOf(false)
    private var bounce: Job? = null

    fun move(delta: Float): Float {
        if (closing || height == 0) return 0f
        bounce?.cancel()
        val previous = offset
        offset = (previous + delta).coerceIn(0f, height.toFloat())
        return offset - previous
    }

    fun finish(velocity: Float, motion: Boolean) {
        if (offset <= 0f || closing) return
        bounce?.cancel()
        if (offset > height / 3 || velocity > minimumVelocity) {
            closing = true
        } else if (motion) {
            bounce = scope.launch {
                animate(offset, 0f, velocity.coerceAtMost(0f), spring(1f, 600f)) { value, _ ->
                    offset = value.coerceAtLeast(0f)
                }
            }
        } else offset = 0f
    }

    fun scroll(motion: Boolean) = object : NestedScrollConnection {
        override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
            if (source != NestedScrollSource.UserInput || offset <= 0f || available.y >= 0f) return Offset.Zero
            return Offset(0f, move(available.y))
        }

        override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
            if (source != NestedScrollSource.UserInput || available.y <= 0f) return Offset.Zero
            return Offset(0f, move(available.y))
        }

        override suspend fun onPreFling(available: Velocity): Velocity {
            if (offset <= 0f) return Velocity.Zero
            finish(available.y, motion)
            return Velocity(0f, available.y)
        }
    }
}

@Composable
internal fun AttachmentWindow(
    title: String,
    onClose: () -> Unit,
    content: @Composable ColumnScope.(dismiss: () -> Unit) -> Unit,
) {
    val store = LocalStore.current
    val motion = !store.power.reduceMotion
    val light = !dark
    val secure = store.options.hideInRecents || store.privateSurfaces > 0
    val scope = rememberCoroutineScope()
    val density = LocalDensity.current
    val drag = remember(density) { PullDown(scope, with(density) { 1100.dp.toPx() }) }
    val dismiss = remember(drag) { { drag.closing = true } }
    val connection = remember(drag, motion) { drag.scroll(motion) }
    val slide = remember { Animatable(if (motion) 1f else 0f) }
    val finish by rememberUpdatedState(onClose)
    Dialog(onDismissRequest = dismiss, properties = DialogProperties(usePlatformDefaultWidth = false,
        decorFitsSystemWindows = false, securePolicy = if (secure) SecureFlagPolicy.SecureOn else SecureFlagPolicy.Inherit)) {
        val window = (LocalView.current.parent as? DialogWindowProvider)?.window
        val keyboard = LocalSoftwareKeyboardController.current
        LaunchedEffect(window, light) {
            if (window != null) {
                window.clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
                window.setWindowAnimations(0)
                WindowCompat.getInsetsController(window, window.decorView).apply {
                    isAppearanceLightStatusBars = light
                    isAppearanceLightNavigationBars = light
                }
            }
        }
        LaunchedEffect(motion, drag.closing) {
            if (drag.closing) {
                keyboard?.hide()
                if (motion) slide.animateTo(1f, tween(250, easing = tickEasing))
                finish()
            } else if (motion) slide.animateTo(0f, spring(AttachmentDamping, AttachmentStiffness))
            else slide.snapTo(0f)
        }
        val panel = colors.surface
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.BottomCenter) {
            Box(Modifier.matchParentSize().drawBehind {
                val pulled = drag.offset / drag.height.coerceAtLeast(1)
                drawRect(Color.Black.copy(.32f * (1f - slide.value - pulled).coerceIn(0f, 1f)))
            }.clickable(interactionSource = null, indication = null, onClick = dismiss).clearAndSetSemantics {})
            val grip = secondary.copy(.5f)
            val handle = rememberDraggableState { drag.move(it) }
            CompositionLocalProvider(LocalSettingsPage provides false, LocalBackdrop provides null) {
                Column(Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Top))
                    .widthIn(max = 640.dp).fillMaxWidth().onSizeChanged { drag.height = it.height }
                    .graphicsLayer { translationY = size.height * slide.value + drag.offset }
                    .drawBehind {
                        // Extend the solid base below the window while the spring overshoots.
                        drawRect(panel, Offset(0f, size.height - 1f), Size(size.width, size.height * .05f + 1f))
                    }.clip(RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp)).background(panel)
                    .semantics { paneTitle = title; dismiss { dismiss(); true } }
                    .nestedScroll(connection)
                    .draggable(handle, Orientation.Vertical, onDragStopped = { drag.finish(it, motion) })
                    .navigationBarsPadding().imePadding()) {
                    Box(Modifier.fillMaxWidth().height(13.dp), contentAlignment = Alignment.Center) {
                        Spacer(Modifier.size(36.dp, 4.dp).background(grip, RoundedCornerShape(2.dp)))
                    }
                    content(dismiss)
                }
            }
        }
    }
}
