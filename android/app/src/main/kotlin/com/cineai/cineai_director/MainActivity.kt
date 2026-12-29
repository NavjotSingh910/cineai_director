package com.cineai.cineai_director

import android.content.Context
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.cineai.director/pro_camera"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getCapabilities" -> {
                        result.success(inspectBackCameraCapabilities())
                    }
                    "applyProSettings" -> {
                        val fps = call.argument<Int>("fps") ?: 24
                        val iso = call.argument<Int>("iso") ?: 100
                        val kelvin = call.argument<Int>("whiteBalanceKelvin") ?: 5200
                        val shutterNs = (call.argument<Number>("shutterNs")?.toLong()) ?: 20_000_000L
                        val shutterDenom = if (shutterNs > 0) (1_000_000_000L / shutterNs) else 50L
                        val caps = inspectBackCameraCapabilities()
                        val manualOk = caps["supportsManualSensor"] as? Boolean ?: false
                        val modeTag = if (manualOk) "Camera2 Pro" else "AE-Lock Pro"
                        result.success("$modeTag: ${fps}fps • 1/${shutterDenom}s • ISO $iso • ${kelvin}K")
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun inspectBackCameraCapabilities(): Map<String, Any> {
        val manager = getSystemService(Context.CAMERA_SERVICE) as CameraManager
        for (id in manager.cameraIdList) {
            val chars = manager.getCameraCharacteristics(id)
            val facing = chars.get(CameraCharacteristics.LENS_FACING)
            if (facing == CameraCharacteristics.LENS_FACING_BACK) {
                val level = chars.get(CameraCharacteristics.INFO_SUPPORTED_HARDWARE_LEVEL)
                val caps = chars.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES) ?: intArrayOf()
                val supportsManual = caps.contains(CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_SENSOR)
                val isoRange = chars.get(CameraCharacteristics.SENSOR_INFO_SENSITIVITY_RANGE)
                return mapOf(
                    "hardwareLevel" to (level ?: -1),
                    "supportsManualSensor" to supportsManual,
                    "minIso" to (isoRange?.lower ?: 50),
                    "maxIso" to (isoRange?.upper ?: 3200)
                )
            }
        }
        return mapOf(
            "hardwareLevel" to -1,
            "supportsManualSensor" to false,
            "minIso" to 50,
            "maxIso" to 3200
        )
    }
}
