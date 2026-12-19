// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import androidx.annotation.RawRes
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.automirrored.outlined.StickyNote2
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.Icon
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import dev.ondori.digues.R
import kotlin.math.roundToInt

private enum class InputKey(val label: Int, val fallback: ImageVector) {
    Smile(R.string.d_emoji, Icons.Outlined.SentimentSatisfiedAlt),
    Sticker(R.string.d_stickers, Icons.AutoMirrored.Outlined.StickyNote2),
    Gif(R.string.d_gifs, Icons.Outlined.GifBox),
    Keyboard(R.string.d_show_keyboard, Icons.Outlined.Keyboard)
}

private enum class KeyChange(val from: InputKey, val to: InputKey, @param:RawRes val resource: Int) {
    StickerKeyboard(InputKey.Sticker, InputKey.Keyboard, R.raw.sticker_to_keyboard),
    SmileKeyboard(InputKey.Smile, InputKey.Keyboard, R.raw.smile_to_keyboard),
    KeyboardSticker(InputKey.Keyboard, InputKey.Sticker, R.raw.keyboard_to_sticker),
    KeyboardGif(InputKey.Keyboard, InputKey.Gif, R.raw.keyboard_to_gif),
    KeyboardSmile(InputKey.Keyboard, InputKey.Smile, R.raw.keyboard_to_smile),
    GifKeyboard(InputKey.Gif, InputKey.Keyboard, R.raw.gif_to_keyboard),
    GifSmile(InputKey.Gif, InputKey.Smile, R.raw.gif_to_smile),
    SmileGif(InputKey.Smile, InputKey.Gif, R.raw.smile_to_gif),
    SmileSticker(InputKey.Smile, InputKey.Sticker, R.raw.smile_to_sticker),
    StickerSmile(InputKey.Sticker, InputKey.Smile, R.raw.sticker_to_smile)
}

internal val composerClips = KeyChange.entries.map { it.resource } + R.raw.voice_and_video

@Composable
internal fun EmojiKey(open: Boolean, page: Int, click: () -> Unit) {
    val target = when {
        open -> InputKey.Keyboard
        page == 1 -> InputKey.Gif
        page == 2 -> InputKey.Sticker
        else -> InputKey.Smile
    }
    val motion = !LocalStore.current.power.reduceMotion
    var previous by remember { mutableStateOf(target) }
    val change = remember(target, motion) {
        if (motion) KeyChange.entries.firstOrNull { it.from == previous && it.to == target } else null
    }
    val still = change ?: KeyChange.entries.first { it.from == target }
    val label = s(target.label)
    val clip = TabIcon.clip(still.resource)
    val t = remember(target, motion) { Animatable(0f) }
    LaunchedEffect(target, motion) {
        previous = target
        if (change != null && clip != null) t.animateTo(1f, tween(clip.duration.roundToInt(), easing = LinearEasing))
    }
    Box(Modifier.width(51.dp).height(44.dp).clip(CircleShape).clickable(role = Role.Button, onClick = click)
        .semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
        if (clip == null) Icon(target.fallback, null, Modifier.size(28.dp), tint = secondary)
        else TintedMotion(clip, secondary, Modifier.size(29.dp)) { t.value }
    }
}

@Composable
internal fun PaperclipKey(enabled: Boolean, click: () -> Unit) {
    Box(Modifier.size(44.dp).clip(CircleShape).clickable(enabled, role = Role.Button, onClick = click),
        contentAlignment = Alignment.Center) {
        Icon(artworkPainter(R.drawable.composer_attach, Icons.Outlined.AttachFile), s(R.string.d_attach),
            Modifier.size(24.dp), tint = secondary)
    }
}

internal fun composerButtonTween(toRecord: Boolean): TweenSpec<Float> =
    if (toRecord) tween(150, easing = ViewerEase) else tween(220, easing = EaseOut)

@Composable
internal fun SendGlyph(icon: ImageVector, label: Int, fromInput: Boolean) {
    val motion = !LocalStore.current.power.reduceMotion
    val send = icon == Icons.AutoMirrored.Outlined.Send
    val flight = remember { Animatable(1f) }
    var priorSend by remember { mutableStateOf(send) }
    LaunchedEffect(send, motion) {
        if (send && !priorSend && fromInput && motion) {
            priorSend = true
            flight.snapTo(0f)
            flight.animateTo(1f, tween(320, easing = EaseOut))
        } else {
            priorSend = send
            flight.snapTo(1f)
        }
    }
    val description = s(label)
    AnimatedContent(icon, Modifier.size(38.dp).clip(CircleShape).wrapContentSize().semantics { contentDescription = description },
        contentAlignment = Alignment.Center, transitionSpec = {
            if (!motion) EnterTransition.None togetherWith ExitTransition.None
            else {
                val timing = composerButtonTween(targetState == Icons.Outlined.Mic || targetState == Icons.Outlined.RecordVoiceOver)
                (scaleIn(timing, initialScale = .1f) + fadeIn(timing))
                    .togetherWith(scaleOut(timing, targetScale = .1f) + fadeOut(timing))
            }
        }, label = "voice or send") { symbol ->
        val mic = if (symbol == Icons.Outlined.Mic) TabIcon.clip(R.raw.voice_and_video) else null
        if (mic != null) TintedMotion(mic, colors.onPrimary, Modifier.size(24.dp)) { .5f }
        else Icon(symbol, null, Modifier.size(24.dp).graphicsLayer {
            if (symbol == Icons.AutoMirrored.Outlined.Send) {
                val remaining = 1f - flight.value
                translationX = -24.dp.toPx() * remaining
                translationY = 24.dp.toPx() * remaining
                scaleX = 1f - .65f * remaining
                scaleY = scaleX
                rotationZ = -38f + 60f * remaining
            }
        }, tint = colors.onPrimary)
    }
}
