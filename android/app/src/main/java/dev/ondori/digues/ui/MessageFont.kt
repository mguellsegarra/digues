package dev.ondori.digues.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.sp
import kotlin.math.roundToInt

internal const val MessagePoints = 16
internal val MessageSizes = 12..30

internal class MessageType(points: Int) {
    private val factor = points.coerceIn(MessageSizes).toFloat() / MessagePoints
    fun size(design: Int) = (factor * design).sp

    val body = TextStyle(fontSize = size(MessagePoints), letterSpacing = 0.sp)
}

internal fun Density.systemMessageSize() = MessagePoints.sp.toDp().value.roundToInt().coerceIn(MessageSizes)
private val defaultType = MessageType(MessagePoints)
internal val LocalMessageType = staticCompositionLocalOf { defaultType }

// Platform and rich text can round nonlinear scale conversions differently. Fix only the message subtree at 1x.
internal fun Density.messageDensity(points: Int?) = if (points == null) this else Density(density, 1f)
internal fun Density.messagePixels(points: Int?) = with(messageDensity(points)) {
    (points?.coerceIn(MessageSizes) ?: MessagePoints).sp.toPx()
}

internal val messageStyle: TextStyle @Composable get() = LocalMessageType.current.body

@Composable
internal fun MessageFont(points: Int?, content: @Composable () -> Unit) {
    val base = LocalDensity.current
    if (points == null) content() else {
        val scale = remember(base) { base.messageDensity(points) }
        val type = remember(points) { MessageType(points) }
        CompositionLocalProvider(LocalDensity provides scale, LocalMessageType provides type, content = content)
    }
}
