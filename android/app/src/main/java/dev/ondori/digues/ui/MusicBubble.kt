// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 1.3.x.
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
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.ChatController
import dev.ondori.digues.R
import dev.ondori.digues.core.ChatMessage
import dev.ondori.digues.domain.Music
import dev.ondori.digues.media.MediaFile
import dev.ondori.digues.media.Playback

@Composable
internal fun MusicBubble(
    c: ChatController, m: ChatMessage, file: MediaFile, audio: AudioQueue?, player: Playback?,
    inlineStamp: Boolean, stamp: MessageStamp, tone: Color, glyph: Color
) {
    val hold = { c.focused = m }
    val active = player != null
    val reduced = c.store.power.reduceMotion || !LocalAnimateMedia.current
    val title = file.music?.title ?: m.fileName ?: s(R.string.d_audio)
    val artist = file.music?.artist ?: m.fileName?.takeIf { it != title } ?: fileSize(file.bytes).orEmpty()
    val mix = animateFloatAsState(if (active) 1f else 0f, if (reduced) snap() else tween(100, easing = LinearEasing),
        label = "audio seek bar")
    val area = if (audio == null) Modifier else Modifier.combinedClickable(onClick = { audio.play(m) },
        onLongClick = hold, interactionSource = null, indication = null)
    val duration = maxOf(file.durationMs, player?.duration ?: 0L)
    val elapsed by remember(player) { derivedStateOf { (player?.position ?: 0L) / 1000 } }
    Box {
        Row(Modifier.widthIn(min = 234.34.dp).width(IntrinsicSize.Max).then(area).padding(start = .67.dp, top = 3.dp)) {
            PlaybackGlyph(player?.playing == true, glyph, Modifier.padding(top = 2.dp).size(44.dp).background(tone, CircleShape))
            Column(Modifier.padding(start = 9.dp).weight(1f)) {
                Text(title, Modifier.padding(end = 15.dp), color = if (dark) tone else LocalContentColor.current,
                    fontSize = 16.sp, fontWeight = FontWeight.Medium, lineHeight = 22.sp, letterSpacing = 0.sp,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                Box(Modifier.fillMaxWidth().heightIn(min = 22.dp), contentAlignment = Alignment.CenterStart) {
                    Text(artist, Modifier.then(if (active) Modifier.clearAndSetSemantics { } else Modifier).graphicsLayer {
                        val t = mix.value
                        alpha = 1f - t
                        transformOrigin = TransformOrigin(0f, .5f)
                        scaleX = 1f - .3f * t
                        scaleY = scaleX
                    }, color = if (dark) stamp.label else LocalContentColor.current, fontSize = 15.sp, lineHeight = 22.sp, letterSpacing = 0.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (active || mix.value > 0f) {
                        val seek: ((Float) -> Unit)? = if (audio != null && active) { fraction -> audio.play(m, fraction) } else null
                        ScrubArea({ player?.progress ?: 0f }, hold, seek, inset = 12.dp) { input, current, pressed ->
                            val radius = animateFloatAsState(if (pressed) 8f else 6f,
                                if (reduced) snap() else tween(120, easing = LinearEasing), label = "audio thumb")
                            Canvas(Modifier.matchParentSize().then(input).graphicsLayer { alpha = mix.value }) {
                                val inset = minOf(12.dp.toPx(), center.x)
                                val left = Offset(inset, center.y)
                                val right = Offset(size.width - inset, center.y)
                                val thumb = Offset(left.x + (right.x - left.x) * current(), center.y)
                                val height = 2.dp.toPx()
                                drawLine(tone.copy(alpha = .32f), left, right, height, StrokeCap.Round)
                                drawLine(tone, left, thumb, height, StrokeCap.Round)
                                drawCircle(tone, radius.value.dp.toPx(), thumb)
                            }
                        }
                    }
                }
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    Text(Music.time(elapsed, (duration + 499) / 1000), fontSize = messageTimeSize, lineHeight = 17.sp,
                        letterSpacing = 0.sp, color = stamp.label, modifier = Modifier.weight(1f))
                    if (inlineStamp) MessageTime(m, Modifier.offset(y = 1.dp))
                }
            }
        }
        AttachmentMenu(c, m, stamp)
    }
}
