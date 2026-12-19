// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 1.3.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


package dev.ondori.digues.ui

import androidx.compose.animation.core.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.R
import dev.ondori.digues.domain.VideoClock
import dev.ondori.digues.media.Playback
import kotlin.math.*

@Composable
internal fun VideoControls(player: Playback, modifier: Modifier = Modifier) {
    val speed = s(R.string.d_playback_speed)
    val total = player.duration / 1000
    val clock = remember(total) { VideoClock(total) }
    val density = LocalDensity.current
    val measure = rememberTextMeasurer()
    val timeStyle = LocalTextStyle.current.copy(fontSize = 14.sp, fontFeatureSettings = "tnum")
    val speedStyle = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Medium)
    val timeWidth = remember(measure, timeStyle, clock) {
        with(density) { measure.measure(clock.label(total), timeStyle, maxLines = 1).size.width.toDp() }
    }
    val speedWidth = remember(measure, speedStyle) {
        with(density) {
            val text = measure.measure(speedLabel(1.5f), speedStyle, maxLines = 1)
            max(60f, text.size.width.toDp().value + 17f).dp
        }
    }
    val time by remember(player) { derivedStateOf { player.position / 1000 } }
    BoxWithConstraints(modifier.fillMaxWidth()) {
        val stacked = maxWidth < 48.dp + 100.dp + 4.dp + timeWidth + speedWidth
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                PlaybackControl(player.playing, tint = Color.White, onClick = player::toggle)
                VideoTrack(player, Modifier.weight(1f).height(48.dp))
                if (!stacked) Text(clock.label(time), Modifier.padding(start = 4.dp).width(timeWidth),
                    color = Color.White, style = timeStyle, maxLines = 1)
                TextButton(player::faster, Modifier.semantics { contentDescription = speed }.width(speedWidth),
                    contentPadding = PaddingValues(horizontal = 8.dp)) {
                    Text(speedLabel(player.speed), color = Color.White, maxLines = 1, style = speedStyle)
                }
            }
            if (stacked) Text(clock.label(time), color = Color.White, style = timeStyle, textAlign = TextAlign.Center)
        }
    }
}

internal class VideoTrackGeometry(width: Int, val height: Int, density: Float) {
    private val thumb = ceil(24 * density).toInt()
    private val padding = ceil(2 * density).toInt()
    val start = padding + thumb / 2f
    val range = (width - 2 * padding - thumb).coerceAtLeast(1)
    private var thumbDx = 0

    fun offset(fraction: Float) = ceil(range * fraction).coerceIn(0f, range.toFloat())

    fun down(fraction: Float, x: Float): Float {
        val old = offset(fraction).toInt()
        val at = x - padding
        val addition = (height - thumb) / 2
        val hit = at >= old - addition && at <= old + thumb + addition
        val left = if (hit) old else (at.toInt() - thumb / 2).coerceIn(0, range)
        thumbDx = (at - left).toInt()
        return if (hit) fraction else left.toFloat() / range
    }

    fun move(x: Float) = (x - padding - thumbDx).toInt().coerceIn(0, range).toFloat() / range
}

@Composable
private fun VideoTrack(player: Playback, modifier: Modifier) {
    val media = player.file
    val label = s(R.string.d_playback_position)
    val reduced = LocalStore.current.power.reduceMotion
    var pressed by remember(media) { mutableStateOf(false) }
    val enlarge by animateFloatAsState(if (pressed) 1f else 0f, if (reduced) snap() else tween(115, easing = LinearEasing),
        label = "thumb")
    Spacer(modifier.semantics {
        contentDescription = label
        progressBarRangeInfo = ProgressBarRangeInfo(player.progress, 0f..1f)
        setProgress {
            val valid = it.isFinite() && media == player.file && player.duration > 0
            if (valid) player.seek(it)
            valid
        }
    }.pointerInput(player, media) {
        if (media == null) return@pointerInput
        awaitEachGesture {
            val first = awaitFirstDown()
            if (player.file != media || player.duration <= 0) return@awaitEachGesture
            val track = VideoTrackGeometry(size.width, size.height, density)
            var released = false
            first.consume()
            player.beginScrub()
            pressed = true
            try {
                val at = track.down(player.progress, first.position.x)
                if (at != player.progress) player.seek(at)
                while (true) {
                    val point = awaitPointerEvent().changes.singleOrNull() ?: break
                    if (point.id != first.id || point.isConsumed || player.file != media) break
                    point.consume()
                    if (point.position.x != point.previousPosition.x) player.seek(track.move(point.position.x))
                    if (!point.pressed) {
                        released = true
                        break
                    }
                }
            } finally {
                pressed = false
                if (player.file == media) player.endScrub(cancelled = !released)
            }
        }
    }.drawWithCache {
        val track = VideoTrackGeometry(size.width.toInt(), size.height.toInt(), density)
        val height = ceil(4 * density)
        val radius = ceil(6 * density)
        val expansion = ceil(8 * density) - radius
        val left = Offset(track.start, (size.height - height) / 2f)
        val corners = CornerRadius(height / 2)
        onDrawBehind {
            val width = track.offset(player.progress)
            drawRoundRect(Color(0x33FFFFFF), left, Size(track.range.toFloat(), height), corners)
            drawRoundRect(Color.White, left, Size(width, height), corners)
            drawCircle(Color.White, radius + expansion * enlarge, Offset(track.start + width, center.y))
        }
    })
}
