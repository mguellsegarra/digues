// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.*
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import com.google.zxing.RGBLuminanceSource
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import dev.ondori.digues.*
import dev.ondori.digues.R
import dev.ondori.digues.core.getChatSecurejoinQrCode
import dev.ondori.digues.domain.DeepLink
import dev.ondori.digues.media.offerFile
import java.io.File
import java.nio.file.Files
import kotlinx.coroutines.*

internal class InviteCode(val link: String, val image: Bitmap?)
internal class InviteFormats(val digues: InviteCode, val standard: InviteCode)

private fun Bitmap.addBadge(image: Bitmap) {
    val ink = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply { color = android.graphics.Color.WHITE }
    val scale = width / 240f
    val icon = RectF(102f, 102f, 138f, 138f)
    Canvas(this).apply {
        scale(scale, scale)
        drawRoundRect(98f, 98f, 142f, 142f, 12f, 12f, ink)
        clipPath(Path().apply { addRoundRect(icon, 8f, 8f, Path.Direction.CW) })
        drawBitmap(image, null, icon, ink)
    }
}

private fun Bitmap.readsAs(value: String, size: Int, pixels: IntArray): Boolean {
    val display = Bitmap.createScaledBitmap(this, size, size, false)
    display.getPixels(pixels, 0, size, 0, 0, size, size)
    if (display !== this) display.recycle()
    return readQr(RGBLuminanceSource(size, size, pixels)) == value
}

internal suspend fun renderInvites(context: android.content.Context, raw: String, side: Int): InviteFormats =
    withContext(Dispatchers.Default) {
        val artwork = warmTile(context, R.drawable.minai)?.asAndroidBitmap()
        val display = side.coerceIn(192, 1440)
        val pixels = IntArray(maxOf(display, 960) * maxOf(display, 960))
        suspend fun make(link: String, badge: Bitmap?): InviteCode {
            val level = if (badge == null) ErrorCorrectionLevel.M else ErrorCorrectionLevel.H
            // Rounding at 1× can change the width of the finder squares. Try a second grid before forcing a mask.
            for (pattern in -1..7) {
                for (width in intArrayOf(960, 900)) {
                    ensureActive()
                    val bitmap = qrBitmap(link, level, pattern.takeIf { it >= 0 }, width) ?: break
                    if (badge != null) bitmap.addBadge(badge)
                    if (bitmap.readsAs(link, 240, pixels) && bitmap.readsAs(link, display, pixels) &&
                        bitmap.readsAs(link, width, pixels)) return InviteCode(link, bitmap)
                    bitmap.recycle()
                }
            }
            if (badge != null) return make(link, null)
            return InviteCode(link, qrBitmap(link)?.takeIf { it.readsAs(link, display, pixels) })
        }
        InviteFormats(make(DeepLink.shareable(raw), artwork), make(raw, null))
    }

private suspend fun AppStore.shareCode(accountId: Long, bitmap: Bitmap) {
    val file = withContext(Dispatchers.IO) {
        File.createTempFile("share-$accountId-", ".png", app.cacheDir)
    }
    try {
        withContext(Dispatchers.IO) {
            file.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        }
        offerFile(accountId, file, "Digues.png", "image/png")
    } finally { withContext(Dispatchers.IO + NonCancellable) { Files.deleteIfExists(file.toPath()) } }
}

@Composable
private fun InvitePicker(standard: Boolean, enabled: Boolean, select: (Boolean) -> Unit) {
    val motion = !LocalStore.current.power.reduceMotion
    val pos by animateFloatAsState(if (standard) 1f else 0f, if (motion) tween(220, easing = EaseOut) else snap(),
        label = "invite format")
    val title = s(R.string.d_invite_format)
    val icon = rememberArtwork(R.drawable.minai)
    Box(Modifier.widthIn(max = 300.dp).fillMaxWidth().semantics { contentDescription = title }
        .background(secondary.copy(.12f), CircleShape).padding(3.dp)) {
        Spacer(Modifier.matchParentSize().graphicsLayer { translationX = pos * size.width / 2 }
            .wrapContentWidth(Alignment.Start).fillMaxWidth(.5f)
            .shadow(2.dp, CircleShape, ambientColor = Color.Black.copy(.14f), spotColor = Color.Black.copy(.12f))
            .background(colors.surface, CircleShape))
        Row(Modifier.fillMaxWidth().selectableGroup()) {
            for (option in listOf(false, true)) {
                val selected = option == standard
                val color = if (selected) ink else secondary
                Row(Modifier.weight(1f).clip(CircleShape).selectable(selected, enabled, Role.RadioButton) { select(option) }
                    .heightIn(min = 40.dp).padding(horizontal = 5.dp, vertical = 4.dp),
                    horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
                    verticalAlignment = Alignment.CenterVertically) {
                    if (option) Icon(Icons.Outlined.Link, null, Modifier.size(19.dp), tint = color)
                    else Box(Modifier.size(18.dp).clip(RoundedCornerShape(4.5.dp))) {
                        if (icon != null) Image(icon, null, Modifier.fillMaxSize())
                    }
                    Text(s(if (option) R.string.d_standard else R.string.d_digues), fontSize = 14.sp,
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                        color = color, textAlign = TextAlign.Center)
                }
            }
        }
    }
}

@Composable
internal fun InviteSheet(accountId: Long, chatId: Long? = null, close: () -> Unit) {
    val store = LocalStore.current
    val context = LocalContext.current
    val haptic = LocalHapticFeedback.current
    val profile = store.profile?.takeIf { it.id == accountId }
    val group = chatId?.let { store.dialogs?.takeIf { it.accountId == accountId }?.byId?.get(it)?.name }
    val name = if (chatId != null) group.orEmpty() else profile?.name.orEmpty()
    val side = with(LocalDensity.current) { 240.dp.roundToPx() }
    val formats = remember(accountId, chatId) { mutableStateOf<InviteFormats?>(null) }
    var standard by remember(accountId, chatId) { mutableStateOf(false) }
    var copies by remember(accountId, chatId, standard) { mutableIntStateOf(0) }
    LaunchedEffect(accountId, chatId) {
        val invite = optional { store.client.getChatSecurejoinQrCode(accountId, chatId) }
        val rendered = invite?.let { renderInvites(context, it, side) }
        ensureActive()
        if (store.accountId != accountId) return@LaunchedEffect
        if (rendered == null) {
            close()
            store.error = R.string.d_something_went_wrong
        } else formats.value = rendered
    }
    LaunchedEffect(copies, standard) {
        if (copies != 0) {
            delay(1500)
            copies = 0
        }
    }
    val current = formats.value?.let { if (standard) it.standard else it.digues }
    val value = current?.link
    val image = current?.image
    val ready = profile != null && value != null
    val message = when {
        value == null -> null
        standard -> value
        group != null -> s(R.string.d_join_arg_on_digues_arg, group, value)
        chatId == null -> s(R.string.d_chat_with_me_on_digues_arg, value)
        else -> value
    }
    Sheet(close) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Tool(Icons.Outlined.Close, R.string.d_close, onClick = close)
                Text(name, Modifier.weight(1f), color = ink, fontWeight = FontWeight.Medium, fontSize = 20.sp,
                    textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Tool(Icons.Outlined.Share, R.string.android_share_qr, enabled = ready && image != null) {
                    if (image != null) store.action { store.shareCode(accountId, image) }
                }
            }
            Spacer(Modifier.height(12.dp))
            InvitePicker(standard, ready) { standard = it }
            Spacer(Modifier.height(16.dp))
            val shape = RoundedCornerShape(12.dp)
            Box(Modifier.size(240.dp).clip(shape).background(Color.White)
                .border(.5.dp, Color.Black.copy(.12f), shape), contentAlignment = Alignment.Center) {
                when {
                    image != null -> Image(image.asImageBitmap(), s(R.string.d_qr_code), Modifier.fillMaxSize(),
                        filterQuality = FilterQuality.None)
                    value == null -> Busy()
                    else -> Text(s(R.string.android_qr_failed), Modifier.padding(16.dp),
                        color = Color(0xFF263440), fontSize = 16.sp)
                }
            }
            Box(Modifier.padding(horizontal = 24.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
                for (other in listOf(false, true)) {
                    val selected = standard == other
                    Text(s(if (other) R.string.android_invite_standard else R.string.android_invite_digues),
                        if (selected) Modifier else Modifier.graphicsLayer { alpha = 0f }.clearAndSetSemantics { },
                        textAlign = TextAlign.Center, fontSize = 14.sp, color = secondary)
                }
            }
            Spacer(Modifier.height(15.dp))
            Button(modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp), enabled = ready, shape = CircleShape,
                onClick = { if (message != null) store.action { if (store.accountId == accountId) context.shareText(message) } }) {
                Text(s(if (chatId == null) R.string.d_share_my_link else R.string.d_share_link),
                    fontWeight = FontWeight.Medium, fontSize = 16.sp, textAlign = TextAlign.Center)
            }
            Spacer(Modifier.height(6.dp))
            TextButton(onClick = {
                if (value != null && store.accountId == accountId) {
                    context.copyText(value)
                    copies++
                    haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                }
            }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp), enabled = ready,
                colors = ButtonDefaults.textButtonColors(containerColor = accent.copy(.12f))) {
                Icon(if (copies == 0) Icons.Outlined.ContentCopy else Icons.Outlined.Check, null, Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(s(when { copies != 0 -> R.string.d_copied; chatId == null -> R.string.d_copy_my_link; else -> R.string.d_copy_link }),
                    fontWeight = FontWeight.Medium, fontSize = 16.sp, textAlign = TextAlign.Center)
            }
            Spacer(Modifier.height(4.dp))
        }
    }
}
