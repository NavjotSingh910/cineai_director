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
import android.media.AudioDeviceInfo
import android.media.AudioManager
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
 * Universal Android Camera2 Pro Cinema PlatformView (v2.1).
 * Tuned for BOTH budget/tablet HALs (e.g. Samsung Galaxy Tab S9 FE+, Redmi, Realme, Moto, Vivo)
 * AND flagship LEVEL_3 phones:
 *  - Factory-Safe Cinema Color: keeps sensor's native Color Correction Matrix intact using
 *    calibrated hardware AWB presets + AWB_LOCK (eliminates greenish-yellow tint on whites/screens!).
 *  - Optional Raw RGGB WB gains strictly opt-in for verified LEVEL_3 hardware only.
 *  - Highlight-Priority AE + One-Tap AE/AF/AWB Lock (zero pumping during pull-backs!).
 *  - True manual ISO / shutter / focus / 24-30-60 fps where hardware supports MANUAL_SENSOR.
 *  - Adaptive resolution cascade (4K -> 1080p -> 720p) & safe OIS/EIS so even budget phones record cleanly.
 *  - Correct landscape & portrait aspect-ratio transform for 16:10 tablets (Tab S9 FE+) & tall phones.
 */
class ProCameraView(
    private val context: Context,
    private val activity: Activity?,
    private val telemetryCallback: (Map<String, Any>) -> Unit
) : PlatformView {

    companion object {
        private const val TAG = "ProCameraView"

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
                    "deviceTier" to "LITE",
                    "supportsManualSensor" to false,
                    "supportsManualPostProc" to false,
                    "supportsAwbLock" to false,
                    "supportsAeLock" to false,
                    "minIso" to 50,
                    "maxIso" to 3200,
                    "minExposureNs" to 100_000L,
                    "maxExposureNs" to 100_000_000L,
                    "minFocusDistance" to 0.0,
                    "supportedFps" to listOf(24, 30),
                    "supports4k" to false,
                    "minZoom" to 1.0,
                    "maxZoom" to 4.0,
                    "lenses" to emptyList<Map<String, Any>>()
                )
            }
            return buildCapabilitiesMap(id ?: "0", chars, emptyList())
        }

        private fun buildCapabilitiesMap(
            id: String,
            chars: CameraCharacteristics,
            lenses: List<Map<String, Any>>
        ): Map<String, Any> {
            val levelInt = chars.get(CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL) ?: -1
            val levelName = when (levelInt) {
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_3 -> "LEVEL_3"
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_FULL -> "FULL"
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_LIMITED -> "LIMITED"
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_EXTERNAL -> "EXTERNAL"
                else -> "LEGACY"
            }
            val deviceTier = when (levelInt) {
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_3,
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_FULL -> "PRO"
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_LIMITED -> "STANDARD"
                else -> "LITE"
            }

            val caps = chars.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES) ?: intArrayOf()
            val supportsManualSensor = caps.contains(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_SENSOR)
            val supportsManualPostProc = caps.contains(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_POST_PROCESSING)
            val supportsAwbLock = chars.get(CameraCharacteristics.CONTROL_AWB_LOCK_AVAILABLE) == true
            val supportsAeLock = chars.get(CameraCharacteristics.CONTROL_AE_LOCK_AVAILABLE) == true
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
                "cameraId" to id,
                "hardwareLevel" to levelName,
                "deviceTier" to deviceTier,
                "supportsManualSensor" to supportsManualSensor,
                "supportsManualPostProc" to supportsManualPostProc,
                "supportsAwbLock" to supportsAwbLock,
                "supportsAeLock" to supportsAeLock,
                "minIso" to (isoRange?.lower ?: 50),
                "maxIso" to (isoRange?.upper ?: 3200),
                "minExposureNs" to (expRange?.lower ?: 100_000L),
                "maxExposureNs" to (expRange?.upper ?: 100_000_000L),
                "minFocusDistance" to minFocus.toDouble(),
                "supportedFps" to supportedFps.sorted(),
                "supports4k" to supports4k,
                "minZoom" to (zoomRange?.lower ?: 1.0f).toDouble(),
                "maxZoom" to (zoomRange?.upper ?: maxDigital).toDouble(),
                "lenses" to lenses
            )
        }
    }

    private val textureView = TextureView(context)
    private val cameraManager = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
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
    private var analysisIntervalMs: Long = 160L

    // Recording state
    @Volatile private var isRecording = false
    private var currentVideoFile: File? = null
    private var recordStartMs: Long = 0L
    private var recordFps: Int = 24
    private var recordQuality: String = "1080p"
    private var audioMode: String = "studio" // "studio" | "voice" | "raw" | "mute"
    @Volatile private var smoothedAudioPeak: Double = 0.0

    // Universal Cinema State (Factory-Safe Defaults!)
    private var manualExposureMode = false
    private var targetFps = 24
    private var targetIso = 100
    private var targetShutterNs = 20_000_000L // 1/50s (50Hz safe default)
    private var targetEvBias = -0.3 // Slight highlight protection default
    private var wbMode = "auto" // "auto" | "preset" | "locked" | "raw"
    private var rawSensorWb = false // Explicitly opt-in ONLY on verified LEVEL_3 devices
    private var targetKelvin = 5200
    private var targetTint = 0f
    private var afMode = "auto" // "auto" | "locked" | "manual"
    private var manualFocusNorm = 0.0f
    private var aeLocked = false
    private var awbLocked = false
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
        val id = activeCameraId ?: selectDefaultBackCameraId() ?: "0"
        val chars = try {
            cameraManager.getCameraCharacteristics(id)
        } catch (_: Exception) {
            return inspectDefaultCapabilities(context)
        }
        return buildCapabilitiesMap(id, chars, cachedLenses)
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

            // Adaptive analysis cadence based on device hardware tier (smooth on budget phones & tablets!)
            val levelInt = chars.get(CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL) ?: -1
            when (levelInt) {
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_3,
                CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_FULL -> {
                    analysisIntervalMs = 110L
                    analyzer.faceMinIntervalMs = 180L
                }
                else -> {
                    analysisIntervalMs = 180L
                    analyzer.faceMinIntervalMs = 300L
                }
            }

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

            imageReader?.close()
            imageReader = ImageReader.newInstance(640, 480, ImageFormat.YUV_420_888, 2).apply {
                setOnImageAvailableListener({ reader ->
                    val img = reader.acquireLatestImage() ?: return@setOnImageAvailableListener
                    try {
                        val now = System.currentTimeMillis()
                        if (now - lastAnalysisMs >= analysisIntervalMs) {
                            lastAnalysisMs = now
                            val rotDeg = computeImageRotation()
                            val telemetry = analyzer.analyze(img, rotDeg, isFrontCamera)
                            if (telemetry != null) {
                                val enriched = telemetry.toMutableMap()
                                val audio = getAudioStatus()
                                enriched["headphonesConnected"] = audio["headphonesConnected"] == true
                                enriched["bluetoothConnected"] = audio["bluetoothConnected"] == true
                                enriched["externalMicConnected"] = audio["externalMicConnected"] == true
                                enriched["activeMicLabel"] = audio["activeMicLabel"] ?: "MIC"
                                enriched["audioPeak"] = sampleAudioPeak()
                                enriched["audioDb"] = sampleAudioDb()
                                mainHandler.post { telemetryCallback(enriched) }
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
        // Explicitly close previous session before creating a new one so Samsung/Exynos
        // ISP & MediaRecorder chroma buffers never leak or turn green across sessions.
        try {
            captureSession?.close()
        } catch (_: Exception) {}
        captureSession = null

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

    /**
     * Smooth live Light-Change Auto-Rebalance (no session restart!).
     * Triggered automatically when a room light flips ON/OFF or sun breaks out mid-recording.
     */
    fun rebalanceExposure(targetEv: Double, relockAfter: Boolean = false): String {
        manualExposureMode = false
        aeLocked = relockAfter
        awbLocked = relockAfter
        wbMode = "auto"
        rawSensorWb = false
        targetEvBias = targetEv.coerceIn(-2.0, 2.0)

        val builder = previewBuilder
        val session = captureSession
        if (builder != null && session != null && cameraDevice != null) {
            try {
                applyManualParamsToBuilder(builder)
                session.setRepeatingRequest(builder.build(), null, cameraHandler)
            } catch (e: Exception) {
                Log.w(TAG, "rebalanceExposure failed: ${e.message}")
            }
        }
        return "ADAPTED • ${String.format(Locale.US, "%+.1f", targetEvBias)} EV • AWB"
    }

    /**
     * Instant Blackmagic-style reset back to clean factory auto exposure, WB & center focus.
     */
    fun resetToAuto(): String {
        manualExposureMode = false
        aeLocked = false
        awbLocked = false
        wbMode = "auto"
        rawSensorWb = false
        afMode = "auto"
        focusRegions = null
        targetEvBias = -0.3
        zoomRatio = 1.0f

        val builder = previewBuilder
        val session = captureSession
        if (builder != null && session != null && cameraDevice != null) {
            try {
                applyManualParamsToBuilder(builder)
                session.setRepeatingRequest(builder.build(), null, cameraHandler)
            } catch (e: Exception) {
                Log.w(TAG, "resetToAuto failed: ${e.message}")
            }
        }
        return "RESET • AUTO CINEMA (-0.3 EV • AWB)"
    }

    private fun applyManualParamsToBuilder(builder: CaptureRequest.Builder) {
        val chars = activeCharacteristics ?: return
        val caps = chars.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES) ?: intArrayOf()
        val levelInt = chars.get(CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL) ?: -1
        val isLevel3 = levelInt == CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL_3
        val hasManualSensor = caps.contains(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_SENSOR)
        val hasManualPostProc = caps.contains(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_POST_PROCESSING)
        val awbLockAvail = chars.get(CameraCharacteristics.CONTROL_AWB_LOCK_AVAILABLE) == true
        val aeLockAvail = chars.get(CameraCharacteristics.CONTROL_AE_LOCK_AVAILABLE) == true
        val availAwbModes = chars.get(CameraCharacteristics.CONTROL_AWB_AVAILABLE_MODES) ?: intArrayOf()

        // Always keep Android ISP active for clean factory denoising & color
        builder.set(CaptureRequest.CONTROL_MODE, CameraMetadata.CONTROL_MODE_AUTO)

        // 1. FPS Range (locked 24 / 30 / 60 fps when supported)
        val fpsRange = selectBestFpsRange(chars, targetFps)
        if (fpsRange != null) {
            builder.set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, fpsRange)
        }

        // 2. Exposure / ISO / Shutter (real manual OR Highlight-Protected Auto-AE)
        if (manualExposureMode && hasManualSensor) {
            val isoRange = chars.get(CameraCharacteristics.SENSOR_INFO_SENSITIVITY_RANGE)
            val expRange = chars.get(CameraCharacteristics.SENSOR_INFO_EXPOSURE_TIME_RANGE)
            val clampedIso = if (isoRange != null) {
                targetIso.coerceIn(isoRange.lower, isoRange.upper)
            } else targetIso
            val frameCapNs = (1_000_000_000L / targetFps.coerceAtLeast(15))
            val safeShutter = min(targetShutterNs, frameCapNs)
            val clampedExp = if (expRange != null) {
                safeShutter.coerceIn(expRange.lower, expRange.upper)
            } else safeShutter

            builder.set(CaptureRequest.CONTROL_AE_MODE, CameraMetadata.CONTROL_AE_MODE_OFF)
            builder.set(CaptureRequest.SENSOR_SENSITIVITY, clampedIso)
            builder.set(CaptureRequest.SENSOR_EXPOSURE_TIME, clampedExp)
            builder.set(CaptureRequest.SENSOR_FRAME_DURATION, frameCapNs)
        } else {
            builder.set(CaptureRequest.CONTROL_AE_MODE, CameraMetadata.CONTROL_AE_MODE_ON)
            if (aeLockAvail) {
                builder.set(CaptureRequest.CONTROL_AE_LOCK, aeLocked)
            }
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

        // 3. White Balance — FACTORY-SAFE BY DEFAULT (FIXES Samsung Tab S9 FE+ / budget greenish-yellow tint!)
        if (rawSensorWb && isLevel3 && hasManualPostProc && wbMode == "manual") {
            builder.set(CaptureRequest.CONTROL_AWB_MODE, CameraMetadata.CONTROL_AWB_MODE_OFF)
            builder.set(CaptureRequest.COLOR_CORRECTION_MODE, CameraMetadata.COLOR_CORRECTION_MODE_TRANSFORM_MATRIX)
            builder.set(CaptureRequest.COLOR_CORRECTION_TRANSFORM, ColorScience.identityTransform())
            builder.set(
                CaptureRequest.COLOR_CORRECTION_GAINS,
                ColorScience.kelvinToRggbGains(targetKelvin, targetTint)
            )
        } else {
            // Keep factory calibrated Color Correction Matrix intact!
            builder.set(CaptureRequest.COLOR_CORRECTION_MODE, CameraMetadata.COLOR_CORRECTION_MODE_FAST)

            if (wbMode == "manual" || wbMode == "preset") {
                val desiredPreset = ColorScience.kelvinToAwbPreset(targetKelvin)
                val safeMode = if (availAwbModes.contains(desiredPreset)) {
                    desiredPreset
                } else {
                    CameraMetadata.CONTROL_AWB_MODE_AUTO
                }
                builder.set(CaptureRequest.CONTROL_AWB_MODE, safeMode)
            } else {
                builder.set(CaptureRequest.CONTROL_AWB_MODE, CameraMetadata.CONTROL_AWB_MODE_AUTO)
            }
            if (awbLockAvail) {
                builder.set(CaptureRequest.CONTROL_AWB_LOCK, awbLocked || aeLocked)
            }
        }

        // 4. Focus (AF-C / AF-Lock / true Manual Focus distance)
        val minFocusDist = chars.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE) ?: 0f
        when {
            afMode == "manual" && minFocusDist > 0f -> {
                builder.set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_OFF)
                val diopter = (manualFocusNorm.coerceIn(0f, 1f) * minFocusDist)
                builder.set(CaptureRequest.LENS_FOCUS_DISTANCE, diopter)
            }
            afMode == "locked" || aeLocked -> {
                builder.set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_AUTO)
            }
            else -> {
                builder.set(CaptureRequest.CONTROL_AF_MODE, CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_VIDEO)
            }
        }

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

        // 6. Safe Stabilization (prefer OIS, fallback to EIS to avoid budget HAL conflicts)
        val availOis = chars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_OPTICAL_STABILIZATION) ?: intArrayOf()
        val availEis = chars.get(CameraCharacteristics.CONTROL_AVAILABLE_VIDEO_STABILIZATION_MODES) ?: intArrayOf()
        if (stabilizationOn) {
            when {
                availOis.contains(CameraMetadata.LENS_OPTICAL_STABILIZATION_MODE_ON) -> {
                    builder.set(CaptureRequest.LENS_OPTICAL_STABILIZATION_MODE, CameraMetadata.LENS_OPTICAL_STABILIZATION_MODE_ON)
                    if (availEis.contains(CameraMetadata.CONTROL_VIDEO_STABILIZATION_MODE_ON)) {
                        builder.set(CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE, CameraMetadata.CONTROL_VIDEO_STABILIZATION_MODE_ON)
                    }
                }
                availEis.contains(CameraMetadata.CONTROL_VIDEO_STABILIZATION_MODE_ON) -> {
                    builder.set(CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE, CameraMetadata.CONTROL_VIDEO_STABILIZATION_MODE_ON)
                }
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
        (args["rawSensorWb"] as? Boolean)?.let { rawSensorWb = it }
        (args["whiteBalanceKelvin"] as? Number)?.let { targetKelvin = it.toInt().coerceIn(2500, 10000) }
        (args["tint"] as? Number)?.let { targetTint = it.toFloat().coerceIn(-50f, 50f) }
        (args["afMode"] as? String)?.let { afMode = it }
        (args["focusDistance"] as? Number)?.let { manualFocusNorm = it.toFloat().coerceIn(0f, 1f) }
        (args["aeLocked"] as? Boolean)?.let { aeLocked = it }
        (args["awbLocked"] as? Boolean)?.let { awbLocked = it }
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
        val wbLabel = when {
            wbMode == "auto" -> if (awbLocked || aeLocked) "AWB-L" else "AWB"
            rawSensorWb -> "${targetKelvin}K*"
            else -> ColorScience.awbPresetLabel(ColorScience.kelvinToAwbPreset(targetKelvin))
        }
        val lockTag = if (aeLocked) " • LOCKED" else ""
        return if (manualExposureMode && hasManual) {
            "MANUAL • ${targetFps}fps • 1/${shutterDenom}s • ISO $targetIso • $wbLabel$lockTag"
        } else {
            "AUTO CINEMA • ${targetFps}fps • ${String.format(Locale.US, "%+.1f", targetEvBias)} EV • $wbLabel$lockTag"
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

    fun grabPreviewBitmap(): Bitmap? {
        return try {
            textureView.bitmap
        } catch (e: Exception) {
            Log.w(TAG, "grabPreviewBitmap failed: ${e.message}")
            null
        }
    }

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

    /**
     * Detects connected wired headphones, USB-C headsets/mics, and Bluetooth earbuds
     * so Earpiece Voice Director can whisper coaching silently while recording!
     */
    fun getAudioStatus(): Map<String, Any> {
        var wiredHp = false
        var btAudio = false
        var extMic = false
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val outputs = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
                for (d in outputs) {
                    when (d.type) {
                        AudioDeviceInfo.TYPE_WIRED_HEADSET,
                        AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
                        AudioDeviceInfo.TYPE_USB_HEADSET,
                        AudioDeviceInfo.TYPE_USB_DEVICE -> wiredHp = true
                        AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
                        AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
                        AudioDeviceInfo.TYPE_BLE_HEADSET -> btAudio = true
                    }
                }
                val inputs = audioManager.getDevices(AudioManager.GET_DEVICES_INPUTS)
                for (d in inputs) {
                    when (d.type) {
                        AudioDeviceInfo.TYPE_WIRED_HEADSET,
                        AudioDeviceInfo.TYPE_USB_HEADSET,
                        AudioDeviceInfo.TYPE_USB_DEVICE,
                        AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
                        AudioDeviceInfo.TYPE_BLE_HEADSET -> extMic = true
                    }
                }
            } else {
                @Suppress("DEPRECATION")
                wiredHp = audioManager.isWiredHeadsetOn
                @Suppress("DEPRECATION")
                btAudio = audioManager.isBluetoothA2dpOn || audioManager.isBluetoothScoOn
            }
        } catch (_: Exception) {}

        val micLabel = when {
            btAudio && extMic -> "BT MIC"
            wiredHp && extMic -> "EXT MIC"
            btAudio -> "BT HP"
            wiredHp -> "WIRED HP"
            else -> "INT MIC"
        }
        return mapOf(
            "headphonesConnected" to (wiredHp || btAudio),
            "bluetoothConnected" to btAudio,
            "wiredConnected" to wiredHp,
            "externalMicConnected" to extMic,
            "activeMicLabel" to micLabel
        )
    }

    private fun sampleAudioPeak(): Double {
        if (!isRecording || audioMode == "mute") {
            smoothedAudioPeak *= 0.65
            return smoothedAudioPeak
        }
        return try {
            val amp = mediaRecorder?.maxAmplitude ?: 0
            // Logarithmic perceptual meter scaling for clean VU movement
            val raw = if (amp <= 0) 0.0 else (amp.toDouble() / 32767.0).coerceIn(0.0, 1.0)
            val curved = Math.pow(raw, 0.55).coerceIn(0.0, 1.0)
            smoothedAudioPeak = if (curved > smoothedAudioPeak) curved else smoothedAudioPeak * 0.78 + curved * 0.22
            smoothedAudioPeak
        } catch (_: Exception) {
            0.0
        }
    }

    private fun sampleAudioDb(): Double {
        val p = smoothedAudioPeak.coerceAtLeast(0.001)
        return (20.0 * Math.log10(p)).coerceIn(-60.0, 0.0)
    }

    /**
     * Universal safe MediaRecorder setup with studio audio + resolution cascade:
     *   Video: 4K (45 Mbps) -> 1080p (22 Mbps) -> 720p (12 Mbps)
     *   Audio: 48kHz Stereo 256kbps -> 48kHz Mono 192kbps -> 44.1kHz Mono 128kbps
     */
    fun startRecording(
        quality: String = "1080p",
        fps: Int = 24,
        requestedAudioMode: String = "studio"
    ): Map<String, Any> {
        if (isRecording) return mapOf("ok" to false, "error" to "Already recording")
        if (cameraDevice == null) return mapOf("ok" to false, "error" to "Camera not ready")
        recordQuality = quality
        recordFps = fps.coerceIn(24, 60)
        targetFps = recordFps
        audioMode = requestedAudioMode

        val chars = activeCharacteristics
        val map = chars?.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
        val vidChoices = map?.getOutputSizes(MediaRecorder::class.java) ?: emptyArray()

        val candidates = when (quality) {
            "4k" -> listOf(
                chooseBestSize(vidChoices, 3840, 2160) to 45_000_000,
                chooseBestSize(vidChoices, 1920, 1080) to 22_000_000,
                chooseBestSize(vidChoices, 1280, 720) to 12_000_000
            )
            "720p" -> listOf(
                chooseBestSize(vidChoices, 1280, 720) to 12_000_000
            )
            else -> listOf(
                chooseBestSize(vidChoices, 1920, 1080) to 22_000_000,
                chooseBestSize(vidChoices, 1280, 720) to 12_000_000
            )
        }

        // Audio source preference with universal fallback
        val audioSource = when (audioMode) {
            "voice" -> MediaRecorder.AudioSource.VOICE_RECOGNITION
            "raw" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                MediaRecorder.AudioSource.UNPROCESSED
            } else {
                MediaRecorder.AudioSource.CAMCORDER
            }
            else -> MediaRecorder.AudioSource.CAMCORDER
        }
        val useAudio = hasAudioPermission() && audioMode != "mute"
        // Stereo 256kbps -> Mono 192kbps -> Mono 128kbps safe fallback ladder
        val audioProfiles = if (useAudio) {
            listOf(
                Triple(audioSource, 2, 256_000),
                Triple(MediaRecorder.AudioSource.CAMCORDER, 1, 192_000),
                Triple(MediaRecorder.AudioSource.MIC, 1, 128_000)
            )
        } else {
            listOf(Triple(-1, 0, 0))
        }

        val dir = context.getExternalFilesDir(Environment.DIRECTORY_MOVIES) ?: context.filesDir
        if (!dir.exists()) dir.mkdirs()
        val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
        val file = File(dir, "CineAI_${stamp}_${recordFps}fps.mp4")
        currentVideoFile = file

        var lastErr = "Recorder error"
        for ((size, bitrate) in candidates.distinctBy { "${it.first.width}x${it.first.height}" }) {
            for ((src, channels, aBitrate) in audioProfiles) {
                try {
                    videoSize = size
                    val recorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        MediaRecorder(context)
                    } else {
                        @Suppress("DEPRECATION")
                        MediaRecorder()
                    }
                    if (src >= 0 && channels > 0) {
                        recorder.setAudioSource(src)
                    }
                    recorder.setVideoSource(MediaRecorder.VideoSource.SURFACE)
                    recorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
                    recorder.setOutputFile(file.absolutePath)
                    recorder.setVideoEncodingBitRate(bitrate)
                    recorder.setVideoFrameRate(recordFps)
                    recorder.setVideoSize(size.width, size.height)
                    recorder.setVideoEncoder(MediaRecorder.VideoEncoder.H264)
                    if (src >= 0 && channels > 0) {
                        recorder.setAudioChannels(channels)
                        recorder.setAudioEncodingBitRate(aBitrate)
                        recorder.setAudioSamplingRate(48_000)
                        recorder.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
                    }
                    recorder.setOrientationHint(computeOrientationHint())
                    recorder.prepare()

                    mediaRecorder = recorder
                    smoothedAudioPeak = 0.0
                    createPreviewSession(recorder.surface)
                    return mapOf(
                        "ok" to true,
                        "path" to file.absolutePath,
                        "width" to size.width,
                        "height" to size.height,
                        "fps" to recordFps,
                        "audioChannels" to channels,
                        "audioBitrate" to aBitrate
                    )
                } catch (e: Exception) {
                    lastErr = e.message ?: "Recorder prepare failed"
                    Log.w(TAG, "Recorder fallback (${size.width}x${size.height}, ch=$channels): $lastErr")
                    try { mediaRecorder?.release() } catch (_: Exception) {}
                    mediaRecorder = null
                }
            }
        }
        return mapOf("ok" to false, "error" to lastErr)
    }

    fun stopRecording(): Map<String, Any> = stopRecordingInternal(discard = false)

    private fun stopRecordingInternal(discard: Boolean): Map<String, Any> {
        if (!isRecording && mediaRecorder == null) {
            return mapOf("ok" to false, "error" to "Not recording")
        }
        val durationSec = ((System.currentTimeMillis() - recordStartMs) / 1000L).toInt().coerceAtLeast(0)
        isRecording = false

        try {
            captureSession?.stopRepeating()
        } catch (_: Exception) {}
        try {
            captureSession?.close()
        } catch (_: Exception) {}
        captureSession = null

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

        // Release stale frozen AWB/AE locks after recording so Samsung Exynos / MediaTek ISP
        // NEVER carries a corrupted green chroma state into the next preview or take!
        aeLocked = false
        awbLocked = false
        rawSensorWb = false
        if (wbMode == "manual") wbMode = "auto"

        if (!discard && cameraDevice != null && textureView.isAvailable) {
            cameraHandler?.postDelayed({
                if (cameraDevice != null && textureView.isAvailable && !isRecording) {
                    createPreviewSession(null)
                }
            }, 140L)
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

    private fun getDeviceRotationDeg(): Int {
        @Suppress("DEPRECATION")
        val displayRot = activity?.windowManager?.defaultDisplay?.rotation ?: Surface.ROTATION_0
        return when (displayRot) {
            Surface.ROTATION_90 -> 90
            Surface.ROTATION_180 -> 180
            Surface.ROTATION_270 -> 270
            else -> 0
        }
    }

    private fun computeImageRotation(): Int {
        val deviceDeg = getDeviceRotationDeg()
        return if (isFrontCamera) {
            (sensorOrientation + deviceDeg) % 360
        } else {
            (sensorOrientation - deviceDeg + 360) % 360
        }
    }

    private fun computeOrientationHint(): Int {
        val deviceDeg = getDeviceRotationDeg()
        return if (isFrontCamera) {
            (sensorOrientation + deviceDeg + 360) % 360
        } else {
            (sensorOrientation - deviceDeg + 360) % 360
        }
    }

    private fun selectBestFpsRange(chars: CameraCharacteristics, target: Int): Range<Int>? {
        val ranges = chars.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES) ?: return null
        ranges.firstOrNull { it.lower == target && it.upper == target }?.let { return it }
        return ranges.filter { it.lower <= target && it.upper >= target }
            .minByOrNull { it.upper - it.lower }
            ?: ranges.minByOrNull { abs(it.upper - target) }
    }

    private fun chooseBestSize(choices: Array<Size>, targetW: Int, targetH: Int): Size {
        if (choices.isEmpty()) return Size(targetW, targetH)
        val exact = choices.firstOrNull { it.width == targetW && it.height == targetH }
        if (exact != null) return exact
        // Prefer standard 16:9 sizes closest to target so tablet/phone video never looks strange
        val sixNine = choices.filter {
            it.width <= targetW && it.height <= targetH &&
                abs((it.width.toDouble() / it.height) - (16.0 / 9.0)) < 0.08
        }
        return (if (sixNine.isNotEmpty()) sixNine else choices.filter { it.width <= targetW && it.height <= targetH })
            .maxByOrNull { it.width.toLong() * it.height.toLong() }
            ?: choices.minByOrNull { abs(it.width - targetW) + abs(it.height - targetH) }
            ?: choices[0]
    }

    /**
     * Aspect-correct center-crop matrix for BOTH portrait phones AND 16:10 landscape tablets
     * (verified math for Samsung Galaxy Tab S9 FE+).
     */
    private fun configureTransform(viewWidth: Int, viewHeight: Int) {
        if (viewWidth == 0 || viewHeight == 0) return
        @Suppress("DEPRECATION")
        val rotation = activity?.windowManager?.defaultDisplay?.rotation ?: Surface.ROTATION_0
        val matrix = Matrix()
        val viewRect = RectF(0f, 0f, viewWidth.toFloat(), viewHeight.toFloat())
        val centerX = viewRect.centerX()
        val centerY = viewRect.centerY()

        if (rotation == Surface.ROTATION_90 || rotation == Surface.ROTATION_270) {
            // Landscape: rotate buffer to match display orientation and fill without stretching
            val bufRect = RectF(0f, 0f, previewSize.height.toFloat(), previewSize.width.toFloat())
            bufRect.offset(centerX - bufRect.centerX(), centerY - bufRect.centerY())
            matrix.setRectToRect(viewRect, bufRect, Matrix.ScaleToFit.FILL)
            val scale = max(
                viewHeight.toFloat() / previewSize.height,
                viewWidth.toFloat() / previewSize.width
            )
            matrix.postScale(scale, scale, centerX, centerY)
            matrix.postRotate(90f * (rotation - 2), centerX, centerY)
        } else {
            // Portrait: center-crop fill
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
