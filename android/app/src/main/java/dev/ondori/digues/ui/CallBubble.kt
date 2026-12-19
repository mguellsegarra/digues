// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
/*
 * This is the source code of Telegram for Android v. 1.3.x.
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Nikolai Kudashov, 2013-2018.
 */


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
import androidx.compose.material.icons.automirrored.outlined.CallMade
import androidx.compose.material.icons.automirrored.outlined.CallReceived
import android.icu.text.MeasureFormat
import android.icu.util.Measure
import android.icu.util.MeasureUnit
import java.util.Locale

@Composable
internal fun CallBubble(c: ChatController, m: ChatMessage, inkColor: Color) {
    val info = c.calls[m.id]
    val video = info?.hasVideo == true
    val outcome = info?.outcome(m.isOutgoing)
    val title = when (outcome) {
        CallOutcome.Missed -> s(if (video) R.string.d_missed_video_call else R.string.d_missed_call)
        CallOutcome.Cancelled -> s(if (video) R.string.d_cancelled_video_call else R.string.d_cancelled_call)
        CallOutcome.Outgoing -> s(if (video) R.string.d_outgoing_video_call else R.string.d_outgoing_call)
        CallOutcome.Incoming -> s(if (video) R.string.d_incoming_video_call else R.string.d_incoming_call)
        null -> m.text.substringBefore('\n').ifBlank { s(R.string.d_audio_call) }
    }
    val locale = appLocale()
    val duration = info?.state?.duration
    val subtitle = remember(locale, m.timestamp, duration) {
        val time = DisplayTime.time(m.timestamp, locale)
        if (duration != null && duration > 0) time + ", " + callDuration(duration, locale) else time
    }
    val ok = outcome != CallOutcome.Missed && outcome != CallOutcome.Cancelled
    val direction = if (m.isOutgoing) artworkPainter(R.drawable.chat_calls_outgoing, Icons.AutoMirrored.Outlined.CallMade)
        else artworkPainter(R.drawable.chat_calls_incoming, Icons.AutoMirrored.Outlined.CallReceived)
    val symbol = if (video) artworkPainter(R.drawable.chat_calls_video, Icons.Outlined.Videocam)
        else artworkPainter(R.drawable.chat_calls_voice, Icons.Outlined.Call)
    val action = messageAction
    Row(Modifier.width(234.5.dp).heightIn(min = 47.33.dp).padding(start = 3.dp, end = 2.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(title, fontWeight = FontWeight.Medium, color = inkColor, fontSize = 16.sp,
                lineHeight = 19.sp, letterSpacing = 0.sp)
            Row(Modifier.padding(top = 5.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(direction, null, Modifier.size(14.dp),
                    tint = if (!ok) Color(0xFFE95252) else if (m.isOutgoing) action else Color(0xFF28C76F))
                Text(subtitle, Modifier.padding(start = 5.dp), fontSize = 13.sp, lineHeight = 16.sp,
                    letterSpacing = 0.sp, color = inkColor.copy(.67f))
            }
        }
        Icon(symbol, s(if (video) R.string.d_video_call else R.string.d_audio_call), tint = action,
            modifier = Modifier.padding(start = 4.dp).size(28.dp))
    }
}

internal fun callDuration(seconds: Long, locale: Locale): String {
    val format = MeasureFormat.getInstance(locale, MeasureFormat.FormatWidth.WIDE)
    val label = when {
        seconds > 3600 -> {
            val hours = Measure(seconds / 3600, MeasureUnit.HOUR)
            val minutes = seconds % 3600 / 60
            if (minutes > 0) format.formatMeasures(hours, Measure(minutes, MeasureUnit.MINUTE))
            else format.formatMeasures(hours)
        }
        seconds > 60 -> format.formatMeasures(Measure(seconds / 60, MeasureUnit.MINUTE))
        else -> format.formatMeasures(Measure(seconds, MeasureUnit.SECOND))
    }
    return if (locale.language == "ja" || locale.language == "zh") label.filterNot { it.isWhitespace() } else label
}

@Composable
internal fun KeyComparison(result: MessageKeyComparison.Result?, close: () -> Unit) {
    var full by remember { mutableStateOf(false) }
    AlertDialog(onDismissRequest = close, containerColor = colors.surface,
        title = { Text(s(R.string.d_compare_message_keys), color = ink, fontSize = 20.sp, fontWeight = FontWeight.SemiBold) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally) {
                if (result == null) Text(s(R.string.d_encryption_keys_are_unavailable_for_this_chat))
                else {
                    Text(result.emojiCode, fontSize = 28.sp, lineHeight = 42.sp)
                    Text(s(R.string.d_ask_your_contact_to_open_compare_message_keys_compare_the_emojis_in_or_1f76be35),
                        Modifier.padding(top = 16.dp), fontSize = 15.sp)
                    TextButton({ full = !full }) { Text(s(R.string.d_full_fingerprints)) }
                    if (full) androidx.compose.foundation.text.selection.SelectionContainer {
                        Text(result.fingerprints.joinToString("\n\n"), fontSize = 13.sp,
                            fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace)
                    }
                }
            }
        }, confirmButton = { TextButton(close) { Text(s(R.string.d_ok)) } })
}
