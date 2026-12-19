// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.content.Context
import androidx.annotation.RawRes
import androidx.compose.animation.core.*
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import com.airbnb.lottie.LottieComposition
import com.airbnb.lottie.LottieCompositionFactory
import com.airbnb.lottie.compose.LottieAnimation
import dev.ondori.digues.R
import kotlin.math.*

internal enum class TabIcon(@param:RawRes val resource: Int, @param:RawRes val reverse: Int? = null) {
    Chats(R.raw.tab_chats), Contacts(R.raw.tab_contacts), Settings(R.raw.tab_settings),
    Files(R.raw.tab_files, R.raw.tab_files_reverse), Gallery(R.raw.tab_gallery, R.raw.tab_gallery_reverse),
    Location(R.raw.tab_location, R.raw.tab_location_reverse), Poll(R.raw.tab_poll, R.raw.tab_poll_reverse);

    companion object {
        @Volatile private var clips: Map<Int, LottieComposition> = emptyMap()

        fun warm(context: Context) {
            clips = buildMap {
                for (id in TabIcon.entries.flatMap { listOfNotNull(it.resource, it.reverse) } + composerClips + brushClips +
                    listOf(R.raw.transcribe_in, R.raw.transcribe_out)) {
                    LottieCompositionFactory.fromRawResSync(context, id).value?.let { put(id, it) }
                }
            }
        }

        fun clip(@RawRes id: Int) = clips[id]
    }
}

@Composable
internal fun TabGlyph(icon: TabIcon, fallback: ImageVector, selected: Boolean, motion: Boolean, tint: Color) {
    val reverse = !selected && icon.reverse != null
    val clip = TabIcon.clip(if (reverse) requireNotNull(icon.reverse) else icon.resource)
    if (clip == null) {
        Icon(fallback, null, Modifier.size(24.dp), tint)
        return
    }
    val end = if (selected || reverse) 1f else 0f
    val progress = remember(icon) { Animatable(end) }
    var previous by remember(icon) { mutableStateOf(selected) }
    LaunchedEffect(icon, selected, motion) {
        if (previous == selected || !motion) {
            progress.snapTo(end)
        } else {
            if (icon.reverse != null) progress.snapTo(0f)
            val milliseconds = (clip.duration * abs(end - progress.value)).roundToInt()
            progress.animateTo(end, tween(milliseconds, easing = LinearEasing))
        }
        previous = selected
    }
    TintedMotion(clip, tint, Modifier.size(24.dp)) { progress.value }
}

@Composable
internal fun TintedMotion(clip: LottieComposition, tint: Color, modifier: Modifier, progress: () -> Float) {
    LottieAnimation(clip, progress = progress,
        modifier = modifier.graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
            .drawWithContent {
                drawContent()
                drawRect(tint, blendMode = BlendMode.SrcIn)
            })
}
