package dev.ondori.digues.ui

import android.os.Build
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.SubcomposeLayout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

internal class Backdrop(val layer: GraphicsLayer, val blurred: Boolean = false) {
    var origin by mutableStateOf(Offset.Zero)
}

internal val LocalBackdrop = staticCompositionLocalOf<Backdrop?> { null }

@Composable
internal fun GlassSource(content: @Composable (Modifier) -> Unit) {
    val live = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !LocalStore.current.power.reduceMotion
    val layer = rememberGraphicsLayer()
    val backdrop = remember(layer, live) { if (live) Backdrop(layer) else null }
    val capture = remember(backdrop) {
        if (backdrop == null) Modifier else Modifier
            .onGloballyPositioned { backdrop.origin = it.positionInRoot() }
            .drawWithContent {
                layer.record { this@drawWithContent.drawContent() }
                drawLayer(layer)
            }
    }
    CompositionLocalProvider(LocalBackdrop provides backdrop) { content(capture) }
}

@Composable
internal fun ChatScaffold(
    modifier: Modifier,
    wallpaper: () -> WallpaperSample,
    top: @Composable ColumnScope.() -> Unit,
    bottom: @Composable ColumnScope.() -> Unit,
    body: @Composable BoxScope.(Dp, Dp) -> Unit
) {
    GlassSource { capture ->
        SubcomposeLayout(modifier) { bounds ->
            val loose = bounds.copy(minHeight = 0)
            val bar = subcompose("header") {
                Column(Modifier.fillMaxWidth(), content = top)
            }.single().measure(loose)
            val input = subcompose("composer") {
                Column(Modifier.fillMaxWidth(), content = bottom)
            }.single().measure(loose.copy(maxHeight = maxOf(0, bounds.maxHeight - bar.height)))
            val messages = subcompose("history") {
                Box(Modifier.fillMaxSize().then(capture).wallpaperFade(bar.height, input.height, wallpaper)) {
                    body(bar.height.toDp(), input.height.toDp())
                }
            }.single().measure(bounds)
            layout(bounds.maxWidth, bounds.maxHeight) {
                messages.place(0, 0)
                bar.place(0, 0)
                input.place(0, bounds.maxHeight - input.height)
            }
        }
    }
}

@Composable
internal fun glassTint(base: Color) = if (dark) lerp(base, Color.White, .055f) else base

@Composable
internal fun glassRim() = Color.White.copy(if (dark) .12f else .92f)

@Composable
internal fun GlassHeaderRow(modifier: Modifier, content: @Composable RowScope.() -> Unit) {
    val source = LocalBackdrop.current
    val band = if (source == null) null else {
        val layer = rememberGraphicsLayer()
        remember(layer) { Backdrop(layer, blurred = true) }
    }
    // A single, continuous sample covers all three pills, including their curved edges.
    val strip = if (source == null || band == null) Modifier else Modifier
        .onGloballyPositioned { band.origin = it.positionInRoot() }
        .glassBlur(source.layer, colors.surface, 8.dp, band.layer) { source.origin - band.origin }
    CompositionLocalProvider(LocalBackdrop provides band) {
        Row(modifier.then(strip), horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically, content = content)
    }
}

@Composable
internal fun GlassPanel(
    modifier: Modifier = Modifier,
    radius: Dp = 23.dp,
    clip: Boolean = true,
    content: @Composable BoxScope.() -> Unit
) {
    val shape = RoundedCornerShape(radius)
    val base = colors.surface
    val source = LocalBackdrop.current
    val fill = glassTint(base)
    val rim = glassRim()
    Box(modifier.shadow(2.dp, shape, clip = false, ambientColor = Color.Black.copy(.24f), spotColor = Color.Black.copy(.16f))
        .then(if (clip) Modifier.clip(shape) else Modifier).border(.6.dp, rim, shape)) {
        Box(Modifier.matchParentSize().clip(shape)) {
            if (source != null) {
                var origin by remember { mutableStateOf(Offset.Zero) }
                val frame = Modifier.matchParentSize().onGloballyPositioned { origin = it.positionInRoot() }
                Spacer(if (source.blurred) frame.drawBehind {
                    val offset = source.origin - origin
                    translate(offset.x, offset.y) { drawLayer(source.layer) }
                } else frame.glassBlur(source.layer, base, 8.dp) { source.origin - origin })
            }
            val opacity = if (source == null) .98f else if (dark) .88f else .83f
            Spacer(Modifier.matchParentSize().background(fill.copy(opacity)))
        }
        content()
    }
}

@Composable
internal fun PanelButton(
    icon: ImageVector, label: Int, modifier: Modifier = Modifier, tint: Color = ink,
    iconSize: Dp = 24.dp, enabled: Boolean = true, onClick: () -> Unit
) {
    Box(modifier.clickable(enabled = enabled, role = Role.Button, onClick = onClick), contentAlignment = Alignment.Center) {
        Icon(messageActionPainter(label, icon), s(label), Modifier.size(iconSize), tint = if (enabled) tint else secondary)
    }
}
