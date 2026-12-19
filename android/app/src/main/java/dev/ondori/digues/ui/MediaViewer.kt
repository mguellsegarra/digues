package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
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
import android.view.TextureView
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.*
import androidx.compose.foundation.pager.*
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import dev.ondori.digues.media.*
import kotlin.math.*

@Composable
internal fun rememberPlayback(onEnd: () -> Unit = {}): Playback {
    val store = LocalStore.current
    val callback by rememberUpdatedState(onEnd)
    val player = remember(store.accountId) { Playback(store) { callback() } }
    DisposableEffect(player) { onDispose { player.stop() } }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { player.pause() }
    LaunchedEffect(player.playing) {
        while (player.playing) {
            player.tick()
            delay(if (player.file?.video == true) 33 else 83)
        }
    }
    return player
}

@Composable
private fun VideoSurface(player: Playback, modifier: Modifier) {
    AndroidView(factory = { TextureView(it).also(player::attach) }, modifier = modifier,
        onRelease = player::detach)
}

@Composable
internal fun InlineVideo(file: MediaFile, stop: () -> Unit) {
    val player = rememberPlayback(stop)
    LaunchedEffect(file) { player.open(file) }
    val store = LocalStore.current
    LaunchedEffect(player.failed) {
        if (player.failed == file) {
            store.error = R.string.d_video_unavailable
            stop()
        }
    }
    Box(Modifier.fillMaxSize()) {
        VideoSurface(player, Modifier.fillMaxSize().graphicsLayer { alpha = if (player.firstFrame) 1f else 0f })
        PlaybackControl(player.playing,
            Modifier.align(Alignment.BottomStart).padding(5.dp).background(Color.Black.copy(.35f), CircleShape),
            Color.White, onClick = player::toggle)
        PlaybackLine(player, Modifier.align(Alignment.BottomCenter).fillMaxWidth())
    }
}

@Composable
internal fun PlaybackLine(player: Playback, modifier: Modifier = Modifier) {
    val tint = accent
    Canvas(modifier.height(2.dp)) {
        drawRect(tint.copy(.18f))
        drawRect(tint, size = Size(size.width * player.progress, size.height))
    }
}

@Composable
internal fun MediaViewer(gallery: Gallery, dismiss: () -> Unit) {
    DarkSurfaceBars()
    val items = gallery.items
    val store = LocalStore.current
    val pager = rememberPagerState(initialPage = gallery.index) { items.size }
    val item = items[pager.currentPage]
    val save = rememberSave(item)
    val player = rememberPlayback()
    val scope = rememberCoroutineScope()
    val opening = remember { Animatable(if (store.power.reduceMotion) 1f else 0f) }
    val returning = remember { Animatable(0f) }
    val flight = remember { derivedStateOf { opening.value * (1f - returning.value) } }
    var closing by remember { mutableStateOf(false) }
    var chrome by remember { mutableStateOf(true) }
    var zoomed by remember { mutableStateOf(false) }
    var drag by remember { mutableFloatStateOf(0f) }
    var pulling by remember { mutableStateOf(false) }
    val offset by animateFloatAsState(drag, if (pulling || store.power.reduceMotion) snap() else tween(250, easing = ZoomEase), label = "pull")
    val close: () -> Unit = {
        if (!closing) {
            closing = true
            player.pause()
        }
    }
    BackHandler(onBack = close)
    LaunchedEffect(closing) {
        if (closing) {
            if (!store.power.reduceMotion) returning.animateTo(1f, tween(ViewerDuration, easing = ViewerEase))
            dismiss()
        } else if (opening.value < 1f) opening.animateTo(1f, tween(ViewerDuration, easing = ViewerEase))
    }
    LaunchedEffect(item) {
        zoomed = false
        if (item.file.video) player.open(item.file, store.power.videos) else player.stop()
        if (store.power.preload) withContext(Dispatchers.IO) {
            for (i in listOf(pager.currentPage - 1, pager.currentPage + 1)) {
                items.getOrNull(i)?.let { MediaCache.thumbnail(it.file, 800) }
            }
        }
    }
    BoxWithConstraints(Modifier.fillMaxSize().overlayInput().onSizeChanged { drag = 0f }) {
        val screenWidth = constraints.maxWidth.toFloat()
        val anchors = LocalMediaAnchors.current
        val inFlight by remember { derivedStateOf { flight.value < 1f } }
        val transition = remember(item, anchors, inFlight) {
            if (!inFlight || anchors == null || zoomed) null else {
                val anchor = anchors.items[MessageKey(item.file.account, item.message.id)]
                val bitmap = MediaCache.preview(item.file, 2048)
                if (anchor?.coordinates?.isAttached == true && bitmap != null) anchor to bitmap else null
            }
        }
        Box(Modifier.matchParentSize().graphicsLayer {
            alpha = flight.value * viewerDragOpacity(screenWidth, offset)
        }.background(Color.Black))
        HorizontalPager(pager, Modifier.fillMaxSize().graphicsLayer {
            translationY = offset
            alpha = if (transition == null) flight.value else 0f
        }.viewerDismiss(!zoomed && !closing && !inFlight, move = {
            pulling = true
            drag = it
        }, release = { commit ->
            pulling = false
            if (commit) close() else drag = 0f
        }), pageSpacing = 30.dp, userScrollEnabled = !zoomed && !closing && !inFlight,
            flingBehavior = PagerDefaults.flingBehavior(pager, snapAnimationSpec = tween(250, easing = ZoomEase),
                snapPositionalThreshold = 1f / 3),
            key = { items[it].message.id }) { page ->
            val data = items[page]
            ZoomPage(data.file, player.takeIf { page == pager.currentPage && data.file.video },
                { if (page == pager.currentPage) zoomed = it },
                open = { store.action { store.offerFile(data, open = true) } }) { direction ->
                val next = pager.targetPage + direction
                if (direction == 0 || next !in items.indices) chrome = !chrome
                else scope.launch { pager.animateScrollToPage(next, animationSpec = tween(250, easing = ZoomEase)) }
            }
        }
        if (transition != null && anchors != null) {
            val fromFullScreen = closing && opening.value == 1f
            ViewerFlight(anchors, transition.first, transition.second, item.file.size.ratio, Modifier.matchParentSize(),
                closing = fromFullScreen, progress = { if (fromFullScreen) returning.value else flight.value }, offset = { offset })
        }
        if (chrome && !pulling) {
            Box(Modifier.matchParentSize().graphicsLayer { alpha = flight.value }) {
                Row(Modifier.fillMaxWidth().background(Brush.verticalGradient(listOf(Color.Black.copy(.72f), Color.Transparent)))
                    .statusBarsPadding().padding(horizontal = 4.dp, vertical = 5.dp), verticalAlignment = Alignment.CenterVertically) {
                    Tool(Icons.AutoMirrored.Outlined.ArrowBack, R.string.d_close, tint = Color.White, onClick = close)
                    Column(Modifier.weight(1f)) {
                        Text(item.message.senderName, maxLines = 1, overflow = TextOverflow.Ellipsis, color = Color.White,
                            fontSize = 17.sp, fontWeight = FontWeight.Medium)
                        GalleryDate(item.message.timestamp, pager.currentPage + 1, items.size)
                    }
                    Tool(Icons.Outlined.FileDownload, R.string.d_save, tint = Color.White, onClick = save)
                    Tool(Icons.Outlined.Share, R.string.d_share, tint = Color.White) { store.action { store.offerFile(item) } }
                }
                Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth()
                    .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(.8f))))
                    .navigationBarsPadding().padding(12.dp)) {
                    item.caption?.takeIf { it.displayed.isNotBlank() }?.let { body ->
                        key(item.file.account, item.message.id) {
                            Box(Modifier.fillMaxWidth().heightIn(max = 168.dp)
                                .verticalScroll(rememberScrollState()).padding(6.dp)) {
                                MediaCaption(item.message, body)
                            }
                        }
                    }
                    if (item.file.video && player.failed != item.file) VideoControls(player)
                }
            }
        }
    }
}

@Composable
private fun GalleryDate(timestamp: Long, index: Int, count: Int) {
    val locale = appLocale()
    val moment = remember(timestamp, locale) { ReceiptMoment.of(timestamp, locale, numericDate = true) }
    val date = when {
        moment.today -> s(R.string.d_today_at_arg, moment.time)
        moment.yesterday -> s(R.string.d_yesterday_at_arg, moment.time)
        else -> moment.date
    }
    val tint = Color.White.copy(.8f)
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(date, Modifier.weight(1f, fill = false), color = tint, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(" · ", color = tint, fontSize = 13.sp, maxLines = 1)
        Text("$index / $count", color = tint, fontSize = 13.sp, maxLines = 1)
    }
}

@Composable
internal fun ZoomPage(file: MediaFile, player: Playback?, onZoom: (Boolean) -> Unit,
                      open: (() -> Unit)? = null, step: (Int) -> Unit) {
    var failed by remember(file) { mutableStateOf(false) }
    var attempt by remember(file) { mutableIntStateOf(0) }
    val browse = LocalStore.current.options.tapEdges
    val ratio = file.size.ratio
    val zoom = remember(file) { ViewerZoom(ratio) }
    var skipped by remember(file) { mutableStateOf<SkipFeedback?>(null) }
    Box(Modifier.fillMaxSize().viewerGestures(zoom, browse, LocalStore.current.power.reduceMotion,
        onZoom, step, player != null && player.duration > 15_000) { x, width ->
        if (player == null || player.file != file) return@viewerGestures false
        val from = player.position
        val to = videoSkip(x, width, from, player.duration) ?: return@viewerGestures false
        if (to != from) {
            player.seekTo(to)
            skipped = SkipFeedback(to < from)
        }
        true
    }, contentAlignment = Alignment.Center) {
        Box(Modifier.aspectRatio(ratio).graphicsLayer {
            scaleX = zoom.scale
            scaleY = zoom.scale
            translationX = zoom.translation.x
            translationY = zoom.translation.y
        }) {
            key(file, attempt) {
                MediaImage(file, Modifier.matchParentSize(), max = 2048, crop = false, unavailable = { failed = true })
            }
            if (player != null && player.file == file) {
                VideoSurface(player, Modifier.matchParentSize().graphicsLayer { alpha = if (player.firstFrame) 1f else 0f })
            }
        }
        if (failed || player?.failed == file) {
            MediaUnavailable(file.video, open) {
                failed = false
                attempt++
                if (file.video) player?.open(file)
            }
        }
        skipped?.let { feedback -> key(feedback) {
            SkipIndicator(feedback, Modifier.matchParentSize()) { if (feedback === skipped) skipped = null }
        } }
    }
}

@Composable
internal fun MediaUnavailable(video: Boolean, open: (() -> Unit)? = null, retry: () -> Unit) {
    Column(Modifier.background(Color.Black.copy(.76f), androidx.compose.foundation.shape.RoundedCornerShape(18.dp))
        .padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(Icons.Outlined.WarningAmber, contentDescription = null, modifier = Modifier.size(36.dp), tint = Color.White.copy(.65f))
        Text(s(if (video) R.string.d_video_unavailable else R.string.d_photo_unavailable), Modifier.padding(vertical = 8.dp),
            color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.Medium)
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            if (open != null) TextButton(onClick = open) { Text(s(R.string.d_open), color = Color.White) }
            TextButton(onClick = retry) { Text(s(R.string.d_retry), color = accentOnBlack) }
        }
    }
}
