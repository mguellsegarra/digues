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
import androidx.compose.ui.draw.clipToBounds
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
import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.*
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.semantics.*
import androidx.camera.video.FileOutputOptions
import androidx.camera.video.Recorder
import androidx.camera.video.VideoCapture
import androidx.camera.video.VideoRecordEvent
import androidx.camera.view.PreviewView
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import dev.ondori.digues.media.*
import java.io.File

private const val cameraPermission = Manifest.permission.CAMERA
private const val audioPermission = Manifest.permission.RECORD_AUDIO

@Composable
internal fun CameraTile(modifier: Modifier, expand: () -> Unit) {
    val context = LocalContext.current
    var granted by remember { mutableStateOf(context.checkSelfPermission(cameraPermission) == PackageManager.PERMISSION_GRANTED) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        granted = allowed
        if (allowed) expand() else context.permissions()
    }
    Box(modifier.clipToBounds().background(Color(0xFF263B49)).clickable {
        if (granted) expand() else permission.launch(cameraPermission)
    }, contentAlignment = Alignment.Center) {
        if (granted) CameraFeed(false, Modifier.matchParentSize())
        Icon(Icons.Outlined.PhotoCamera, s(R.string.d_take_photo_or_video),
            Modifier.size(49.dp).background(Color.Black.copy(.21f), CircleShape).padding(10.dp), Color.White)
    }
}

@Composable
internal fun CameraFeed(front: Boolean, modifier: Modifier, photos: ImageCapture? = null,
                       video: VideoCapture<Recorder>? = null, torch: Boolean = false,
                       analysis: androidx.camera.core.ImageAnalysis? = null,
                       update: (CameraControls) -> Unit = {}) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val view = remember { PreviewView(context).apply { implementationMode = PreviewView.ImplementationMode.COMPATIBLE } }
    var camera by remember { mutableStateOf<androidx.camera.core.Camera?>(null) }
    var error by remember { mutableStateOf(false) }
    var attempt by remember { mutableIntStateOf(0) }
    val notify by rememberUpdatedState(update)
    val configuration = androidx.compose.ui.platform.LocalConfiguration.current
    AndroidView(factory = { view }, modifier = modifier)
    LaunchedEffect(configuration, photos, video, analysis) {
        view.display?.rotation?.let {
            photos?.targetRotation = it
            video?.targetRotation = it
            analysis?.targetRotation = it
        }
    }
    LaunchedEffect(torch, camera) {
        camera?.takeIf { it.cameraInfo.hasFlashUnit() }?.cameraControl?.enableTorch(torch)
    }
    LaunchedEffect(owner, view, front, photos, video, analysis, attempt) {
        error = false
        val preview = Preview.Builder().build().apply { surfaceProvider = view.surfaceProvider }
        val uses = listOfNotNull(preview, photos, video, analysis).toTypedArray()
        val access = optional { CameraAccess.open(context) }
        if (access == null) {
            error = true
            return@LaunchedEffect
        }
        withContext(Dispatchers.Main.immediate) {
            val provider = access.provider
            val observer = androidx.lifecycle.Observer<PreviewView.StreamState> { state ->
                val info = camera?.cameraInfo
                notify(CameraControls(state == PreviewView.StreamState.STREAMING, access.canFlip, info?.hasFlashUnit() == true,
                    identified = true, mirror = info?.lensFacing == CameraSelector.LENS_FACING_FRONT))
            }
            try {
                val lens = access.preferred(front)
                camera = provider.bindToLifecycle(owner, lens, *uses)
                view.previewStreamState.observe(owner, observer)
                awaitCancellation()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                error = true
            } finally {
                view.previewStreamState.removeObserver(observer)
                provider.unbind(*uses)
                camera = null
                notify(CameraControls())
            }
        }
    }
    LaunchedEffect(error, analysis) {
        if (analysis != null && error) notify(CameraControls(failed = true))
    }
    if (error && (photos != null || video != null || analysis != null)) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(s(R.string.d_no_camera_available), color = Color.White)
            TextButton(onClick = { attempt++ }) { Text(s(R.string.d_retry), color = Color.White) }
        }
    }
}

internal data class CameraControls(
    val ready: Boolean = false, val flip: Boolean = false, val flash: Boolean = false,
    val failed: Boolean = false, val identified: Boolean = false, val mirror: Boolean = false
)

@Composable
internal fun CameraCapture(account: Long, dismiss: () -> Unit, done: (LibraryItem) -> Unit) {
    DarkSurfaceBars()
    val context = LocalContext.current
    val store = LocalStore.current
    val main = remember(context) { ContextCompat.getMainExecutor(context) }
    val scope = rememberCoroutineScope()
    val photos = remember { ImageCapture.Builder().setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY).build() }
    val movies = remember { VideoCapture.withOutput(Recorder.Builder().build()) }
    var active by remember { mutableStateOf<androidx.camera.video.Recording?>(null) }
    var taking by remember { mutableStateOf(false) }
    var front by remember { mutableStateOf(false) }
    var movie by remember { mutableStateOf(false) }
    var torch by remember { mutableStateOf(false) }
    var seconds by remember { mutableLongStateOf(0) }
    var controls by remember { mutableStateOf(CameraControls()) }
    val inUse = remember { java.util.concurrent.atomic.AtomicBoolean(true) }
    fun complete(file: File, ok: Boolean, mime: String) {
        if (ok && inUse.get() && store.accountId == account) {
            taking = false
            done(LibraryItem.privateFile(file, mime))
        } else {
            if (inUse.get()) {
                taking = false
                store.error = R.string.d_couldn_t_save
            }
            store.scope.launch(Dispatchers.IO) { file.delete() }
        }
    }
    fun capture() {
        if (taking || !controls.ready) return
        taking = true
        scope.launch {
            val file = optional { withContext(Dispatchers.IO) { context.outgoing(account, if (movie) "mp4" else "jpg") } }
            if (file == null) {
                taking = false
                store.error = R.string.d_couldn_t_save
                return@launch
            }
            try {
                if (movie) {
                    val options = FileOutputOptions.Builder(file).build()
                    val pending = movies.output.prepareRecording(context, options)
                    if (ContextCompat.checkSelfPermission(context, audioPermission) == PackageManager.PERMISSION_GRANTED)
                        pending.withAudioEnabled()
                    active = pending.start(main) { event ->
                        when (event) {
                            is VideoRecordEvent.Status -> seconds = event.recordingStats.recordedDurationNanos / 1_000_000_000
                            is VideoRecordEvent.Finalize -> {
                                active = null
                                complete(file, !event.hasError(), "video/mp4")
                            }
                        }
                    }
                } else {
                    val options = ImageCapture.OutputFileOptions.Builder(file).build()
                    photos.takePicture(options, main, object : ImageCapture.OnImageSavedCallback {
                        override fun onImageSaved(output: ImageCapture.OutputFileResults) = complete(file, true, "image/jpeg")
                        override fun onError(exception: ImageCaptureException) = complete(file, false, "image/jpeg")
                    })
                }
            } catch (_: Exception) { complete(file, false, "") }
        }
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { capture() }
    val close = {
        inUse.set(false)
        active?.close()
        dismiss()
    }
    DisposableEffect(Unit) { onDispose { inUse.set(false); active?.close() } }
    BackHandler(onBack = close)
    Box(Modifier.fillMaxSize().background(Color.Black), contentAlignment = Alignment.Center) {
        CameraFeed(front, Modifier.fillMaxSize(), photos.takeUnless { movie }, movies.takeIf { movie }, torch) { controls = it }
        Spacer(Modifier.align(Alignment.TopCenter).fillMaxWidth().background(Brush.verticalGradient(
            listOf(Color.Black.copy(.64f), Color.Transparent))).statusBarsPadding().height(116.dp))
        Spacer(Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(Brush.verticalGradient(
            listOf(Color.Transparent, Color.Black.copy(.72f)))).navigationBarsPadding().height(218.dp))
        Row(Modifier.align(Alignment.TopCenter).statusBarsPadding().fillMaxWidth().padding(10.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Tool(Icons.Outlined.Close, R.string.d_close, tint = Color.White, onClick = close)
            Spacer(Modifier.weight(1f))
            if (active != null) Text(DisplayTime.duration(seconds),
                Modifier.background(Color.Red, CircleShape).padding(8.dp), color = Color.White)
            Spacer(Modifier.weight(1f))
            if (controls.flash) Tool(if (torch) Icons.Outlined.FlashOn else Icons.Outlined.FlashOff, R.string.d_flashlight,
                tint = Color.White) { torch = !torch }
        }
        Column(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally) {
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                for (choice in listOf(false, true)) TextButton(onClick = { movie = choice }, enabled = !taking) {
                    Text(s(if (choice) R.string.d_video else R.string.d_photo),
                        color = if (choice == movie) Color(0xFFFFDC52) else Color.White, fontWeight = FontWeight.Medium)
                }
            }
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                val label = s(when {
                    active != null -> R.string.d_stop
                    movie -> R.string.d_record_video
                    else -> R.string.d_take_photo
                })
                Box(Modifier.size(76.dp).border(4.dp, Color.White, CircleShape).padding(8.dp).clip(CircleShape)
                    .semantics { contentDescription = label }
                    .clickable(enabled = controls.ready || active != null, role = Role.Button) {
                        when {
                            active != null -> active?.stop()
                            movie && context.checkSelfPermission(audioPermission) != PackageManager.PERMISSION_GRANTED ->
                                permission.launch(audioPermission)
                            else -> capture()
                        }
                    }, contentAlignment = Alignment.Center) {
                    Box(Modifier.size(if (active != null) 32.dp else 60.dp)
                        .background(if (movie) Color.Red else Color.White, RoundedCornerShape(if (active != null) 8.dp else 30.dp)))
                    if (!controls.ready && active == null) CircularProgressIndicator(Modifier.size(26.dp),
                        color = if (movie) Color.White else Color(0xFF202832), strokeWidth = 2.dp)
                }
                if (controls.flip) Tool(Icons.Outlined.Cameraswitch, R.string.d_flip, Modifier.align(Alignment.CenterEnd)
                    .background(Color.Black.copy(.42f), CircleShape), Color.White, !taking) { front = !front; torch = false }
            }
        }
    }
}
