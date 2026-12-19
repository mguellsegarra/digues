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
import android.graphics.BitmapFactory
import androidx.annotation.DrawableRes
import androidx.compose.ui.graphics.painter.BitmapPainter
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.platform.LocalConfiguration
import dev.ondori.digues.media.WallpaperDraft
import android.util.LruCache
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.draw.drawWithCache
import android.content.Context
import android.os.Build
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clipToBounds
import coil3.compose.AsyncImage
import coil3.imageLoader
import coil3.request.ImageRequest
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlin.math.*

internal val wallpaperArt = mapOf(
    "doodles" to R.drawable.wallpaper_doodles, "cats" to R.drawable.wallpaper_cats,
    "space" to R.drawable.wallpaper_space, "food" to R.drawable.wallpaper_food,
    "travel" to R.drawable.wallpaper_travel, "music" to R.drawable.wallpaper_music,
    "botanical" to R.drawable.wallpaper_botanical, "ocean" to R.drawable.wallpaper_ocean,
    "mediterranean" to R.drawable.wallpaper_mediterranean, "geometric" to R.drawable.wallpaper_geometric
)

internal val wallpaperPhotos = mapOf(
    "coffee" to R.drawable.wallpaper_coffee, "forest" to R.drawable.wallpaper_forest, "nebula" to R.drawable.wallpaper_nebula
)

private data class ArtworkKey(val resource: Int, val densityDpi: Int)

private val artwork = object : LruCache<ArtworkKey, ImageBitmap>(24 * 1024 * 1024) {
    override fun sizeOf(key: ArtworkKey, value: ImageBitmap) = value.asAndroidBitmap().allocationByteCount
}
private val artworkDecode = Mutex()

internal suspend fun warmArtwork(context: Context) {
    for (id in intArrayOf(R.drawable.minai_sprites, R.drawable.minai_sprites_dark, R.drawable.wallpaper_doodles,
        R.drawable.list_check, R.drawable.list_halfcheck, R.drawable.list_warning_sign,
        R.drawable.msg_check_s, R.drawable.msg_halfcheck, R.drawable.msg_halfcheck_s, R.drawable.msg_warning,
        R.drawable.profile_camera, R.drawable.composer_attach, R.drawable.qr_gallery, R.drawable.qr_flashlight,
        R.drawable.msg_add, R.drawable.msg_actions, R.drawable.msg_qr_scan, R.drawable.chat_calls_voice, R.drawable.chat_calls_video,
        R.drawable.chat_calls_incoming, R.drawable.chat_calls_outgoing, R.drawable.poll_right, R.drawable.poll_wrong)) warmTile(context, id)
    for (id in messageGlyphs.values) warmTile(context, id)
}

internal suspend fun warmTile(context: Context, @DrawableRes id: Int): ImageBitmap? {
    val key = ArtworkKey(id, context.resources.displayMetrics.densityDpi)
    return artwork[key] ?: withContext(Dispatchers.IO) {
        artworkDecode.withLock {
            artwork[key] ?: BitmapFactory.decodeResource(context.resources, id)?.let {
                if (id in wallpaperArt.values) it.extractAlpha() else it
            }?.asImageBitmap()?.also { artwork.put(key, it) }
        }
    }
}

@Composable
internal fun rememberArtwork(@DrawableRes id: Int): ImageBitmap? {
    val context = LocalContext.current
    val resource = ArtworkKey(id, LocalConfiguration.current.densityDpi)
    return key(resource) {
        val cached = remember(resource) { artwork[resource] }
        if (cached != null) cached else produceState<ImageBitmap?>(null, resource) {
            value = warmTile(context, id)
        }.value
    }
}

@Composable
internal fun artworkPainter(@DrawableRes id: Int, fallback: ImageVector) =
    rememberArtwork(id)?.let { remember(it) { BitmapPainter(it) } } ?: rememberVectorPainter(fallback)

internal val Appearance.tile get() =
    if (wallpaper == "pattern") R.drawable.wallpaper_doodles else wallpaperArt[wallpaper]

private fun Appearance.photo(context: Context, account: Long, preview: Boolean): ImageRequest? {
    val source = photoKey(account)?.source ?: return null
    val pixels = if (blurred && Build.VERSION.SDK_INT < 31) 48 else if (preview) 380 else 2080
    // Picked images are re-encoded to immutable UUID paths. An edit always gets a new file.
    return ImageRequest.Builder(context).data(source).size(pixels)
        .memoryCacheKey("wallpaper/$account/$source/$pixels").build()
}

internal suspend fun warmBackdrop(context: Context, account: Long, style: Appearance, night: Boolean) {
    if (style.wallpaper !in wallpaperPhotos && style.wallpaper != "photo") warmMesh(account, style.backdropColors(night))
    style.tile?.let { warmTile(context, it) }
    style.photoKey(account)?.let { key ->
        coroutineScope {
            launch { optional { WallpaperSamples.load(context, key) } }
            style.photo(context, account, false)?.let { context.imageLoader.execute(it) }
        }
    }
}

@Composable
internal fun ChatWallpaper(style: Appearance, modifier: Modifier = Modifier, night: Boolean = dark, preview: Boolean = false,
                           chat: ChatController? = null, draft: WallpaperDraft? = null, backdrop: ChatBackdrop? = null) {
    val context = LocalContext.current
    val account = LocalNav.current.accountId
    val photo = remember(context, style.wallpaper, style.image, style.blurred, preview, account, draft) {
        if (draft == null) style.photo(context, account, preview) else null
    }
    val shades = remember(style.topColor, style.bottomColor, style.backgroundColors, style.wallpaper, night) {
        style.backdropColors(night)
    }
    val tile = style.tile?.let { rememberArtwork(it) }
    val amount = style.intensity ?: if (night) -.40f else .50f
    val negative = style.tile != null && amount < 0
    val base = when {
        negative && shades == defaultMesh("nightBlue") -> Color(0xFF181117)
        negative -> Color.Black
        else -> Color(shades.first())
    }
    Box(modifier.fillMaxSize().clipToBounds().background(base)) {
        if (photo == null && draft == null) {
            val motion = backdrop?.motion ?: remember(account, shades) { MotionWallpaper(account, shades) }
            LaunchedEffect(motion, chat) { motion.show(chat) }
            val layer = if (negative || !preview) Modifier.graphicsLayer {
                compositingStrategy = CompositingStrategy.Offscreen
            } else Modifier
            Spacer(Modifier.matchParentSize().then(layer).drawWithCache {
                val period = if (preview) 128.dp.toPx() else 300.dp.toPx()
                val mask = tile?.let {
                    val shader = ImageShader(it, TileMode.Repeated, TileMode.Repeated)
                    shader.setLocalMatrix(android.graphics.Matrix().apply { setScale(period / it.width, period / it.width) })
                    ShaderBrush(shader)
                }
                val lines = ColorFilter.tint(Color(0xFF1A3326))
                onDrawBehind {
                    if (negative && mask == null) return@onDrawBehind
                    if (shades.size == 1) drawRect(Color(shades.first())) else motion.paint(this)
                    if (mask != null) {
                        if (negative) drawRect(mask, alpha = abs(amount).coerceIn(0f, 1f), blendMode = BlendMode.DstIn)
                        else drawRect(mask, alpha = min(.28f, amount * .28f), colorFilter = lines)
                    }
                }
            })
        }
        if (photo != null || draft != null) {
            val blur = if (style.blurred && Build.VERSION.SDK_INT >= 31) Modifier.blur(if (preview) 5.dp else 18.dp) else Modifier
            val frame = Modifier.matchParentSize().then(blur)
            if (draft != null) {
                val bitmap = remember(draft, style.blurred) { draft.image(style.blurred).asImageBitmap() }
                Image(bitmap, null, frame, contentScale = ContentScale.Crop)
            } else AsyncImage(photo, null, frame, contentScale = ContentScale.Crop)
            if (style.dimmed) Box(Modifier.matchParentSize().background(Color.Black.copy(.42f)))
        }
    }
}
