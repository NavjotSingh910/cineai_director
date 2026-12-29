package com.cineai.cineai_director

import android.app.Activity
import android.content.Context
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val VIEW_TYPE = "com.cineai.director/camera_view"
        private const val METHOD_CHANNEL = "com.cineai.director/pro_camera"
        private const val TELEMETRY_CHANNEL = "com.cineai.director/telemetry"
    }

    private var activeCameraView: ProCameraView? = null
    private var telemetrySink: EventChannel.EventSink? = null
    private val ioExecutor = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // 1. Live telemetry stream (64-bin RGB/Luma histogram, zebras, peaking, ML Kit faces)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, TELEMETRY_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    telemetrySink = events
                }

                override fun onCancel(arguments: Any?) {
                    telemetrySink = null
                }
            })

        // 2. Register native Camera2 Pro PlatformView
        flutterEngine.platformViewsController.registry.registerViewFactory(
            VIEW_TYPE,
            ProCameraViewFactory(this) { view ->
                activeCameraView = view
            }
        )

        // 3. Hardware Control MethodChannel (shared contract with Phase 2 iOS AVFoundation)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                val cam = activeCameraView
                when (call.method) {
                    "getCapabilities" -> {
                        if (cam != null) {
                            result.success(cam.getCapabilities())
                        } else {
                            result.success(ProCameraView.inspectDefaultCapabilities(applicationContext))
                        }
                    }

                    "applyProSettings" -> {
                        val args = (call.arguments as? Map<*, *>)?.entries
                            ?.associate { (k, v) -> k.toString() to v } ?: emptyMap()
                        if (cam != null) {
                            result.success(cam.applyProSettings(args))
                        } else {
                            result.success("Camera initializing...")
                        }
                    }

                    "setZoom" -> {
                        val zoom = (call.argument<Number>("zoom")?.toFloat()) ?: 1.0f
                        result.success((cam?.setZoom(zoom) ?: zoom).toDouble())
                    }

                    "switchLens" -> {
                        val target = call.argument<String>("lens") ?: "1x"
                        result.success(cam?.switchLens(target) ?: mapOf("ok" to false))
                    }

                    "setFocusPoint" -> {
                        val x = call.argument<Double>("x") ?: 0.5
                        val y = call.argument<Double>("y") ?: 0.5
                        cam?.setFocusPoint(x, y)
                        result.success(true)
                    }

                    "rebalanceExposure" -> {
                        val ev = call.argument<Double>("ev") ?: -0.3
                        val relock = call.argument<Boolean>("relock") ?: false
                        result.success(cam?.rebalanceExposure(ev, relock) ?: "Rebalanced")
                    }

                    "resetToAuto" -> {
                        result.success(cam?.resetToAuto() ?: "Reset to Auto")
                    }

                    "setAnalysisConfig" -> {
                        val args = (call.arguments as? Map<*, *>)?.entries
                            ?.associate { (k, v) -> k.toString() to v } ?: emptyMap()
                        cam?.setAnalysisConfig(args)
                        result.success(true)
                    }

                    "captureScoutFrame" -> {
                        val maxWidth = call.argument<Int>("maxWidth") ?: 720
                        val quality = call.argument<Int>("quality") ?: 78
                        val bmp = cam?.grabPreviewBitmap()
                        if (cam == null || bmp == null) {
                            result.success(null)
                        } else {
                            ioExecutor.execute {
                                val bytes = cam.encodeScoutBitmap(bmp, maxWidth, quality)
                                runOnUiThread { result.success(bytes) }
                            }
                        }
                    }

                    "startRecording" -> {
                        val quality = call.argument<String>("quality") ?: "1080p"
                        val fps = call.argument<Int>("fps") ?: 24
                        val audioMode = call.argument<String>("audioMode") ?: "studio"
                        result.success(cam?.startRecording(quality, fps, audioMode) ?: mapOf("ok" to false))
                    }

                    "getAudioStatus" -> {
                        result.success(
                            cam?.getAudioStatus() ?: mapOf(
                                "headphonesConnected" to false,
                                "bluetoothConnected" to false,
                                "externalMicConnected" to false,
                                "activeMicLabel" to "INT MIC"
                            )
                        )
                    }

                    "openTtsSettings" -> {
                        try {
                            val intent = Intent("com.android.settings.TTS_SETTINGS").apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }

                    "stopRecording" -> {
                        result.success(cam?.stopRecording() ?: mapOf("ok" to false))
                    }

                    "getLastClips" -> {
                        result.success(cam?.getLastClips() ?: emptyList<Map<String, Any>>())
                    }

                    "pauseCamera" -> {
                        cam?.pauseCamera()
                        result.success(true)
                    }

                    "resumeCamera" -> {
                        cam?.resumeCamera()
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }
    }

    fun emitTelemetry(payload: Map<String, Any>) {
        telemetrySink?.success(payload)
    }

    override fun onPause() {
        super.onPause()
        activeCameraView?.pauseCamera()
    }

    override fun onResume() {
        super.onResume()
        activeCameraView?.resumeCamera()
    }

    override fun onDestroy() {
        ioExecutor.shutdown()
        super.onDestroy()
    }

    private inner class ProCameraViewFactory(
        private val activity: Activity,
        private val onCreated: (ProCameraView) -> Unit
    ) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
        override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
            val view = ProCameraView(context, activity) { payload ->
                emitTelemetry(payload)
            }
            onCreated(view)
            return view
        }
    }
}
