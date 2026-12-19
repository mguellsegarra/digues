// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.unit.dp
import dev.ondori.digues.R

private val reply = ImageVector.Builder("Reply", 24.dp, 24.dp, 72f, 72f, autoMirror = true).apply {
    path(fill = SolidColor(Color.White)) {
        moveTo(29.5909903f, 46.4090097f)
        curveTo(30.427828f, 47.2458475f, 30.4676774f, 48.5778704f, 29.7105385f, 49.4618686f)
        lineTo(29.5909903f, 49.5909903f)
        curveTo(28.7123106f, 50.4696699f, 27.2876894f, 50.4696699f, 26.4090097f, 49.5909903f)
        lineTo(11.8232233f, 35.0052038f)
        curveTo(10.1634951f, 33.3454756f, 10.1634951f, 30.6545244f, 11.8232233f, 28.9947962f)
        lineTo(26.4090097f, 14.4090097f)
        curveTo(27.2876894f, 13.5303301f, 28.7123106f, 13.5303301f, 29.5909903f, 14.4090097f)
        curveTo(30.4696699f, 15.2876894f, 30.4696699f, 16.7123106f, 29.5909903f, 17.5909903f)
        lineTo(17.4314271f, 29.75f)
        lineTo(48.5f, 29.75f)
        curveTo(55.8177729f, 29.75f, 61.75f, 35.6822271f, 61.75f, 43f)
        lineTo(61.75f, 55f)
        curveTo(61.75f, 56.2426407f, 60.7426407f, 57.25f, 59.5f, 57.25f)
        curveTo(58.2573593f, 57.25f, 57.25f, 56.2426407f, 57.25f, 55f)
        lineTo(57.25f, 43f)
        curveTo(57.25f, 38.1675084f, 53.3324916f, 34.25f, 48.5f, 34.25f)
        lineTo(17.4314271f, 34.25f)
        lineTo(29.5909903f, 46.4090097f)
        close()
    }
}.build()

internal val messageGlyphs = mapOf(
    R.string.d_copy to R.drawable.msg_copy,
    R.string.d_forward to R.drawable.msg_forward,
    R.string.d_pin to R.drawable.msg_pin,
    R.string.d_unpin to R.drawable.msg_unpin,
    R.string.d_edit to R.drawable.msg_edit,
    R.string.d_delete to R.drawable.msg_delete,
    R.string.d_delete_chat to R.drawable.msg_delete,
    R.string.d_add_to_folder to R.drawable.msg_addfolder,
    R.string.d_remove_from_folder to R.drawable.msg_removefolder,
    R.string.d_mark_as_read to R.drawable.msg_markread,
    R.string.d_mark_as_unread to R.drawable.msg_markunread,
    R.string.d_archive to R.drawable.msg_archive,
    R.string.d_unarchive to R.drawable.msg_unarchive,
    R.string.d_mute_sound to R.drawable.msg_mute,
    R.string.d_turn_sound_on to R.drawable.msg_unmute,
    R.string.d_mute to R.drawable.input_notify_off,
    R.string.d_unmute to R.drawable.msg_notifications,
    R.string.d_select to R.drawable.msg_select,
    R.string.d_read_aloud to R.drawable.msg_voice_speaker,
    R.string.d_report to R.drawable.msg_report,
    R.string.d_message_save to R.drawable.msg_saved,
    R.string.d_message_info to R.drawable.msg_info,
    R.string.d_original_message to R.drawable.msg_view_file
)

@Composable
internal fun messageActionPainter(label: Int, fallback: ImageVector): Painter {
    if (label == R.string.d_reply) return rememberVectorPainter(reply)
    val id = messageGlyphs[label] ?: return rememberVectorPainter(fallback)
    return artworkPainter(id, fallback)
}
