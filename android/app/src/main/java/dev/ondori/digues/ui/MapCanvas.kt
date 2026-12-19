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
import androidx.activity.compose.LocalActivity
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.gestures.*
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.isSpecified
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import kotlin.math.*

internal class MapCamera(initial: MapPosition) {
    var position by mutableStateOf(initial)
    var dragged by mutableStateOf(false)
    var touching by mutableStateOf(false)
    fun focus(point: Geo, zoom: Double = 15.0) {
        position = MapPosition(point, zoom)
        dragged = false
    }
}

private val nightMap = ColorFilter.colorMatrix(ColorMatrix(floatArrayOf(
    -.42f, -.23f, -.18f, 0f, 240f,
    -.21f, -.42f, -.18f, 0f, 245f,
    -.16f, -.18f, -.43f, 0f, 249f,
    0f, 0f, 0f, 1f, 0f
)))

@Composable
internal fun MapCanvas(
    account: Long, camera: MapCamera, modifier: Modifier, interactive: Boolean = false,
    choosing: Boolean = false, pin: Geo? = null, people: List<LocationPoint> = emptyList(),
    contacts: Map<Long, ContactInfo> = emptyMap(), tracks: Map<Long, List<LocationPoint>> = emptyMap(), cachedOnly: Boolean = false
) {
    val store = LocalStore.current
    val activity = LocalActivity.current
    val offline = cachedOnly || store.options.offline
    val memory = store.mapImages
    val density = LocalDensity.current
    val unit = with(density) { 250.dp.toPx().toDouble() }
    var bounds by remember { mutableStateOf(IntSize.Zero) }
    val color = accent
    val baseColor = if (dark) Color(0xFF243845) else Color(0xFFE2E9ED)
    val filter = if (dark) nightMap else null
    val position = camera.position
    val viewport = remember(position, bounds, unit) { position.visible(bounds.width, bounds.height, unit) }
    val gestures = if (!interactive) Modifier else Modifier.pointerInput(camera, unit) {
        detectTapGestures(onDoubleTap = { p ->
            camera.position = camera.position.move(0.0, 0.0, 2.0, p.x - size.width / 2.0, p.y - size.height / 2.0, unit)
            camera.dragged = true
        }, onTap = { p ->
            if (choosing) {
                camera.position = camera.position.move(size.width / 2.0 - p.x, size.height / 2.0 - p.y, 1.0, 0.0, 0.0, unit)
                camera.dragged = true
            }
        })
    }.pointerInput(camera, unit) {
        awaitEachGesture {
            awaitFirstDown(requireUnconsumed = false)
            var moving = false
            var pan = Offset.Zero
            var pinch = 1f
            do {
                val event = awaitPointerEvent()
                val scale = event.calculateZoom()
                val delta = event.calculatePan()
                pan += delta
                pinch *= scale
                if (!moving && (pan.getDistance() > viewConfiguration.touchSlop || abs(pinch - 1f) > .02f)) moving = true
                if (moving) {
                    camera.touching = true
                    camera.dragged = true
                    val focus = event.calculateCentroid()
                    if (focus.isSpecified && scale.isFinite() && scale > 0) camera.position = camera.position.move(
                        delta.x.toDouble(), delta.y.toDouble(), scale.toDouble(),
                        focus.x - size.width / 2.0, focus.y - size.height / 2.0, unit)
                    event.changes.forEach { it.consume() }
                }
            } while (event.changes.any { it.pressed })
            camera.touching = false
        }
    }
    Box(modifier.background(baseColor).onSizeChanged { bounds = it }.clipToBounds().then(gestures)) {
        val images = mutableMapOf<MapTile, ImageBitmap>()
        for (tile in viewport.map { it.tile }.distinct()) key(account, tile) {
            val bitmap by produceState(memory.warm(account, tile), account, tile, offline) {
                if (value == null) value = memory.load(account, tile, offline)
            }
            bitmap?.let { images[tile] = remember(it) { it.asImageBitmap() } }
        }
        val paths = remember(position, tracks, unit) {
            tracks.map { (id, points) ->
                val path = Path()
                points.forEachIndexed { index, point ->
                    val (x, y) = position.offset(point.geo, unit)
                    if (index == 0) path.moveTo(x, y) else path.lineTo(x, y)
                }
                id to path
            }
        }
        Canvas(Modifier.matchParentSize()) {
            for (rect in viewport) {
                val image = images[rect.tile] ?: continue
                drawImage(image, dstOffset = IntOffset(rect.x, rect.y), dstSize = IntSize(rect.width, rect.height),
                    colorFilter = filter, filterQuality = FilterQuality.Low)
            }
            for ((_, track) in paths) {
                drawContext.canvas.save()
                drawContext.canvas.translate(center.x, center.y)
                drawPath(track, color, style = Stroke(3.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
                drawContext.canvas.restore()
            }
        }
        for (person in people) key(person.contactId) {
            val (x, y) = position.offset(person.geo, unit)
            val contact = contacts[person.contactId]
            Box(Modifier.align(Alignment.Center).offset { IntOffset(x.roundToInt(), y.roundToInt()) }
                .size(44.dp).clip(CircleShape).background(Color.White),
                contentAlignment = Alignment.Center) {
                if (contact != null) Avatar(contact.displayName, contact.color, contact.profileImage, 39.dp)
                else Icon(Icons.Outlined.Person, null, tint = color)
            }
        }
        if (choosing || pin != null) {
            val (x, y) = if (choosing || pin == null) 0f to 0f else position.offset(pin, unit)
            val lift by animateDpAsState(if (camera.touching) 10.dp else 0.dp, spring(.74f, 660f), label = "pin")
            Box(Modifier.align(Alignment.Center).offset { IntOffset(x.roundToInt(), y.roundToInt()) }) {
                Canvas(Modifier.size(46.dp)) {
                    drawOval(Color.Black.copy(.21f), Offset(center.x - 6.dp.toPx(), center.y - 2.dp.toPx()),
                        androidx.compose.ui.geometry.Size(12.dp.toPx(), 5.dp.toPx()))
                }
                Box(Modifier.size(46.dp).offset { IntOffset(0, (-20.dp - lift).roundToPx()) }, contentAlignment = Alignment.Center) {
                    Spacer(Modifier.size(17.dp).offset(y = -4.dp).background(Color.White, CircleShape))
                    Icon(Icons.Outlined.LocationOn, null, Modifier.fillMaxSize(), color)
                }
            }
        }
        if (interactive) {
            Column(Modifier.align(Alignment.CenterEnd).padding(end = 11.dp)
                .clip(RoundedCornerShape(22.dp)).background(colors.surface.copy(.96f))) {
                for (step in listOf(1, -1)) Tool(if (step > 0) Icons.Outlined.Add else Icons.Outlined.Remove, R.string.d_zoom,
                    Modifier.size(43.dp), tint = ink) {
                    camera.position = position.copy(zoom = (position.zoom + step).coerceIn(1.0, 19.0))
                    camera.dragged = true
                }
            }
        }
        Text(s(R.string.android_map_credit), Modifier.align(Alignment.BottomEnd)
            .background(colors.surface.copy(.88f), RoundedCornerShape(topStart = 5.dp))
            .clickable { openExternal(store, activity, "https://www.openstreetmap.org/copyright") }
            .padding(horizontal = 5.dp, vertical = 2.dp), color = ink, fontSize = 10.sp, lineHeight = 12.sp)
    }
}
