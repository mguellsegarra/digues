package dev.ondori.digues.ui

import org.junit.Test
import org.junit.Assert.*
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.*
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import androidx.activity.ComponentActivity
import androidx.camera.core.*
import dev.ondori.digues.media.CameraAccess
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.test.core.app.ActivityScenario
import java.io.File
import org.junit.Assume.assumeTrue

class CameraCaptureTest {
    @Test fun viewfinderAndJpegCaptureOnLeasedEmulator() = runBlocking {
        assumeTrue(InstrumentationRegistry.getArguments().getString("diguesCamera") == "true")
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        assertEquals(PackageManager.PERMISSION_GRANTED, app.checkSelfPermission(android.Manifest.permission.CAMERA))
        val access = CameraAccess.open(app)
        val output = File.createTempFile("capture-", ".jpg", app.cacheDir)
        try {
            ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
                val ready = CompletableDeferred<Unit>()
                val saved = CompletableDeferred<Unit>()
                var lens: ImageCapture? = null
                scenario.onActivity { activity ->
                    val view = PreviewView(activity).apply { implementationMode = PreviewView.ImplementationMode.COMPATIBLE }
                    activity.setContentView(view)
                    view.previewStreamState.observe(activity) { if (it == PreviewView.StreamState.STREAMING) ready.complete(Unit) }
                    val preview = Preview.Builder().build().apply { surfaceProvider = view.surfaceProvider }
                    val image = ImageCapture.Builder().setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY).build()
                    try {
                        access.provider.bindToLifecycle(activity, access.preferred(), preview, image)
                        lens = image
                    } catch (e: Exception) {
                        ready.completeExceptionally(e)
                    }
                }
                withTimeout(15_000) { ready.await() }
                scenario.onActivity { activity ->
                    requireNotNull(lens).takePicture(ImageCapture.OutputFileOptions.Builder(output).build(),
                        ContextCompat.getMainExecutor(activity), object : ImageCapture.OnImageSavedCallback {
                            override fun onImageSaved(output: ImageCapture.OutputFileResults) { saved.complete(Unit) }
                            override fun onError(exception: ImageCaptureException) { saved.completeExceptionally(exception) }
                        })
                }
                withTimeout(15_000) { saved.await() }
                val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(output.path, options)
                assertTrue(options.outWidth > 0 && options.outHeight > 0)
                assertEquals("image/jpeg", options.outMimeType)
            }
        } finally { output.delete() }
        Unit
    }
}
