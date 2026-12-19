// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 5.x.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */

package dev.ondori.digues.ui

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import dev.ondori.digues.R

@Composable
internal fun PlaybackControl(playing: Boolean, modifier: Modifier = Modifier, tint: Color = accent, onClick: () -> Unit) {
    IconButton(onClick, modifier.size(48.dp)) {
        PlaybackGlyph(playing, tint, Modifier.size(24.dp))
    }
}

@Composable
internal fun PlaybackGlyph(playing: Boolean, color: Color, modifier: Modifier, voice: Boolean = false) {
    val label = when {
        !voice -> s(if (playing) R.string.d_pause else R.string.d_play)
        playing -> s(R.string.d_pause_voice_message)
        else -> s(R.string.d_play_voice_message)
    }
    val motion = !LocalStore.current.power.reduceMotion
    val phase = animateFloatAsState(if (playing) 1f else 0f,
        if (motion) tween(300, easing = LinearEasing) else snap(), label = "playback")
    val contours = remember { PlaybackContours() }
    val paint = remember(color) { android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply { this.color = color.toArgb() } }
    Canvas(modifier.semantics { contentDescription = label }) {
        val p = phase.value
        val time = p * 500f
        val angle = when {
            playing && time < 384f -> 95f * EaseBoth.transform(time / 384f)
            playing -> 95f - 5f * EaseBoth.transform(((time - 384f) / 100f).coerceAtMost(1f))
            time < 100f -> -5f * EaseBoth.transform(time / 100f)
            else -> -5f + 95f * EaseBoth.transform(((time - 100f) / 384f).coerceAtMost(1f))
        }
        val path = contours.at(time + if (playing) 100 else 0, density)
        val canvas = drawContext.canvas.nativeCanvas
        canvas.save()
        canvas.translate(center.x + (1f - p) * density, center.y)
        canvas.rotate(angle)
        canvas.drawPath(path, paint)
        canvas.scale(1f, -1f)
        canvas.drawPath(path, paint)
        canvas.restore()
    }
}
