// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.unit.dp
import dev.ondori.digues.ChatController
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.math.roundToInt

internal class KeyboardPanel(
    initialHeight: Int,
    private val minimum: Int,
    val inset: () -> Int,
    private val save: (Int) -> Unit
) {
    var searching by mutableStateOf(false)
    var open by mutableStateOf(false)
        private set
    var height by mutableIntStateOf(initialHeight)
        private set
    var switching by mutableStateOf(false)
        private set

    fun measured(pixels: Int) {
        if (pixels >= minimum && pixels != height) {
            height = pixels
            save(pixels)
        }
    }

    fun show() {
        searching = false
        val current = inset()
        switching = current >= minimum
        measured(current)
        open = true
    }

    fun hide(toKeyboard: Boolean = false) {
        if (!open) return
        switching = toKeyboard
        open = false
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun rememberKeyboardPanel(c: ChatController): KeyboardPanel {
    val size = LocalWindowInfo.current.containerSize
    val density = LocalDensity.current
    val ime = WindowInsets.ime
    val target = WindowInsets.imeAnimationTarget
    val bars = WindowInsets.navigationBars
    val panel = remember(c, size, density, ime, bars) {
        KeyboardPanel(
            c.store.keyboardHeights[size] ?: with(density) { 200.dp.roundToPx() },
            with(density) { 100.dp.roundToPx() },
            { (ime.getBottom(density) - bars.getBottom(density)).coerceAtLeast(0) },
            { c.store.keyboardHeights[size] = it }
        )
    }
    LaunchedEffect(panel, target) {
        snapshotFlow {
            if (panel.open || ime.getBottom(density) != target.getBottom(density)) 0 else panel.inset()
        }.collect(panel::measured)
    }
    return panel
}

@Composable
internal fun KeyboardPanelHost(panel: KeyboardPanel, content: @Composable () -> Unit) {
    val motion = !LocalStore.current.power.reduceMotion
    val progress = remember(panel) { Animatable(0f) }
    val visible by remember(panel) { derivedStateOf { panel.open || progress.value > 0f } }
    LaunchedEffect(panel, panel.open, motion) {
        when {
            panel.open && (panel.switching || !motion) -> progress.snapTo(1f)
            panel.open -> progress.animateTo(1f, tween(230, easing = EaseOut))
            else -> {
                // Keep the space until the system keyboard takes it. A hardware keyboard may never send an inset.
                if (panel.switching && !panel.searching) withTimeoutOrNull(550) {
                    snapshotFlow { panel.inset() }.first { it >= panel.height - 1 }
                }
                if (!motion || (!panel.searching && panel.inset() > 0)) progress.snapTo(0f)
                else progress.animateTo(0f, tween(200, easing = EaseOut))
                panel.searching = false
            }
        }
    }
    if (!visible) return
    Box(Modifier.fillMaxWidth().clipToBounds().layout { measurable, bounds ->
        val height = panel.height.coerceAtMost(bounds.maxHeight)
        val full = measurable.measure(bounds.copy(minHeight = height, maxHeight = height))
        // The parent consumes imePadding. Reveal just the portion the keyboard has vacated.
        val fraction = if (panel.open && panel.switching) 1f else progress.value
        val occupied = if (panel.searching) 0 else panel.inset()
        val exposed = ((height * fraction).roundToInt() - occupied).coerceIn(0, height)
        layout(full.width, exposed) { full.placeRelative(0, 0) }
    }) { content() }
}
