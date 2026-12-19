package dev.ondori.digues.ui

import androidx.compose.foundation.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.*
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
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ondori.digues.*
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import dev.ondori.digues.R
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import coil3.compose.AsyncImage
import coil3.request.ImageRequest
import androidx.compose.ui.graphics.painter.BitmapPainter
import com.airbnb.lottie.compose.LottieAnimation
import com.airbnb.lottie.compose.LottieConstants
import dev.ondori.digues.media.*
import java.io.File

internal val LocalAnimateMedia = compositionLocalOf { true }

@Composable
internal fun MediaImage(file: MediaFile, modifier: Modifier, max: Int = 800, crop: Boolean = true,
                        label: String? = null, animate: Boolean = if (file.type == "Sticker") LocalStore.current.power.stickers
                            else LocalStore.current.power.gifs, unavailable: (() -> Unit)? = null) {
    val fit = if (crop) ContentScale.Crop else ContentScale.Fit
    val play = animate && LocalAnimateMedia.current && LocalStore.current.foreground
    if (file.tgs) {
        key(file) {
            val composition by produceState(MediaCache.warmAnimation(file)) {
                if (value == null) {
                    value = MediaCache.animation(file)
                    if (value == null) unavailable?.invoke()
                }
            }
            val frame = if (label == null) modifier else modifier.semantics { contentDescription = label }
            LottieAnimation(composition, frame, isPlaying = play, iterations = LottieConstants.IterateForever)
        }
        return
    }
    var image by remember(file, max) { mutableStateOf(MediaCache.preview(file, max)) }
    var failed by remember(file, max) { mutableStateOf(false) }
    LaunchedEffect(file, max) {
        val result = MediaCache.thumbnail(file, max)
        ensureActive()
        if (result != null) image = result else failed = image == null && !file.video
    }
    Box(modifier, contentAlignment = Alignment.Center) {
        val animated = file.animated && play
        var animationFailed by remember(file, max, animated) { mutableStateOf(false) }
        if (animated) {
            val context = LocalContext.current
            val request = remember(context, file, max) {
                ImageRequest.Builder(context).data(File(file.path)).memoryCacheKey(file.key(max).toString())
                    .size(max, max).build()
            }
            val poster = remember(image) { image?.let { BitmapPainter(it.asImageBitmap()) } }
            AsyncImage(request, label, Modifier.matchParentSize(), placeholder = poster, error = poster, contentScale = fit,
                onError = { animationFailed = true }, onSuccess = { animationFailed = false })
        } else image?.let { bitmap ->
            if (!crop && file.type == "Sticker") StickerPoster(bitmap, label, Modifier.matchParentSize())
            else Image(bitmap.asImageBitmap(), label, Modifier.matchParentSize(), contentScale = fit)
        }
        if (failed && (!animated || animationFailed)) {
            if (unavailable != null) LaunchedEffect(file) { unavailable() }
            else Icon(Icons.Outlined.BrokenImage, s(R.string.d_photo_unavailable), tint = secondary)
        }
    }
}

@Composable
internal fun mediaLayout(c: ChatController, group: MessageGroup, available: Float): List<Tile> {
    val sticker = group.last.viewType == "Sticker"
    val files = group.messages.map { c.media[it.id] }
    val sizes = group.messages.mapIndexed { i, m -> files[i]?.size
        ?: if (m.viewType == "Video" && m.transferable && (m.dimensionsWidth <= 0 || m.dimensionsHeight <= 0))
            MediaSize(16, 9) else MediaSize(m.dimensionsWidth, m.dimensionsHeight) }
    return remember(sizes, sticker, available) {
        val width = minOf(if (sticker) 182f else 328f, available.coerceAtLeast(32f))
        val scale = sizes.singleOrNull()?.ratio
        if (scale != null) {
            val limit = if (sticker) 182f else 345f
            val w = minOf(width, limit * scale.coerceIn(.63f, 2.2f))
            listOf(Tile(0f, 0f, w, minOf(limit, w / scale.coerceIn(.63f, 2.2f))))
        } else MosaicLayout.tiles(sizes, width, width * 1.15f)
    }
}

@Composable
internal fun MediaTiles(c: ChatController, group: MessageGroup, layout: List<Tile>, overlayTime: Boolean) {
    val sticker = group.last.viewType == "Sticker"
    val files = group.messages.map { c.media[it.id] }
    val width = layout.maxOf { it.right }
    val height = layout.maxOf { it.bottom }
    Box(Modifier.size(width.dp, height.dp)
        .clip(RoundedCornerShape(if (sticker) 0.dp else 13.dp))) {
        group.messages.forEachIndexed { index, m ->
            key(m.id) {
                val tile = layout[index]
                val file = files[index]
                val inline = c.inlineVideo == m.id && file?.video == true
                Box(Modifier.offset(tile.x.dp, tile.y.dp).size(tile.width.dp, tile.height.dp)
                    .then(if (sticker) Modifier else Modifier.background(secondary.copy(.18f)))
                    .mediaAnchor(c.message(m.id), tile.cornerMask(width, height))
                    .combinedClickable(
                        onClickLabel = if (m.canDownload) m.downloadLabel() else null,
                        onClick = {
                            when {
                                m.transferable -> c.store.download(c.key, m, c::reload)
                                file == null -> c.store.error = if (m.viewType == "Video") R.string.d_video_unavailable else R.string.d_photo_unavailable
                                sticker -> c.inspectingSticker = m
                                else -> c.openMedia(m)
                            }
                        },
                        onDoubleClick = { if (c.canReact) c.react(m, "❤️") },
                        onLongClick = { c.focused = m }
                    ), contentAlignment = Alignment.Center) {
                    when {
                        m.transferable -> {
                            DownloadGlyph(m, Color.Black.copy(.44f), Modifier.size(48.dp))
                            val duration = if (m.duration > 0) DisplayTime.duration(m.duration / 1000L) else null
                            val bytes = fileSize(m.fileBytes)
                            val label = listOfNotNull(duration, bytes).joinToString(" · ")
                            if (label.isNotEmpty()) MediaLabel(label)
                        }
                        file == null -> Icon(Icons.Outlined.BrokenImage,
                            s(if (m.viewType == "Video") R.string.d_video_unavailable else R.string.d_photo_unavailable), tint = secondary)
                        else -> {
                            MediaImage(file, Modifier.matchParentSize(), crop = !sticker, label = m.preview(c.bodies[m.id]))
                            if (inline) InlineVideo(file) { c.inlineVideo = null }
                            if (file.video) {
                                if (!inline) IconButton(onClick = { c.inlineVideo = m.id }, enabled = c.canPlay,
                                    modifier = Modifier.background(Color.Black.copy(.44f), CircleShape).size(48.dp)) {
                                    PlaybackGlyph(false, Color.White, Modifier.size(32.dp))
                                }
                                MediaLabel(DisplayTime.duration(file.durationMs / 1000))
                            }
                        }
                    }
                    if (group.messages.size > 1 && c.selected.isNotEmpty()) {
                        val checked = m.id in c.selected
                        val label = m.preview(c.bodies[m.id])
                        Box(Modifier.matchParentSize().background(if (checked) accent.copy(.22f) else Color.Transparent)
                            .toggleable(checked, role = Role.Checkbox) { c.toggle(m.id) }
                            .semantics { contentDescription = label }) {
                            MessageCheck(checked, Modifier.align(Alignment.TopEnd).padding(7.dp))
                        }
                    }
                }
            }
        }
        if (overlayTime) MessageTime(group.last, Modifier.align(Alignment.BottomEnd).padding(4.dp)
            .background(Color.Black.copy(.46f), CircleShape).padding(horizontal = 7.dp, vertical = 2.dp), overMedia = true)
    }
}

@Composable
private fun BoxScope.MediaLabel(label: String) {
    Text(label, Modifier.align(Alignment.TopStart).padding(5.dp)
        .background(Color.Black.copy(.42f), CircleShape).padding(horizontal = 7.dp, vertical = 2.dp),
        fontSize = 12.sp, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
}

@Composable
internal fun fileSize(size: Long): String? {
    val context = LocalContext.current
    return remember(size, context) {
        size.takeIf { it > 0 }?.let { android.text.format.Formatter.formatShortFileSize(context, it) }
    }
}

@Composable
internal fun BoxScope.AttachmentMenu(c: ChatController, message: ChatMessage, stamp: MessageStamp) {
    val tap = if (c.preview) Modifier else Modifier.clip(CircleShape).clickable(role = Role.Button) { c.focused = message }
    Box(Modifier.align(Alignment.TopEnd).offset(x = 18.67.dp, y = if (message.viewType == "Audio") (-3.67).dp else (-4.67).dp).size(36.dp).then(tap),
        contentAlignment = Alignment.Center) {
        Icon(artworkPainter(R.drawable.msg_actions, Icons.Outlined.MoreVert), s(R.string.d_more),
            Modifier.size(24.dp), tint = stamp.label.copy(alpha = .58f))
    }
}

@Composable
internal fun FileBubble(
    c: ChatController, message: ChatMessage, file: MediaFile?, inlineStamp: Boolean, stamp: MessageStamp, available: Dp,
    style: Appearance
) {
    var sheet by remember(c.account, message.id, file) { mutableStateOf(false) }
    val item = file?.let { GalleryItem(message, it) }
    val bytes = fileSize(file?.bytes ?: message.fileBytes)
    val action = if (message.transferable) message.downloadLabel() else null
    val name = item?.name ?: message.fileName?.let(::safeName) ?: s(R.string.d_file)
    val extension = remember(name) {
        name.substringAfterLast('.', "").takeIf { it.length in 1..6 && it.all(Char::isLetterOrDigit) }?.uppercase()
    }
    val detail = when {
        message.downloadState == "Failure" || bytes == null -> action ?: s(R.string.d_file)
        extension != null -> "$bytes $extension"
        else -> bytes
    }
    val symbol = when (message.fileMime?.substringBefore('/')) {
        "audio" -> Icons.Outlined.AudioFile
        "image" -> Icons.Outlined.Image
        "video" -> Icons.Outlined.VideoFile
        "text" -> Icons.Outlined.Description
        else -> null
    }
    val tone = messageAction
    val glyph = if (message.isOutgoing && tone == Color.White) bubbleColor(true, style)
        else colors.onPrimary
    val titleSize = with(LocalDensity.current) { kotlin.math.ceil(15.sp.toPx()).toSp() }
    Box {
        Row(Modifier.width((available - 63.67.dp).coerceAtLeast(150.dp)).clip(RoundedCornerShape(10.dp)).combinedClickable(
            onLongClick = { c.focused = message }, onClickLabel = action.takeIf { message.canDownload }, onClick = {
                when {
                    message.transferable -> c.store.download(c.key, message, c::reload)
                    item != null -> sheet = true
                    else -> c.store.error = R.string.d_couldn_t_load_items
                }
            }).padding(start = .67.dp, top = 4.dp)) {
            if (message.transferable) DownloadGlyph(message, tone, Modifier.size(44.dp))
            else if (symbol == null) FileGlyph(glyph, tone, Modifier.size(44.dp))
            else Icon(symbol, s(R.string.d_file), Modifier.size(44.dp).background(tone, CircleShape).padding(10.dp), glyph)
            Column(Modifier.weight(1f).padding(start = 9.dp, top = 1.dp)) {
                Text(name, Modifier.padding(end = 15.dp), fontSize = titleSize, lineHeight = 24.sp, fontWeight = FontWeight.Medium,
                    color = if (dark) LocalContentColor.current else tone, letterSpacing = 0.sp,
                    maxLines = 2, overflow = TextOverflow.Ellipsis)
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom,
                    horizontalArrangement = Arrangement.SpaceBetween) {
                    Text(detail, fontSize = messageTimeSize, color = stamp.label, letterSpacing = 0.sp,
                        lineHeight = 16.sp, modifier = Modifier.weight(1f, fill = false)
                            .padding(end = 8.dp, bottom = if (inlineStamp) 9.dp else 0.dp))
                    if (inlineStamp) MessageTime(message)
                }
            }
        }
        AttachmentMenu(c, message, stamp)
    }
    if (sheet && item != null) {
        val save = rememberSave(item)
        Sheet({ sheet = false }) {
            Text(item.name, Modifier.padding(18.dp), fontSize = 18.sp, fontWeight = FontWeight.Medium)
            ActionRow(s(R.string.d_open), Icons.AutoMirrored.Outlined.OpenInNew) {
                sheet = false
                c.store.action { c.store.offerFile(item, true) }
            }
            ActionRow(s(R.string.d_save_as), Icons.Outlined.FileDownload, onClick = save)
            ActionRow(s(R.string.d_share), Icons.Outlined.Share) {
                sheet = false
                c.store.action { c.store.offerFile(item) }
            }
        }
    }
}

@Composable
internal fun rememberSave(item: GalleryItem): () -> Unit {
    val export = rememberFileExport()
    return { export(item) }
}

@Composable
internal fun rememberFileExport(): (GalleryItem) -> Unit {
    val store = LocalStore.current
    var current by remember(store.accountId) { mutableStateOf<GalleryItem?>(null) }
    val context = LocalContext.current
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val selected = current
        current = null
        val uri = result.data?.data
        if (result.resultCode == android.app.Activity.RESULT_OK && uri != null && selected != null &&
            store.accountId == selected.file.account) store.action(R.string.d_couldn_t_save) {
            store.app.saveFile(File(selected.file.path), uri)
        }
    }
    return { item ->
        if (item.file.account == store.accountId && current == null) {
            current = item
            try {
                launcher.launch(ActivityResultContracts.CreateDocument(item.mime).createIntent(context, item.name))
            } catch (_: android.content.ActivityNotFoundException) {
                current = null
                store.error = R.string.d_couldn_t_save
            }
        }
    }
}
