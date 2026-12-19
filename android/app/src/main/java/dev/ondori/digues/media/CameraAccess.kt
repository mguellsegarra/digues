package dev.ondori.digues.media

import android.content.Context
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import androidx.camera.camera2.Camera2Config
import androidx.camera.core.CameraSelector
import androidx.camera.core.CameraXConfig
import androidx.camera.lifecycle.ProcessCameraProvider
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

// A device may advertise two lenses yet expose only one. Probe the actual camera list once on initialization.
internal fun cameraConfig(app: Context): CameraXConfig {
    val defaults = Camera2Config.defaultConfig()
    val only = try {
        val manager = app.getSystemService(CameraManager::class.java)
        manager.cameraIdList.singleOrNull()?.let { id ->
            manager.getCameraCharacteristics(id)[CameraCharacteristics.LENS_FACING]
        }
    } catch (_: Exception) {
        return defaults
    }
    val lens = when (only) {
        CameraCharacteristics.LENS_FACING_FRONT -> CameraSelector.DEFAULT_FRONT_CAMERA
        CameraCharacteristics.LENS_FACING_BACK -> CameraSelector.DEFAULT_BACK_CAMERA
        else -> return defaults
    }
    return CameraXConfig.Builder.fromConfig(defaults).setAvailableCamerasLimiter(lens).build()
}

internal class CameraAccess private constructor(
    val provider: ProcessCameraProvider,
    private val rear: Boolean, private val front: Boolean
) {
    val canFlip get() = rear && front
    fun preferred(selfie: Boolean = false): CameraSelector = when {
        front && (selfie || !rear) -> CameraSelector.DEFAULT_FRONT_CAMERA
        rear -> CameraSelector.DEFAULT_BACK_CAMERA
        else -> CameraSelector.Builder().build()
    }

    companion object {
        suspend fun open(context: Context): CameraAccess = withContext(Dispatchers.IO) {
            val provider = ProcessCameraProvider.getInstance(context.applicationContext).get(25, TimeUnit.SECONDS)
            CameraAccess(provider, provider.hasCamera(CameraSelector.DEFAULT_BACK_CAMERA),
                provider.hasCamera(CameraSelector.DEFAULT_FRONT_CAMERA))
        }
    }
}
