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
import dev.ondori.digues.R
import dev.ondori.digues.core.*
import dev.ondori.digues.domain.*
import kotlinx.coroutines.*
import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.*
import androidx.compose.ui.graphics.asImageBitmap
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.google.zxing.*
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import androidx.compose.ui.graphics.FilterQuality
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

internal fun Context.copyText(value: String) {
    getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText(null, value))
}

internal fun Context.shareText(value: String) {
    startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
        type = "text/plain"
        putExtra(Intent.EXTRA_TEXT, value)
    }, null))
}

internal fun Context.permissions() {
    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
}

internal suspend fun qrBitmap(
    code: String, correction: ErrorCorrectionLevel = ErrorCorrectionLevel.L, mask: Int? = null, side: Int = 900
): Bitmap? = withContext(Dispatchers.Default) {
    if (code.length !in 1..8192) return@withContext null
    optional {
        val hints = mutableMapOf(EncodeHintType.MARGIN to 4, EncodeHintType.CHARACTER_SET to "UTF-8",
            EncodeHintType.ERROR_CORRECTION to correction)
        if (mask != null) hints[EncodeHintType.QR_MASK_PATTERN] = mask
        val bits = QRCodeWriter().encode(code, BarcodeFormat.QR_CODE, side, side, hints)
        val pixels = IntArray(bits.width * bits.height) {
            if (bits[it % bits.width, it / bits.width]) 0xFF0D1D32.toInt() else android.graphics.Color.WHITE
        }
        Bitmap.createBitmap(bits.width, bits.height, Bitmap.Config.ARGB_8888).apply {
            setPixels(pixels, 0, width, 0, 0, width, height)
        }
    }
}

@Composable
internal fun QrImage(code: String, modifier: Modifier = Modifier) {
    key(code) {
        var bitmap by remember { mutableStateOf<Bitmap?>(null) }
        var loading by remember { mutableStateOf(true) }
        LaunchedEffect(code) {
            bitmap = qrBitmap(code)
            loading = false
        }
        Box(modifier.aspectRatio(1f).clip(RoundedCornerShape(16.dp)).background(Color.White),
            contentAlignment = Alignment.Center) {
            val value = bitmap
            when {
                value != null -> Image(value.asImageBitmap(), s(R.string.d_qr_code), Modifier.fillMaxSize(),
                    filterQuality = FilterQuality.None)
                loading -> Busy()
                else -> Text(s(R.string.android_qr_failed), Modifier.padding(16.dp), color = Color(0xFF263440), fontSize = 16.sp)
            }
        }
    }
}

internal fun readQr(source: LuminanceSource): String? = decodeQr(source)?.text

private fun decodeQr(source: LuminanceSource): com.google.zxing.Result? {
    val reader = QRCodeReader()
    return try {
        reader.decode(BinaryBitmap(HybridBinarizer(source)), mapOf(DecodeHintType.TRY_HARDER to true))
    } catch (_: ReaderException) {
        null
    } finally {
        reader.reset()
    }
}

private suspend fun readPicture(context: Context, uri: Uri): String? = withContext(Dispatchers.IO) {
    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
    while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize.coerceAtLeast(1) > 2048) {
        options.inSampleSize = options.inSampleSize.coerceAtLeast(1) * 2
    }
    options.inJustDecodeBounds = false
    val image = context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
        ?: return@withContext null
    val data = IntArray(image.width * image.height)
    image.getPixels(data, 0, image.width, 0, 0, image.width, image.height)
    val source = RGBLuminanceSource(image.width, image.height, data)
    image.recycle()
    readQr(source) ?: readQr(source.invert())
}

@Composable
internal fun rememberQrPicker(onResult: (String) -> Unit, pending: (Boolean) -> Unit = {}): () -> Unit {
    val context = LocalContext.current
    val store = LocalStore.current
    val account = store.accountId
    val result by rememberUpdatedState(onResult)
    val reading by rememberUpdatedState(pending)
    val scope = rememberCoroutineScope()
    var request by remember(account) { mutableStateOf<Job?>(null) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        request?.cancel()
        if (uri == null) reading(false)
        else request = scope.launch {
            val found = optional { readPicture(context, uri) }
            ensureActive()
            if (store.accountId != account) return@launch
            reading(false)
            if (found != null) result(found) else store.error = R.string.d_no_qr_code_found_in_that_image
        }
    }
    return {
        request?.cancel()
        reading(true)
        try {
            picker.launch("image/*")
        } catch (_: android.content.ActivityNotFoundException) {
            reading(false)
            store.error = R.string.d_no_qr_code_found_in_that_image
        }
    }
}

internal class LumaScanner(private val found: (ScannedQr) -> Unit) : ImageAnalysis.Analyzer {
    private var bytes = ByteArray(0)
    private var scanned = 0L

    override fun analyze(image: ImageProxy) {
        try {
            val timestamp = image.imageInfo.timestamp
            if (scanned != 0L && timestamp - scanned in 0..99_999_999L) return
            scanned = timestamp
            val plane = image.planes.firstOrNull() ?: return
            if (plane.pixelStride == 1) {
                read(plane.buffer, plane.rowStride, image.width, image.height, image.imageInfo.rotationDegrees)
            }
        } finally { image.close() }
    }

    fun read(buffer: ByteBuffer, stride: Int, width: Int, height: Int, rotation: Int) {
        val length = buffer.remaining()
        if (stride < width || minOf(width, height) < 48 || length < stride.toLong() * (height - 1) + width) return
        if (bytes.size < length) bytes = ByteArray(length)
        buffer.get(bytes, 0, length)
        val side = (minOf(width, height) / 1.5f).toInt()
        val left = (width - side) / 2
        val top = (height - side) / 2
        val source = PlanarYUVLuminanceSource(bytes, stride, height, left, top, side, side, false)
        val code = decodeQr(source) ?: decodeQr(source.invert()) ?: return
        val points = code.resultPoints?.takeIf { it.size >= 3 } ?: return
        val x0 = left + points.minOf { it.x }
        val y0 = top + points.minOf { it.y }
        val x1 = left + points.maxOf { it.x }
        val y1 = top + points.maxOf { it.y }
        val hit = when (rotation) {
            90 -> ScannedQr(code.text, height, width, height - y1, x0, height - y0, x1)
            180 -> ScannedQr(code.text, width, height, width - x1, height - y1, width - x0, height - y0)
            270 -> ScannedQr(code.text, height, width, y0, width - x1, y1, width - x0)
            else -> ScannedQr(code.text, width, height, x0, y0, x1, y1)
        }
        found(hit)
    }
}

@Composable
private fun rememberScanAnalysis(enabled: Boolean, onResult: (ScannedQr) -> Unit): ImageAnalysis {
    val context = LocalContext.current
    val result by rememberUpdatedState(onResult)
    val analysis = remember {
        val choice = androidx.camera.core.resolutionselector.ResolutionStrategy(
            android.util.Size(1280, 720),
            androidx.camera.core.resolutionselector.ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER)
        ImageAnalysis.Builder().setResolutionSelector(
            androidx.camera.core.resolutionselector.ResolutionSelector.Builder().setResolutionStrategy(choice).build()
        ).setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
    }
    DisposableEffect(analysis, enabled, context) {
        if (!enabled) return@DisposableEffect onDispose { }
        val executor = Executors.newSingleThreadExecutor()
        val main = ContextCompat.getMainExecutor(context)
        val active = AtomicBoolean(true)
        analysis.setAnalyzer(executor, LumaScanner { value ->
            main.execute { if (active.compareAndSet(true, false)) result(value) }
        })
        onDispose {
            active.set(false)
            analysis.clearAnalyzer()
            executor.shutdown()
        }
    }
    return analysis
}

@Composable
internal fun Scanner(close: () -> Unit, onResult: (String) -> Unit) {
    DarkSurfaceBars()
    val context = LocalContext.current
    val store = LocalStore.current
    val account = store.accountId
    fun permitted() = context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
    var access by remember { mutableStateOf(permitted()) }
    var requested by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(access) }
    var torch by remember { mutableStateOf(false) }
    var controls by remember { mutableStateOf(CameraControls()) }
    var picking by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    var delivered by remember { mutableStateOf(false) }
    var detected by remember(account) { mutableStateOf<ScannedQr?>(null) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { access = permitted() }
    LaunchedEffect(Unit) {
        if (!access && !requested) {
            requested = true
            permission.launch(Manifest.permission.CAMERA)
        }
    }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { access = permitted() }
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { torch = false; detected = null }
    fun accept(value: String) {
        if (delivered || picking || store.accountId != account || !store.foreground) return
        delivered = true
        onResult(value)
    }
    val choose = rememberQrPicker(::accept) { picking = it; detected = null }
    val exit = { if (!delivered) { delivered = true; close() } }
    BackHandler(onBack = exit)
    Box(Modifier.fillMaxSize().background(Color.Black), contentAlignment = Alignment.Center) {
        if (access) {
            val analysis = rememberScanAnalysis(!picking && !delivered && store.foreground && detected == null) {
                if (!picking && !delivered && store.foreground && detected == null) detected = it
            }
            CameraFeed(false, Modifier.fillMaxSize(), torch = torch, analysis = analysis) { controls = it }
        } else {
            Column(Modifier.fillMaxWidth().padding(horizontal = 32.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(s(R.string.d_allow_camera_access_in_settings_or_choose_a_picture_of_the_qr_code),
                    color = Color.White, fontSize = 16.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                TextButton(onClick = { context.permissions() }) { Text(s(R.string.d_go_to_settings), color = Color.White) }
            }
        }
        ScanOverlay(controls, access && !controls.failed, torch, { torch = !torch }, exit, choose, detected) {
            if (it === detected && access) accept(it.text)
        }
    }
}
