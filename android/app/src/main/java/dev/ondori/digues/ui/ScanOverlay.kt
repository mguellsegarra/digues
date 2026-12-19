// Adapted from Telegram for Android (GPL-2.0-or-later), see NOTICE
package dev.ondori.digues.ui

import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import kotlinx.coroutines.launch
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.material.icons.outlined.FlashlightOn
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.R
import kotlin.math.*

internal class ScannedQr(
    val text: String, private val width: Int, private val height: Int, private val left: Float, private val top: Float,
    private val right: Float, private val bottom: Float
) {
    fun projected(viewWidth: Int, viewHeight: Int, density: Float, mirror: Boolean): RectF {
        val scale = max(viewWidth.toFloat() / width, viewHeight.toFloat() / height)
        val dx = (viewWidth - width * scale) * .5f
        val dy = (viewHeight - height * scale) * .5f
        val px = ceil(density * 25)
        val py = ceil(density * 15)
        fun x(value: Float) = (value * scale + dx) / viewWidth
        fun y(value: Float) = (value * scale + dy) / viewHeight
        val l = x(if (mirror) width - right else left) - px / viewWidth
        val r = x(if (mirror) width - left else right) + px / viewWidth
        return RectF(l.coerceIn(0f, .99f), (y(top) - py / viewHeight).coerceIn(0f, .99f),
            r.coerceIn(.01f, 1f), (y(bottom) + py / viewHeight).coerceIn(.01f, 1f))
    }
}

internal class ScanFrame(private val density: Float) {
    private val shade = Paint().apply { color = android.graphics.Color.BLACK }
    private val ink = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = android.graphics.Color.WHITE }
    private val corner = Path()
    private val arc = RectF()

    private fun around(x: Int, y: Int, radius: Int) = arc.apply {
        set((x - radius).toFloat(), (y - radius).toFloat(), (x + radius).toFloat(), (y + radius).toFloat())
    }

    fun draw(canvas: Canvas, width: Int, height: Int, open: Float, focus: RectF? = null, recognized: Float = 0f) {
        val scale = open.coerceIn(0f, 1f)
        val side = (min(width, height) / 1.5f).toInt()
        val left = (width - side) / 2f / width
        val top = (height - side) / 2f / height
        val right = (width + side) / 2f / width
        val bottom = (height + side) / 2f / height
        val sx = (width * (focus?.width() ?: (right - left))).toInt()
        val sy = (height * (focus?.height() ?: (bottom - top))).toInt()
        val cx = (width * (focus?.centerX() ?: ((left + right) * .5f))).toInt()
        val cy = (height * (focus?.centerY() ?: ((top + bottom) * .5f))).toInt()
        val w = (sx * (.5f + open * .5f)).toInt()
        val h = (sy * (.5f + open * .5f)).toInt()
        val x = cx - w / 2
        val y = cy - h / 2
        val ex = x + w
        val ey = y + h
        val dim = .5f + .25f * recognized
        shade.alpha = (255 * (1f - (1f - dim) * scale)).toInt()
        canvas.drawRect(0f, 0f, width.toFloat(), y.toFloat(), shade)
        canvas.drawRect(0f, ey.toFloat(), width.toFloat(), height.toFloat(), shade)
        canvas.drawRect(0f, y.toFloat(), x.toFloat(), ey.toFloat(), shade)
        canvas.drawRect(ex.toFloat(), y.toFloat(), width.toFloat(), ey.toFloat(), shade)
        shade.alpha = (255 * (1f - scale)).toInt()
        canvas.drawRect(x.toFloat(), y.toFloat(), ex.toFloat(), ey.toFloat(), shade)

        val line = (ceil(4 * density) * min(1f, 20 * scale)).toInt()
        if (line == 0) return
        val half = line / 2
        val short = min(w, h)
        val length = (short + min(1.2f, open.toDouble().pow(1.8f.toDouble()).toFloat()) * (ceil(20 * density) - short)).toInt()
        ink.alpha = (255 * scale).toInt()
        // Compute both inner centres before rounding. Reflecting an odd-width corner loses a pixel.
        val l = (x + line * 1.5f).toInt()
        val r = (ex - line * 1.5f).toInt()
        val t = (y + line * 1.5f).toInt()
        val b = (ey - line * 1.5f).toInt()
        corner.rewind()
        corner.arcTo(around(x, y + length, half), 0f, 180f)
        corner.arcTo(around(l, t, line * 2), 180f, 90f)
        corner.arcTo(around(x + length, y, half), 270f, 180f)
        corner.lineTo((x + half).toFloat(), (y + half).toFloat())
        corner.arcTo(around(l, t, line), 270f, -90f)
        corner.close()
        canvas.drawPath(corner, ink)

        corner.rewind()
        corner.arcTo(around(ex, y + length, half), 180f, -180f)
        corner.arcTo(around(r, t, line * 2), 0f, -90f)
        corner.arcTo(around(ex - length, y, half), 270f, -180f)
        corner.arcTo(around(r, t, line), 270f, 90f)
        corner.close()
        canvas.drawPath(corner, ink)

        corner.rewind()
        corner.arcTo(around(x, ey - length, half), 0f, -180f)
        corner.arcTo(around(l, b, line * 2), 180f, -90f)
        corner.arcTo(around(x + length, ey, half), 90f, -180f)
        corner.arcTo(around(l, b, line), 90f, 90f)
        corner.close()
        canvas.drawPath(corner, ink)

        corner.rewind()
        corner.arcTo(around(ex, ey - length, half), 180f, 180f)
        corner.arcTo(around(r, b, line * 2), 0f, 90f)
        corner.arcTo(around(ex - length, ey, half), 90f, 180f)
        corner.arcTo(around(r, b, line), 90f, -90f)
        corner.close()
        canvas.drawPath(corner, ink)
    }
}


@Composable
private fun ScanTool(image: Int, label: Int, checked: Boolean? = null, action: () -> Unit) {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val lit = checked == true || pressed
    val intensity by animateFloatAsState(if (lit) 68f else 34f,
        if (LocalStore.current.power.reduceMotion) snap() else tween(200, easing = DefaultEase), label = "scanner light")
    val touch = if (checked == null) Modifier.clickable(interaction, null, role = Role.Button, onClick = action)
        else Modifier.toggleable(checked, interaction, null, role = Role.Switch) { action() }
    Box(Modifier.size(60.dp).clip(CircleShape).background(Color.White.copy(intensity / 255f)).then(touch),
        contentAlignment = Alignment.Center) {
        val fallback = if (checked == null) Icons.Outlined.PhotoLibrary else Icons.Outlined.FlashlightOn
        Icon(artworkPainter(image, fallback), s(label), Modifier.size(40.dp), tint = Color.White)
    }
}

@Composable
internal fun ScanOverlay(
    controls: CameraControls, camera: Boolean, torch: Boolean, toggle: () -> Unit, close: () -> Unit, gallery: () -> Unit,
    code: ScannedQr?, finish: (ScannedQr) -> Unit
) {
    val density = LocalDensity.current
    val frame = remember(density) { ScanFrame(density.density) }
    val motion = !LocalStore.current.power.reduceMotion
    val progress = remember { Animatable(0f) }
    LaunchedEffect(controls.ready, motion) {
        if (controls.ready && motion) {
            progress.animateTo(1f, spring(dampingRatio = .8f, stiffness = 250f, visibilityThreshold = .0015f))
        } else progress.snapTo(if (controls.ready) 1f else 0f)
    }
    val detected by rememberUpdatedState(finish)
    val recognize = remember { Animatable(0f) }
    val bounds = remember { Animatable(0f) }
    val feedback = LocalHapticFeedback.current
    LaunchedEffect(code, motion) {
        recognize.snapTo(0f)
        bounds.snapTo(0f)
        if (code != null) {
            feedback.performHapticFeedback(HapticFeedbackType.Confirm)
            if (motion) {
                launch { bounds.animateTo(1f, spring(dampingRatio = 1f, stiffness = 500f)) }
                recognize.animateTo(1f, tween(300, easing = DefaultEase))
            }
            detected(code)
        }
    }
    val chrome = Modifier.graphicsLayer { alpha = 1f - recognize.value }
    val box = remember { RectF() }
    if (camera) androidx.compose.foundation.Canvas(Modifier.fillMaxSize()) {
        val width = size.width.toInt()
        val height = size.height.toInt()
        val target = code?.projected(width, height, density.density, controls.mirror)
        if (target != null) {
            val side = (min(width, height) / 1.5f).toInt()
            val l = (width - side) / 2f / width
            val t = (height - side) / 2f / height
            fun lerp(a: Float, b: Float) = a + bounds.value * (b - a)
            box.set(lerp(l, target.left), lerp(t, target.top), lerp(1 - l, target.right), lerp(1 - t, target.bottom))
        }
        drawIntoCanvas { frame.draw(it.nativeCanvas, width, height, progress.value, if (target != null) box else null, recognize.value) }
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val edge = minOf(maxWidth, maxHeight) / 1.5f
        val wide = maxWidth > maxHeight && maxWidth - edge > 160.dp
        val bottom = with(density) { WindowInsets.navigationBars.getBottom(this).toDp() }
        val room = (maxHeight - edge) / 2
        val barHeight = with(density) { WindowInsets.statusBars.getTop(this).toDp() } + 56.dp
        val tools: @Composable () -> Unit = {
            if (!camera || controls.identified) {
                ScanTool(R.drawable.qr_gallery, R.string.d_choose_qr_screenshot, action = gallery)
                if (controls.flash) ScanTool(R.drawable.qr_flashlight, R.string.d_flashlight, torch, toggle)
            }
        }
        if (wide) {
            Column(Modifier.align(Alignment.CenterEnd).navigationBarsPadding().padding(end = 22.dp).then(chrome),
                verticalArrangement = Arrangement.spacedBy(30.dp)) { tools() }
        } else {
            val top = minOf(maxHeight - bottom - 72.dp, room + edge + 80.dp).coerceAtLeast(0.dp)
            Row(Modifier.align(Alignment.TopCenter).padding(top = top).then(chrome),
                horizontalArrangement = Arrangement.spacedBy(70.dp)) { tools() }
        }
        val above = room > barHeight + 70.dp && !wide
        if (above) Box(Modifier.align(Alignment.TopCenter).height(room).padding(start = 36.dp, end = 36.dp, bottom = 30.dp),
            contentAlignment = Alignment.BottomCenter) {
            Text(s(R.string.d_scan_qr_code), chrome, color = Color.White, textAlign = TextAlign.Center, fontSize = 24.sp)
        }
        Row(Modifier.align(Alignment.TopStart).statusBarsPadding().padding(4.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Tool(Icons.AutoMirrored.Outlined.ArrowBack, R.string.d_back, tint = Color.White, onClick = close)
            if (!above && !wide) Text(s(R.string.d_scan_qr_code), Modifier.padding(horizontal = 10.dp).then(chrome), color = Color.White, fontSize = 19.sp)
        }
    }
}
