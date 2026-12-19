// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import android.view.animation.OvershootInterpolator
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Easing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Surface
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import dev.ondori.digues.R

@Composable
internal fun ChatPreviewLayout(
    actions: List<SwipeAction>, motion: Boolean, dismiss: () -> Unit, action: (Int) -> Unit, preview: @Composable () -> Unit
) {
    var closing by remember { mutableStateOf(false) }
    val progress = remember { Animatable(if (motion) 0f else 1f) }
    val close = { closing = true }
    val onDismiss by rememberUpdatedState(dismiss)
    LaunchedEffect(closing, motion) {
        if (closing) {
            if (motion) progress.animateTo(0f, tween(150, easing = EaseOut))
            onDismiss()
        } else if (motion) {
            val overshoot = OvershootInterpolator(1.02f)
            progress.animateTo(1f, tween(190, easing = Easing(overshoot::getInterpolation)))
        } else progress.snapTo(1f)
    }
    Dialog(close, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        val window = (LocalView.current.parent as? DialogWindowProvider)?.window
        DisposableEffect(window) {
            val dim = window?.attributes?.dimAmount
            window?.setDimAmount(0f)
            onDispose { if (dim != null) window.setDimAmount(dim) }
        }
        Box(Modifier.fillMaxSize().drawBehind {
            drawRect(Color(0x2e000000), alpha = progress.value.coerceIn(0f, 1f))
        }.clickable(remember { MutableInteractionSource() }, indication = null, onClick = close)
            .safeDrawingPadding().padding(start = 8.dp, top = 8.dp, end = 8.dp, bottom = 30.dp),
            contentAlignment = Alignment.Center) {
            Layout(modifier = Modifier.widthIn(max = 520.dp).fillMaxSize().graphicsLayer {
                val t = progress.value
                alpha = t.coerceIn(0f, 1f)
                scaleX = if (closing) .9f + .1f * t else .7f + .3f * t
                scaleY = scaleX
                translationY = if (closing) 0f else 40.dp.toPx() * (1f - t)
            }, content = {
                Box { preview() }
                Surface(Modifier.widthIn(min = 200.dp).width(IntrinsicSize.Max).graphicsLayer {
                    val t = if (closing) 1f else progress.value
                    scaleX = .95f + .05f * t
                    scaleY = scaleX
                    translationY = -70.dp.toPx() * (1f - t)
                }, shape = RoundedCornerShape(12.dp), shadowElevation = 6.dp) {
                    Column(Modifier.verticalScroll(rememberScrollState())) {
                        actions.forEach { option ->
                            PopupAction(option.text, option.icon,
                                danger = option.text == R.string.d_delete_chat || option.text == R.string.d_block) {
                                if (!closing) action(option.text)
                            }
                        }
                    }
                }
            }) { (card, menu), bounds ->
                val gap = 8.dp.roundToPx().coerceAtMost(bounds.maxHeight)
                val available = bounds.maxHeight - gap
                val minCard = minOf(144.dp.roundToPx(), available / 2)
                val controls = menu.measure(Constraints(maxWidth = bounds.maxWidth, maxHeight = available - minCard))
                val chat = card.measure(Constraints.fixed(bounds.maxWidth, available - controls.height))
                layout(bounds.maxWidth, bounds.maxHeight) {
                    chat.placeRelative(0, 0)
                    controls.placeRelative(0, chat.height + gap)
                }
            }
        }
    }
}
