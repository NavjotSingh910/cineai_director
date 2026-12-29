package com.cineai.cineai_director

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.params.MeteringRectangle
import android.media.ImageReader
import android.media.MediaRecorder
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import android.util.Range
import android.util.Size
import android.view.Surface
import android.view.TextureView
import android.view.View
import androidx.core.content.ContextCompat
import io.flutter.plugin.platform.PlatformView
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * True native Android Camera2 Pro Cinema PlatformView.
 * Provides real hardware manual control over:
 *  - ISO (SENSOR_SENSITIVITY)
 *  - 180° / 50Hz anti-flicker shutter speed (SENSOR_EXPOSURE_TIME in nanoseconds)
 *  - Kelvin White Balance + Tint (COLOR_CORRECTION_GAINS + TRANSFORM_MATRIX)
 *  - True Manual Focus Distance (LENS_FOCUS_DISTANCE)
 *  - Locked FPS Range (CONTROL_AE_TARGET_FPS_RANGE: 24 / 30 / 60 fps)
 *  - Tap-to-Focus & AE Metering Regions + AE/AF Lock
 *  - Multi-lens switching (0.5x ultrawide / 1x main / 2x tele / front)
 *  - Torch video light + OIS/EIS stabilization
 *  - Real MediaRecorder video recording (1080p / 4K) saved to Gallery Movies/CineAI Director
 *  - Live YUV frame analysis + on-device ML Kit Face Detection stream
 */
class ProCameraView(
    private val context: Context,
    private val activity: Activity?,
    private val telemetryCallback: (Map<String, Any>) -> Unit
) : PlatformView {

    companion object {
        private const val TAG = "ProCameraView"
        private const val ANALYSIS_INTERVAL_MS = 100L

        fun inspectDefaultCapabilities(context: Context): Map<String, Any> {
            val manager = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
            val id = manager.cameraIdList.firstOrNull { cid ->
                try {
                    manager.getCameraCharacteristics(cid)
                        .get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_BACK
                } catch (_: Exception) {
                    false
                }
            } ?: manager.cameraIdList.firstOrNull()
            val chars = try {
                if (id != null) manager.getCameraCharacteristics(id) else null
            } catch (_: Exception) {
                null
            }
            if (chars == null) {
                return mapOf(
                    "hardwareLevel" to "UNKNOWN",
                    "supportsManualSensor" to false,
                    "supportsManualPostProc" to false,
                    "minIso" to 50,
                    "maxIso" to 3200,
                    "minExposureNs" to 100_000L,
                    "maxExposureNs" to 100_000_000L,
                    "minFocusDistance" to 0.0,
                    "supportedFps" to listOf(24, 30),
                    "minZoom" to 1.0,
                    "maxZoom" to 4.0,
                    "lenses" to emptyList<Map<String, Any>>()
                )
            }
            val levelInt = chars.get(CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL) ?: -1
            val levelName = when (levelInt) {
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_3 -> "LEVEL_3"
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_FULL -> "FULL"
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_LIMITED -> "LIMITED"
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_EXTERNAL -> "EXTERNAL"
                else -> "LEGACY"
            }
            val caps = chars.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES) ?: intArrayOf()
            val isoRange = chars.get(CameraCharacteristics.SENSOR_INFO_SENSITIVITY_RANGE)
            val expRange = chars.get(CameraCharacteristics.SENSOR_INFO_EXPOSURE_TIME_RANGE)
            val minFocus = chars.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE) ?: 0f
            return mapOf(
                "cameraId" to (id ?: "0"),
                "hardwareLevel" to levelName,
                "supportsManualSensor" to caps.contains(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_SENSOR),
                "supportsManualPostProc" to caps.contains(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_POST_PROCESSING),
                "minIso" to (isoRange?.lower ?: 50),
                "maxIso" to (isoRange?.upper ?: 3200),
                "minExposureNs" to (expRange?.lower ?: 100_000L),
                "maxExposureNs" to (expRange?.upper ?: 100_000_000L),
                "minFocusDistance" to minFocus.toDouble(),
                "supportedFps" to listOf(24, 30),
                "minZoom" to 1.0,
                "maxZoom" to 4.0,
                "lenses" to emptyList<Map<String, Any>>()
            )
        }
    }

    private val textureView = TextureView(context)
    private val cameraManager = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
    private val mainHandler = Handler(Looper.getMainLooper())
    private val analyzer = FrameAnalyzer()

    private var cameraThread: HandlerThread? = null
    private var cameraHandler: Handler? = null
    private var analysisThread: HandlerThread? = null
    private var analysisHandler: Handler? = null

    private val openCloseLock = Semaphore(1)
    private var cameraDevice: CameraDevice? = null
    private var captureSession: CameraCaptureSession? = null
    private var previewBuilder: CaptureRequest.Builder? = null
    private var imageReader: ImageReader? = null
    private var mediaRecorder: MediaRecorder? = null

    private var activeCameraId: String? = null
    private var activeCharacteristics: CameraCharacteristics? = null
    private var previewSize: Size = Size(1920, 1080)
    private var videoSize: Size = Size(1920, 1080)
    private var isFrontCamera: Boolean = false
    private var sensorOrientation: Int = 90
    private var lastAnalysisMs: Long = 0L

    // Recording state
    @Volatile private var isRecording = false
    private var currentVideoFile: File? = null
    private var recordStartMs: Long = 0L
    private var recordFps: Int = 24
    private var recordQuality: String = "1080p"

    // Manual cinema state
    private var manualExposureMode = true
    private var targetFps = 24
    private var targetIso = 100
    private var targetShutterNs = 20_000_000L // 1/50s (50Hz safe default)
    private var targetEvBias = -0.3
    private var wbMode = "manual" // "manual" | "auto"
    private var targetKelvin = 5200
    private var targetTint = 0f
    private var afMode = "auto" // "auto" | "locked" | "manual"
    private var manualFocusNorm = 0.0f // 0 = infinity, 1 = macro
    private var aeLocked = false
    private var antiFlicker50Hz = true
    private var torchOn = false
    private var stabilizationOn = true
    private var zoomRatio = 1.0f

    private var focusRegions: Array<MeteringRectangle>? = null
    private var cachedLenses: List<Map<String, Any>> = emptyList()
    private val recentClips = ArrayList<Map<String, Any>>()

    private val surfaceListener = object : TextureView.SurfaceTextureListener {
        override fun onSurfaceTextureAvailable(surface: SurfaceTexture, width: Int, height: Int) {
            openCamera(width, height)
        }

        override fun onSurfaceTextureSizeChanged(surface: SurfaceTexture, width: Int, height: Int) {
            configureTransform(width, height)
        }

        override fun onSurfaceTextureDestroyed(surface: SurfaceTexture): Boolean {
            closeCamera()
            return true
        }

        override fun onSurfaceTextureUpdated(surface: SurfaceTexture) = Unit
    }

    init {
        startBackgroundThreads()
        cachedLenses = discoverLenses()
        activeCameraId = selectDefaultBackCameraId()
        textureView.surfaceTextureListener = surfaceListener
    }

    override fun getView(): View = textureView

    override fun dispose() {
        stopRecordingInternal(discard = true)
        closeCamera()
        analyzer.close()
        stopBackgroundThreads()
    }

    fun pauseCamera() {
        if (!isRecording) {
            closeCamera()
        }
    }

    fun resumeCamera() {
        if (cameraDevice == null && textureView.isAvailable) {
            openCamera(textureView.width, textureView.height)
        }
    }

    private fun startBackgroundThreads() {
        if (cameraThread == null) {
            cameraThread = HandlerThread("CineAICameraBg").also { it.start() }
            cameraHandler = Handler(cameraThread!!.looper)
        }
        if (analysisThread == null) {
            analysisThread = HandlerThread("CineAIAnalyzerBg").also { it.start() }
            analysisHandler = Handler(analysisThread!!.looper)
        }
    }

    private fun stopBackgroundThreads() {
        cameraThread?.quitSafely()
        analysisThread?.quitSafely()
        try {
            cameraThread?.join(500)
            analysisThread?.join(500)
        } catch (_: InterruptedException) {
        }
        cameraThread = null
        cameraHandler = null
        analysisThread = null
        analysisHandler = null
    }

    private fun hasCameraPermission(): Boolean {
        return ContextCompat.checkSelfPermission(
            context, Manifest.permission.CAMERA
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun hasAudioPermission(): Boolean {
        return ContextCompat.checkSelfPermission(
            context, Manifest.permission.RECORD_AUDIO
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun selectDefaultBackCameraId(): String? {
        val main = cachedLenses.firstOrNull { it["role"] == "1x" }
        if (main != null) return main["cameraId"] as? String
        val anyBack = cachedLenses.firstOrNull { (it["facing"] as? String) == "back" }
        if (anyBack != null) return anyBack["cameraId"] as? String
        return cameraManager.cameraIdList.firstOrNull()
    }

    private fun discoverLenses(): List<Map<String, Any>> {
        val out = mutableListOf<Map<String, Any>>()
        try {
            for (id in cameraManager.cameraIdList) {
                val chars = cameraManager.getCameraCharacteristics(id)
                val facing = chars.get(CameraCharacteristics.LENS_FACING) ?: continue
                val focalArr = chars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)
                val physSize = chars.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE)
                val focal = focalArr?.firstOrNull() ?: 4.2f
                val eq35 = if (physSize != null && physSize.width > 0f) {
                    (focal * 36f / physSize.width).roundToInt()
                } else 26

                val role = when {
                    facing == CameraCharacteristics.LENS_FACING_FRONT -> "front"
                    eq35 < 20 -> "0.5x"
                    eq35 > 38 -> "2x"
                    else -> "1x"
                }

                // Compute zoom ratio capabilities for smooth 0.5x/1x/2x/3x fallback
                val zoomRange = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    chars.get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE)
                } else null
                val maxDigital = chars.get(CameraCharacteristics.SCALER_AVAILABLE_MAX_DIGITAL_ZOOM) ?: 4f

                out.add(
                    mapOf(
                        "cameraId" to id,
                        "facing" to if (facing == CameraCharacteristics.LENS_FACING_FRONT) "front" else "back",
                        "role" to role,
                        "eqFocalMm" to eq35,
                        "minZoom" to (zoomRange?.lower ?: 1.0f).toDouble(),
                        "maxZoom" to (zoomRange?.upper ?: maxDigital).toDouble()
                    )
                )
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error discovering lenses: ${e.message}")
        }
        return out
    }

    fun getCapabilities(): Map<String, Any> {
        val id = activeCameraId ?: selectDefaultBackCameraId()
        val chars = try {
            if (id != null) cameraManager.getCameraCharacteristics(id) else null
        } catch (_: Exception) {
            null
        }
        if (chars == null) {
            return mapOf(
                "hardwareLevel" to "UNKNOWN",
                "supportsManualSensor" to false,
                "supportsManualPostProc" to false,
                "minIso" to 50,
                "maxIso" to 3200,
                "minExposureNs" to 100_000L,
                "maxExposureNs" to 100_000_000L,
                "minFocusDistance" to 0.0,
                "supportedFps" to listOf(24, 30),
                "minZoom" to 1.0,
                "maxZoom" to 4.0,
                "lenses" to cachedLenses
            )
        }

        val levelInt = chars.get(CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL) ?: -1
        val levelName = when (levelInt) {
            CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_3 -> "LEVEL_3"
            CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_FULL -> "FULL"
            CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_LIMITED -> "LIMITED"
            CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_EXTERNAL -> "EXTERNAL"
            else -> "LEGACY"
        }

        val caps = chars.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES) ?: intArrayOf()
        val supportsManualSensor = caps.contains(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_SENSOR)
        val supportsManualPostProc = caps.contains(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_POST_PROCESSING)
        val isoRange = chars.get(CameraCharacteristics.SENSOR_INFO_SENSITIVITY_RANGE)
        val expRange = chars.get(CameraCharacteristics.SENSOR_INFO_EXPOSURE_TIME_RANGE)
        val minFocus = chars.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE) ?: 0f
        val fpsRanges = chars.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES) ?: emptyArray()

        val supportedFps = mutableSetOf<Int>()
        for (r in fpsRanges) {
            if (r.upper >= 24 && r.lower <= 24) supportedFps.add(24)
            if (r.upper >= 30 && r.lower <= 30) supportedFps.add(30)
            if (r.upper >= 60 && r.lower <= 60) supportedFps.add(60)
        }
        if (supportedFps.isEmpty()) supportedFps.add(30)

        val zoomRange = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            chars.get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE)
        } else null
        val maxDigital = chars.get(CameraCharacteristics.SCALER_AVAILABLE_MAX_DIGITAL_ZOOM) ?: 4f

        val map = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
        val videoSizes = map?.getOutputSizes(MediaRecorder::class.java) ?: emptyArray()
        val supports4k = videoSizes.any { it.width >= 3840 && it.height >= 2160 }

        return mapOf(
            "cameraId" to (id ?: "0"),
            "hardwareLevel" to levelName,
            "supportsManualSensor" to supportsManualSensor,
            "supportsManualPostProc" to supportsManualPostProc,
            "minIso" to (isoRange?.lower ?: 50),
            "maxIso" to (isoRange?.upper ?: 3200),
            "minExposureNs" to (expRange?.lower ?: 100_000L),
            "maxExposureNs" to (expRange?.upper ?: 100_000_000L),
            "minFocusDistance" to minFocus.toDouble(),
            "supportedFps" to supportedFps.sorted(),
            "supports4k" to supports4k,
            "minZoom" to (zoomRange?.lower ?: 1.0f).toDouble(),
            "maxZoom" to (zoomRange?.upper ?: maxDigital).toDouble(),
            "lenses" to cachedLenses
        )
    }

    @SuppressLint("MissingPermission")
    private fun openCamera(viewW: Int, viewH: Int) {
        if (!hasCameraPermission()) {
            Log.w(TAG, "Camera permission not granted yet")
            return
        }
        val camId = activeCameraId ?: selectDefaultBackCameraId() ?: return
        activeCameraId = camId

        startBackgroundThreads()
        try {
            val chars = cameraManager.getCameraCharacteristics(camId)
            activeCharacteristics = chars
            isFrontCamera = chars.get(CameraCharacteristics.LENS_FACING) == CameraCharacteristics.LENS_FACING_FRONT
            sensorOrientation = chars.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90

            val map = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            if (map != null) {
                val prevChoices = map.getOutputSizes(SurfaceTexture::class.java) ?: emptyArray()
                previewSize = chooseBestSize(prevChoices, 1920, 1080)
                val vidChoices = map.getOutputSizes(MediaRecorder::class.java) ?: emptyArray()
                videoSize = if (recordQuality == "4k") {
                    chooseBestSize(vidChoices, 3840, 2160)
                } else {
                    chooseBestSize(vidChoices, 1920, 1080)
                }
            }

            // Configure lightweight YUV_420_888 ImageReader for live histogram/zebra/peaking/ML Kit
            imageReader?.close()
            imageReader = ImageReader.newInstance(640, 480, ImageFormat.YUV_420_888, 2).apply {
                setOnImageAvailableListener({ reader ->
                    val img = reader.acquireLatestImage() ?: return@setOnImageAvailableListener
                    try {
                        val now = System.currentTimeMillis()
                        if (now - lastAnalysisMs >= ANALYSIS_INTERVAL_MS) {
                            lastAnalysisMs = now
                            val rotDeg = computeImageRotation()
                            val telemetry = analyzer.analyze(img, rotDeg, isFrontCamera)
                            if (telemetry != null) {
                                mainHandler.post { telemetryCallback(telemetry) }
                            }
                        }
                    } catch (e: Exception) {
                        Log.w(TAG, "Frame analyze error: ${e.message}")
                    } finally {
                        img.close()
                    }
                }, analysisHandler)
            }

            configureTransform(viewW, viewH)

            if (!openCloseLock.tryAcquire(2500, TimeUnit.MILLISECONDS)) {
                Log.w(TAG, "Timed out acquiring camera lock")
                return
            }

            cameraManager.openCamera(camId, object : CameraDevice.StateCallback() {
                override fun onOpened(camera: CameraDevice) {
                    openCloseLock.release()
                    cameraDevice = camera
                    createPreviewSession()
                }

                override fun onDisconnected(camera: CameraDevice) {
                    openCloseLock.release()
                    camera.close()
                    cameraDevice = null
                }

                override fun onError(camera: CameraDevice, error: Int) {
                    openCloseLock.release()
                    camera.close()
                    cameraDevice = null
                    Log.e(TAG, "CameraDevice error=$error")
                }
            }, cameraHandler)
        } catch (e: Exception) {
            openCloseLock.release()
            Log.e(TAG, "Failed opening camera: ${e.message}")
        }
    }

    private fun closeCamera() {
        try {
            openCloseLock.acquire()
            captureSession?.close()
            captureSession = null
            cameraDevice?.close()
            cameraDevice = null
            imageReader?.close()
            imageReader = null
        } catch (e: Exception) {
            Log.w(TAG, "Error closing camera: ${e.message}")
        } finally {
            openCloseLock.release()
        }
    }

    private fun createPreviewSession(recorderSurface: Surface? = null) {
        val device = cameraDevice ?: return
        val texture = textureView.surfaceTexture ?: return
        texture.setDefaultBufferSize(previewSize.width, previewSize.height)
        val previewSurface = Surface(texture)

        val surfaces = mutableListOf<Surface>(previewSurface)
        imageReader?.surface?.let { surfaces.add(it) }
        if (recorderSurface != null) surfaces.add(recorderSurface)

        try {
            val template = if (recorderSurface != null) {
                CameraDevice.TEMPLATE_RECORD
            } else {
                CameraDevice.TEMPLATE_PREVIEW
            }
            val builder = device.createCaptureRequest(template)
            builder.addTarget(previewSurface)
            imageReader?.surface?.let { builder.addTarget(it) }
            if (recorderSurface != null) builder.addTarget(recorderSurface)

            previewBuilder = builder
            applyManualParamsToBuilder(builder)

            @Suppress("DEPRECATION")
            device.createCaptureSession(surfaces, object : CameraCaptureSession.StateCallback() {
                override fun onConfigured(session: CameraCaptureSession) {
                    if (cameraDevice == null) return
                    captureSession = session
                    try {
                        session.setRepeatingRequest(builder.build(), null, cameraHandler)
                        if (recorderSurface != null) {
                            mediaRecorder?.start()
                            isRecording = true
                            recordStartMs = System.currentTimeMillis()
                        }
                    } catch (e: Exception) {
                        Log.e(TAG, "Session start failed: ${e.message}")
                    }
                }

                override fun onConfigureFailed(session: CameraCaptureSession) {
                    Log.e(TAG, "CaptureSession configure failed")
                }
            }, cameraHandler)
        } catch (e: Exception) {
            Log.e(TAG, "createPreviewSession failed: ${e.message}")
        }
    }

    private fun applyManualParamsToBuilder(builder: CaptureRequest.Builder) {
        val chars = activeCharacteristics ?: return
        val caps = chars.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES) ?: intArrayOf()
        val hasManualSensor = caps.contains(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_SENSOR)
        val hasManualPostProc = caps.contains(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_POST_PROCESSING)

        // 1. FPS Range (true 24 / 30 / 60 lock when supported)
        val fpsRange = selectBestFpsRange(chars, targetFps)
        if (fpsRange != null) {
            builder.set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, fpsRange)
        }

        // 2. Exposure / ISO / Shutter (real manual hardware control!)
        if (manualExposureMode && hasManualSensor) {
            val isoRange = chars.get(CameraCharacteristics.SENSOR_INFO_SENSITIVITY_RANGE)
            val expRange = chars.get(CameraCharacteristics.SENSOR_INFO_EXPOSURE_TIME_RANGE)
            val clampedIso = if (isoRange != null) {
                targetIso.coerceIn(isoRange.lower, isoRange.upper)
            } else targetIso
            // Keep shutter <= frame interval so target FPS never drops
            val frameCapNs = (1_000_000_000L / targetFps.coerceAtLeast(15))
            val safeShutter = min(targetShutterNs, frameCapNs)
            val clampedExp = if (expRange != null) {
                safeShutter.coerceIn(expRange.lower, expRange.upper)
            } else safeShutter

            builder.set(CaptureRequest.CONTROL_MODE, CameraMetadata.CONTROL_MODE_AUTO)
            builder.set(CaptureRequest.CONTROL_AE_MODE, CameraMetadata.CONTROL_AE_MODE_OFF)
            builder.set(CaptureRequest.SENSOR_SENSITIVITY, clampedIso)
            builder.set(CaptureRequest.SENSOR_EXPOSURE_TIME, clampedExp)
            builder.set(CaptureRequest.SENSOR_FRAME_DURATION, frameCapNs)
        } else {
            builder.set(CaptureRequest.CONTROL_AE_MODE, CameraMetadata.CONTROL_AE_MODE_ON)
            builder.set(CaptureRequest.CONTROL_AE_LOCK, aeLocked)
            val evRange = chars.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_RANGE)
            val evStep = chars.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_STEP)
            if (evRange != null && evStep != null && evStep.toDouble() > 0.0) {
                val idx = (targetEvBias / evStep.toDouble()).roundToInt()
                    .coerceIn(evRange.lower, evRange.upper)
                builder.set(CaptureRequest.CONTROL_AE_EXPOSURE_COMPENSATION, idx)
            }
            val antiband = if (antiFlicker50Hz) {
                CameraMetadata.CONTROL_AE_ANTIBANDING_MODE_50HZ
            } else {
                CameraMetadata.CONTROL_AE_ANTIBANDING_MODE_AUTO
            }
            builder.set(CaptureRequest.CONTROL_AE_ANTIBANDING_MODE, antiband)
        }

        // 3. White Balance (real Kelvin RGGB gains + transform matrix!)
        if (wbMode == "manual" && hasManualPostProc) {
            builder.set(CaptureRequest.CONTROL_AWB_MODE, CameraMetadata.CONTROL_AWB_MODE_OFF)
            builder.set(CaptureRequest.COLOR_CORRECTION_MODE, CameraMetadata.COLOR_CORRECTION_MODE_TRANSFORM_MATRIX)
            builder.set(CaptureRequest.COLOR_CORRECTION_TRANSFORM, ColorScience.identityTransform())
            builder.set(
                CaptureRequest.COLOR_CORRECTION_GAINS,
                ColorScience.kelvinToRggbGains(targetKelvin, targetTint)
            )
        } else {
            builder.set(CaptureRequest.CONTROL_AWB_MODE, CameraMetadata.CONTROL_AWB_MODE_AUTO)
            builder.set(CaptureRequest.COLOR_CORRECTION_MODE, CameraMetadata.COLOR_CORRECTION_MODE_FAST)
        }

        // 4. Focus (AF / AF-Lock / true Manual Focus distance)
        val minFocusDist = chars.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE) ?: 0f
        when {
            afMode == "manual" && minFocusDist > 0f -> {
                builder.set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_OFF)
                val diopter = (manualFocusNorm.coerceIn(0f, 1f) * minFocusDist)
                builder.set(CaptureRequest.LENS_FOCUS_DISTANCE, diopter)
            }
            afMode == "locked" -> {
                builder.set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_AUTO)
            }
            else -> {
                builder.set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_VIDEO)
            }
        }

        // Tap-to-focus/AE metering regions
        focusRegions?.let { regions ->
            val maxAf = chars.get(CameraCharacteristics.CONTROL_MAX_REGIONS_AF) ?: 0
            val maxAe = chars.get(CameraCharacteristics.CONTROL_MAX_REGIONS_AE) ?: 0
            if (maxAf > 0) builder.set(CaptureRequest.CONTROL_AF_REGIONS, regions)
            if (maxAe > 0 && !manualExposureMode) builder.set(CaptureRequest.CONTROL_AE_REGIONS, regions)
        }

        // 5. Torch video fill light
        val flashAvail = chars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
        if (flashAvail) {
            builder.set(
                CaptureRequest.FLASH_MODE,
                if (torchOn && !isFrontCamera) CameraMetadata.FLASH_MODE_TORCH else CameraMetadata.FLASH_MODE_OFF
            )
        }

        // 6. Optical / Electronic Video Stabilization
        val availOis = chars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_OPTICAL_STABILIZATION) ?: intArrayOf()
        val availEis = chars.get(CameraCharacteristics.CONTROL_AVAILABLE_VIDEO_STABILIZATION_MODES) ?: intArrayOf()
        if (stabilizationOn) {
            if (availOis.contains(CameraMetadata.LENS_OPTICAL_STABILIZATION_MODE_ON)) {
                builder.set(CaptureRequest.LENS_OPTICAL_STABILIZATION_MODE, CameraMetadata.LENS_OPTICAL_STABILIZATION_MODE_ON)
            }
            if (availEis.contains(CameraMetadata.CONTROL_VIDEO_STABILIZATION_MODE_ON)) {
                builder.set(CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE, CameraMetadata.CONTROL_VIDEO_STABILIZATION_MODE_ON)
            }
        } else {
            if (availEis.contains(CameraMetadata.CONTROL_VIDEO_STABILIZATION_MODE_OFF)) {
                builder.set(CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE, CameraMetadata.CONTROL_VIDEO_STABILIZATION_MODE_OFF)
            }
        }

        // 7. Hardware Zoom Ratio (0.5x ultrawide / 1x / 2x / 3x)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val zRange = chars.get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE)
            if (zRange != null) {
                builder.set(CaptureRequest.CONTROL_ZOOM_RATIO, zoomRatio.coerceIn(zRange.lower, zRange.upper))
            }
        } else {
            val activeRect = chars.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)
            if (activeRect != null) {
                val maxDigital = chars.get(CameraCharacteristics.SCALER_AVAILABLE_MAX_DIGITAL_ZOOM) ?: 4f
                val z = zoomRatio.coerceIn(1f, maxDigital)
                val cropW = (activeRect.width() / z).roundToInt()
                val cropH = (activeRect.height() / z).roundToInt()
                val left = (activeRect.width() - cropW) / 2
                val top = (activeRect.height() - cropH) / 2
                builder.set(CaptureRequest.SCALER_CROP_REGION, Rect(left, top, left + cropW, top + cropH))
            }
        }
    }

    fun applyProSettings(args: Map<String, Any?>): String {
        (args["manualMode"] as? Boolean)?.let { manualExposureMode = it }
        (args["fps"] as? Number)?.let { targetFps = it.toInt().coerceIn(24, 60) }
        (args["iso"] as? Number)?.let { targetIso = it.toInt().coerceIn(25, 12800) }
        (args["shutterNs"] as? Number)?.let { targetShutterNs = it.toLong().coerceIn(50_000L, 1_000_000_000L) }
        (args["exposureCompensationEv"] as? Number)?.let { targetEvBias = it.toDouble() }
        (args["wbMode"] as? String)?.let { wbMode = it }
        (args["whiteBalanceKelvin"] as? Number)?.let { targetKelvin = it.toInt().coerceIn(2500, 10000) }
        (args["tint"] as? Number)?.let { targetTint = it.toFloat().coerceIn(-50f, 50f) }
        (args["afMode"] as? String)?.let { afMode = it }
        (args["focusDistance"] as? Number)?.let { manualFocusNorm = it.toFloat().coerceIn(0f, 1f) }
        (args["aeLocked"] as? Boolean)?.let { aeLocked = it }
        (args["antiFlicker50Hz"] as? Boolean)?.let { antiFlicker50Hz = it }
        (args["torchOn"] as? Boolean)?.let { torchOn = it }
        (args["stabilizationOn"] as? Boolean)?.let { stabilizationOn = it }
        (args["zoomRatio"] as? Number)?.let { zoomRatio = it.toFloat() }
        (args["recordQuality"] as? String)?.let { recordQuality = it }

        val builder = previewBuilder
        val session = captureSession
        if (builder != null && session != null && cameraDevice != null) {
            try {
                applyManualParamsToBuilder(builder)
                session.setRepeatingRequest(builder.build(), null, cameraHandler)
            } catch (e: Exception) {
                Log.w(TAG, "applyProSettings update failed: ${e.message}")
            }
        }

        val chars = activeCharacteristics
        val caps = chars?.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES) ?: intArrayOf()
        val hasManual = caps.contains(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_SENSOR)
        val shutterDenom = if (targetShutterNs > 0) (1_000_000_000L / targetShutterNs).coerceAtLeast(1L) else 50L
        return if (manualExposureMode && hasManual) {
            "Camera2 MANUAL • ${targetFps}fps • 1/${shutterDenom}s • ISO $targetIso • ${targetKelvin}K"
        } else {
            "Camera2 AUTO-AE • ${targetFps}fps • ${String.format(Locale.US, "%+.1f", targetEvBias)} EV • ${if (wbMode == "manual") "${targetKelvin}K" else "AWB"}"
        }
    }

    fun setZoom(zoom: Float): Float {
        zoomRatio = zoom.coerceIn(0.5f, 8.0f)
        val builder = previewBuilder
        val session = captureSession
        if (builder != null && session != null && cameraDevice != null) {
            try {
                applyManualParamsToBuilder(builder)
                session.setRepeatingRequest(builder.build(), null, cameraHandler)
            } catch (_: Exception) {
            }
        }
        return zoomRatio
    }

    fun switchLens(roleOrId: String): Map<String, Any> {
        if (isRecording) {
            return mapOf("ok" to false, "reason" to "Stop recording before switching lenses")
        }
        val target = cachedLenses.firstOrNull {
            it["cameraId"] == roleOrId || it["role"] == roleOrId
        }
        // Fallback: if 0.5x or 2x doesn't exist as a distinct cameraId, zoom logically on main lens
        if (target == null && (roleOrId == "0.5x" || roleOrId == "2x" || roleOrId == "3x")) {
            val z = when (roleOrId) {
                "0.5x" -> 0.5f
                "2x" -> 2.0f
                else -> 3.0f
            }
            val applied = setZoom(z)
            return mapOf("ok" to true, "mode" to "zoom", "zoom" to applied.toDouble())
        }

        val newId = (target?.get("cameraId") as? String) ?: return mapOf("ok" to false)
        if (newId == activeCameraId) {
            setZoom(1.0f)
            return mapOf("ok" to true, "cameraId" to newId, "mode" to "same")
        }
        activeCameraId = newId
        zoomRatio = 1.0f
        focusRegions = null
        closeCamera()
        if (textureView.isAvailable) {
            openCamera(textureView.width, textureView.height)
        }
        return mapOf("ok" to true, "cameraId" to newId, "mode" to "physical")
    }

    fun setFocusPoint(normX: Double, normY: Double) {
        val chars = activeCharacteristics ?: return
        val activeRect = chars.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE) ?: return

        val nx = normX.toFloat().coerceIn(0.05f, 0.95f)
        val ny = normY.toFloat().coerceIn(0.05f, 0.95f)

        // Map screen tap back to sensor active array
        val rotNorm = ((computeImageRotation() % 360) + 360) % 360
        val sxNorm: Float
        val syNorm: Float
        when (rotNorm) {
            90 -> { sxNorm = ny; syNorm = 1f - nx }
            180 -> { sxNorm = 1f - nx; syNorm = 1f - ny }
            270 -> { sxNorm = 1f - ny; syNorm = nx }
            else -> { sxNorm = nx; syNorm = ny }
        }

        val cx = (sxNorm * activeRect.width()).roundToInt()
        val cy = (syNorm * activeRect.height()).roundToInt()
        val half = min(activeRect.width(), activeRect.height()) / 12
        val rect = Rect(
            (cx - half).coerceIn(0, activeRect.width() - 1),
            (cy - half).coerceIn(0, activeRect.height() - 1),
            (cx + half).coerceIn(1, activeRect.width()),
            (cy + half).coerceIn(1, activeRect.height())
        )
        focusRegions = arrayOf(MeteringRectangle(rect, MeteringRectangle.METERING_WEIGHT_MAX))
        afMode = "auto"

        val builder = previewBuilder ?: return
        val session = captureSession ?: return
        try {
            applyManualParamsToBuilder(builder)
            builder.set(CaptureRequest.CONTROL_AF_TRIGGER, CameraMetadata.CONTROL_AF_TRIGGER_START)
            session.capture(builder.build(), null, cameraHandler)
            builder.set(CaptureRequest.CONTROL_AF_TRIGGER, CameraMetadata.CONTROL_AF_TRIGGER_IDLE)
            session.setRepeatingRequest(builder.build(), null, cameraHandler)
        } catch (e: Exception) {
            Log.w(TAG, "setFocusPoint failed: ${e.message}")
        }
    }

    fun setAnalysisConfig(args: Map<String, Any?>) {
        (args["zebras"] as? Boolean)?.let { analyzer.enableZebras = it }
        (args["peaking"] as? Boolean)?.let { analyzer.enablePeaking = it }
        (args["faceDetection"] as? Boolean)?.let { analyzer.enableFaceDetection = it }
    }

    /**
     * Grabs current preview bitmap on the UI thread (safe across all OEM GPUs).
     */
    fun grabPreviewBitmap(): Bitmap? {
        return try {
            textureView.bitmap
        } catch (e: Exception) {
            Log.w(TAG, "grabPreviewBitmap failed: ${e.message}")
            null
        }
    }

    /**
     * Compresses a grabbed preview bitmap into JPEG bytes on a background thread.
     */
    fun encodeScoutBitmap(bmp: Bitmap, maxWidth: Int = 720, quality: Int = 78): ByteArray? {
        return try {
            val scale = if (bmp.width > maxWidth) maxWidth.toFloat() / bmp.width else 1f
            val target = if (scale < 1f) {
                Bitmap.createScaledBitmap(
                    bmp,
                    (bmp.width * scale).roundToInt(),
                    (bmp.height * scale).roundToInt(),
                    true
                )
            } else bmp
            val out = ByteArrayOutputStream()
            target.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(50, 95), out)
            if (target !== bmp) target.recycle()
            bmp.recycle()
            out.toByteArray()
        } catch (e: Exception) {
            Log.w(TAG, "encodeScoutBitmap failed: ${e.message}")
            try { bmp.recycle() } catch (_: Exception) {}
            null
        }
    }

    fun startRecording(quality: String = "1080p", fps: Int = 24): Map<String, Any> {
        if (isRecording) return mapOf("ok" to false, "error" to "Already recording")
        if (cameraDevice == null) return mapOf("ok" to false, "error" to "Camera not ready")
        recordQuality = quality
        recordFps = fps.coerceIn(24, 60)
        targetFps = recordFps

        try {
            val chars = activeCharacteristics
            val map = chars?.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            if (map != null) {
                val vidChoices = map.getOutputSizes(MediaRecorder::class.java) ?: emptyArray()
                videoSize = if (quality == "4k") {
                    chooseBestSize(vidChoices, 3840, 2160)
                } else {
                    chooseBestSize(vidChoices, 1920, 1080)
                }
            }

            val dir = context.getExternalFilesDir(Environment.DIRECTORY_MOVIES) ?: context.filesDir
            if (!dir.exists()) dir.mkdirs()
            val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
            val file = File(dir, "CineAI_${stamp}_${recordFps}fps.mp4")
            currentVideoFile = file

            val recorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                MediaRecorder(context)
            } else {
                @Suppress("DEPRECATION")
                MediaRecorder()
            }

            val includeAudio = hasAudioPermission()
            if (includeAudio) {
                recorder.setAudioSource(MediaRecorder.AudioSource.CAMCORDER)
            }
            recorder.setVideoSource(MediaRecorder.VideoSource.SURFACE)
            recorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            recorder.setOutputFile(file.absolutePath)

            val bitrate = if (videoSize.width >= 3840) 45_000_000 else 22_000_000
            recorder.setVideoEncodingBitRate(bitrate)
            recorder.setVideoFrameRate(recordFps)
            recorder.setVideoSize(videoSize.width, videoSize.height)
            recorder.setVideoEncoder(MediaRecorder.VideoEncoder.H264)
            if (includeAudio) {
                recorder.setAudioEncodingBitRate(192_000)
                recorder.setAudioSamplingRate(48_000)
                recorder.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            }
            recorder.setOrientationHint(computeOrientationHint())
            recorder.prepare()

            mediaRecorder = recorder
            createPreviewSession(recorder.surface)
            return mapOf(
                "ok" to true,
                "path" to file.absolutePath,
                "width" to videoSize.width,
                "height" to videoSize.height,
                "fps" to recordFps
            )
        } catch (e: Exception) {
            Log.e(TAG, "startRecording error: ${e.message}")
            try { mediaRecorder?.release() } catch (_: Exception) {}
            mediaRecorder = null
            return mapOf("ok" to false, "error" to (e.message ?: "Recorder error"))
        }
    }

    fun stopRecording(): Map<String, Any> {
        return stopRecordingInternal(discard = false)
    }

    private fun stopRecordingInternal(discard: Boolean): Map<String, Any> {
        if (!isRecording && mediaRecorder == null) {
            return mapOf("ok" to false, "error" to "Not recording")
        }
        val durationSec = ((System.currentTimeMillis() - recordStartMs) / 1000L).toInt().coerceAtLeast(0)
        isRecording = false

        try {
            captureSession?.stopRepeating()
            captureSession?.abortCaptures()
        } catch (_: Exception) {}

        var ok = false
        try {
            mediaRecorder?.stop()
            ok = !discard
        } catch (e: Exception) {
            Log.w(TAG, "MediaRecorder stop warning: ${e.message}")
        } finally {
            try { mediaRecorder?.reset() } catch (_: Exception) {}
            try { mediaRecorder?.release() } catch (_: Exception) {}
            mediaRecorder = null
        }

        val file = currentVideoFile
        var galleryUri = ""
        if (ok && file != null && file.exists() && file.length() > 0L) {
            galleryUri = exportToGallery(file)
            val entry = mapOf(
                "name" to file.name,
                "path" to file.absolutePath,
                "galleryUri" to galleryUri,
                "durationSec" to durationSec,
                "sizeMb" to ((file.length() / (1024.0 * 1024.0)) * 10.0).roundToInt() / 10.0,
                "fps" to recordFps,
                "resolution" to "${videoSize.width}x${videoSize.height}"
            )
            recentClips.add(0, entry)
            if (recentClips.size > 15) recentClips.removeAt(recentClips.lastIndex)
        }

        if (cameraDevice != null && textureView.isAvailable) {
            createPreviewSession(null)
        }

        return mapOf(
            "ok" to ok,
            "name" to (file?.name ?: ""),
            "path" to (file?.absolutePath ?: ""),
            "galleryUri" to galleryUri,
            "durationSec" to durationSec
        )
    }

    fun getLastClips(): List<Map<String, Any>> = recentClips.toList()

    private fun exportToGallery(srcFile: File): String {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val values = ContentValues().apply {
                    put(MediaStore.Video.Media.DISPLAY_NAME, srcFile.name)
                    put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                    put(MediaStore.Video.Media.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/CineAI Director")
                    put(MediaStore.Video.Media.IS_PENDING, 1)
                }
                val resolver = context.contentResolver
                val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values) ?: return ""
                resolver.openOutputStream(uri)?.use { out ->
                    FileInputStream(srcFile).use { input ->
                        input.copyTo(out)
                    }
                }
                values.clear()
                values.put(MediaStore.Video.Media.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
                uri.toString()
            } else {
                srcFile.absolutePath
            }
        } catch (e: Exception) {
            Log.w(TAG, "Gallery export failed: ${e.message}")
            srcFile.absolutePath
        }
    }

    private fun computeImageRotation(): Int {
        val displayRot = activity?.windowManager?.defaultDisplay?.rotation ?: Surface.ROTATION_0
        val deviceDeg = when (displayRot) {
            Surface.ROTATION_0 -> 0
            Surface.ROTATION_90 -> 90
            Surface.ROTATION_180 -> 180
            Surface.ROTATION_270 -> 270
            else -> 0
        }
        return if (isFrontCamera) {
            (sensorOrientation + deviceDeg) % 360
        } else {
            (sensorOrientation - deviceDeg + 360) % 360
        }
    }

    private fun computeOrientationHint(): Int {
        val displayRot = activity?.windowManager?.defaultDisplay?.rotation ?: Surface.ROTATION_0
        val deviceDeg = when (displayRot) {
            Surface.ROTATION_0 -> 0
            Surface.ROTATION_90 -> 90
            Surface.ROTATION_180 -> 180
            Surface.ROTATION_270 -> 270
            else -> 0
        }
        return if (isFrontCamera) {
            (sensorOrientation + deviceDeg + 360) % 360
        } else {
            (sensorOrientation - deviceDeg + 360) % 360
        }
    }

    private fun selectBestFpsRange(chars: CameraCharacteristics, target: Int): Range<Int>? {
        val ranges = chars.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES) ?: return null
        // Exact fixed FPS lock (e.g. [24,24], [30,30], [60,60]) is ideal for cinema motion blur
        ranges.firstOrNull { it.lower == target && it.upper == target }?.let { return it }
        // Otherwise tightest range containing target FPS
        return ranges.filter { it.lower <= target && it.upper >= target }
            .minByOrNull { it.upper - it.lower }
            ?: ranges.minByOrNull { abs(it.upper - target) }
    }

    private fun chooseBestSize(choices: Array<Size>, targetW: Int, targetH: Int): Size {
        if (choices.isEmpty()) return Size(targetW, targetH)
        val exact = choices.firstOrNull { it.width == targetW && it.height == targetH }
        if (exact != null) return exact
        return choices.filter { it.width <= targetW && it.height <= targetH }
            .maxByOrNull { it.width.toLong() * it.height.toLong() }
            ?: choices.minByOrNull { abs(it.width - targetW) + abs(it.height - targetH) }
            ?: choices[0]
    }

    private fun configureTransform(viewWidth: Int, viewHeight: Int) {
        if (viewWidth == 0 || viewHeight == 0) return
        val rotation = activity?.windowManager?.defaultDisplay?.rotation ?: Surface.ROTATION_0
        val matrix = Matrix()
        val viewRect = RectF(0f, 0f, viewWidth.toFloat(), viewHeight.toFloat())
        val bufferRect = RectF(0f, 0f, previewSize.height.toFloat(), previewSize.width.toFloat())
        val centerX = viewRect.centerX()
        val centerY = viewRect.centerY()

        if (Surface.ROTATION_90 == rotation || Surface.ROTATION_270 == rotation) {
            bufferRect.offset(centerX - bufferRect.centerX(), centerY - bufferRect.centerY())
            matrix.setRectToRect(viewRect, bufferRect, Matrix.ScaleToFit.FILL)
            val scale = max(
                viewHeight.toFloat() / previewSize.height,
                viewWidth.toFloat() / previewSize.width
            )
            matrix.postScale(scale, scale, centerX, centerY)
            matrix.postRotate(90f * (rotation - 2), centerX, centerY)
        } else {
            // Portrait fill (center-crop) so preview never distorts
            val bufW = previewSize.height.toFloat()
            val bufH = previewSize.width.toFloat()
            val scaleX = viewWidth.toFloat() / bufW
            val scaleY = viewHeight.toFloat() / bufH
            val coverScale = max(scaleX, scaleY)
            matrix.setScale(coverScale / scaleX, coverScale / scaleY, centerX, centerY)
            if (rotation == Surface.ROTATION_180) {
                matrix.postRotate(180f, centerX, centerY)
            }
        }
        mainHandler.post { textureView.setTransform(matrix) }
    }
}
