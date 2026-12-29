package com.cineai.cineai_director

import android.graphics.ImageFormat
import android.media.Image
import android.util.Log
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.Face
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetectorOptions
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Real-time on-device Camera2 YUV_420_888 analyzer + Google ML Kit Face Detector.
 * Runs 100% offline with zero internet:
 *  - 64-bin Luma + RGB Histograms
 *  - Real Highlight/Shadow Clipping % + Zebra mask (24x16 grid)
 *  - Real Sobel Edge Clutter + Focus Peaking mask (24x16 grid)
 *  - Directional Light Map (Left/Right/Top/Bottom/Center luminance) & Kelvin estimate
 *  - On-device ML Kit Face Detection (headroom %, eye-line %, tilt, yaw, face luminance)
 */
class FrameAnalyzer {
    companion object {
        private const val TAG = "CineAIAnalyzer"
        private const val GRID_W = 24
        private const val GRID_H = 16
        private const val HIST_BINS = 64
        private const val FACE_MIN_INTERVAL_MS = 180L
    }

    private val faceDetector by lazy {
        val opts = FaceDetectorOptions.Builder()
            .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_FAST)
            .setLandmarkMode(FaceDetectorOptions.LANDMARK_MODE_NONE)
            .setClassificationMode(FaceDetectorOptions.CLASSIFICATION_MODE_ALL)
            .setMinFaceSize(0.11f)
            .enableTracking()
            .build()
        FaceDetection.getClient(opts)
    }

    private val faceBusy = AtomicBoolean(false)
    @Volatile private var lastFaceDispatchMs = 0L
    @Volatile private var cachedFaces: List<Map<String, Any>> = emptyList()
    @Volatile private var cachedFaceAvgLum: Double = -1.0
    @Volatile var enableZebras: Boolean = true
    @Volatile var enablePeaking: Boolean = true
    @Volatile var enableFaceDetection: Boolean = true

    fun close() {
        try {
            faceDetector.close()
        } catch (_: Exception) {
        }
    }

    fun analyze(
        image: Image,
        rotationDeg: Int,
        isFrontCamera: Boolean
    ): Map<String, Any>? {
        if (image.format != ImageFormat.YUV_420_888 || image.planes.size < 3) {
            return null
        }

        val srcW = image.width
        val srcH = image.height
        if (srcW <= 0 || srcH <= 0) return null

        val yPlane = image.planes[0]
        val uPlane = image.planes[1]
        val vPlane = image.planes[2]

        val yBuf = yPlane.buffer
        val uBuf = uPlane.buffer
        val vBuf = vPlane.buffer

        val yRowStride = yPlane.rowStride
        val yPixStride = yPlane.pixelStride
        val uvRowStride = uPlane.rowStride
        val uvPixStride = uPlane.pixelStride

        // Optionally kick off asynchronous ML Kit Face Detection on NV21 copy
        val nowMs = System.currentTimeMillis()
        if (enableFaceDetection &&
            nowMs - lastFaceDispatchMs >= FACE_MIN_INTERVAL_MS &&
            faceBusy.compareAndSet(false, true)
        ) {
            lastFaceDispatchMs = nowMs
            try {
                val nv21 = yuv420ToNv21(image)
                if (nv21 != null) {
                    val input = InputImage.fromByteArray(
                        nv21, srcW, srcH, rotationDeg, InputImage.IMAGE_FORMAT_NV21
                    )
                    val dispW = if (rotationDeg == 90 || rotationDeg == 270) srcH else srcW
                    val dispH = if (rotationDeg == 90 || rotationDeg == 270) srcW else srcH
                    faceDetector.process(input)
                        .addOnSuccessListener { faces ->
                            cachedFaces = mapFaces(faces, dispW, dispH, isFrontCamera)
                        }
                        .addOnFailureListener { e ->
                            Log.w(TAG, "ML Kit face error: ${e.message}")
                        }
                        .addOnCompleteListener {
                            faceBusy.set(false)
                        }
                } else {
                    faceBusy.set(false)
                }
            } catch (e: Exception) {
                faceBusy.set(false)
                Log.w(TAG, "Face dispatch failed: ${e.message}")
            }
        }

        // Work on a compact 72x48 display-oriented sample grid for ultra-fast <5ms math
        val sampleW = 72
        val sampleH = 48
        val lumGrid = FloatArray(sampleW * sampleH)
        val lumaHist = IntArray(HIST_BINS)
        val rHist = IntArray(HIST_BINS)
        val gHist = IntArray(HIST_BINS)
        val bHist = IntArray(HIST_BINS)

        var sumLum = 0.0
        var sumLumSq = 0.0
        var sumR = 0.0
        var sumG = 0.0
        var sumB = 0.0
        var highlights = 0
        var shadows = 0

        var leftSum = 0.0; var leftCnt = 0
        var rightSum = 0.0; var rightCnt = 0
        var topSum = 0.0; var topCnt = 0
        var bottomSum = 0.0; var bottomCnt = 0
        var centerSum = 0.0; var centerCnt = 0

        val zebraMax = IntArray(GRID_W * GRID_H)
        val rotNorm = ((rotationDeg % 360) + 360) % 360

        for (dy in 0 until sampleH) {
            val ny = dy.toFloat() / (sampleH - 1).coerceAtLeast(1)
            for (dx in 0 until sampleW) {
                var nx = dx.toFloat() / (sampleW - 1).coerceAtLeast(1)
                if (isFrontCamera) {
                    nx = 1f - nx
                }

                // Map display normalized (nx, ny) back to sensor coordinates
                val sxNorm: Float
                val syNorm: Float
                when (rotNorm) {
                    90 -> {
                        sxNorm = ny
                        syNorm = 1f - nx
                    }
                    180 -> {
                        sxNorm = 1f - nx
                        syNorm = 1f - ny
                    }
                    270 -> {
                        sxNorm = 1f - ny
                        syNorm = nx
                    }
                    else -> {
                        sxNorm = nx
                        syNorm = ny
                    }
                }

                val sx = (sxNorm * (srcW - 1)).roundToInt().coerceIn(0, srcW - 1)
                val sy = (syNorm * (srcH - 1)).roundToInt().coerceIn(0, srcH - 1)

                val yIndex = sy * yRowStride + sx * yPixStride
                val yVal = if (yIndex in 0 until yBuf.limit()) (yBuf.get(yIndex).toInt() and 0xFF) else 128

                val uvx = (sx / 2).coerceIn(0, (srcW / 2 - 1).coerceAtLeast(0))
                val uvy = (sy / 2).coerceIn(0, (srcH / 2 - 1).coerceAtLeast(0))
                val uvIndex = uvy * uvRowStride + uvx * uvPixStride
                val uVal = if (uvIndex in 0 until uBuf.limit()) (uBuf.get(uvIndex).toInt() and 0xFF) - 128 else 0
                val vVal = if (uvIndex in 0 until vBuf.limit()) (vBuf.get(uvIndex).toInt() and 0xFF) - 128 else 0

                val r = (yVal + 1.402f * vVal).roundToInt().coerceIn(0, 255)
                val g = (yVal - 0.344136f * uVal - 0.714136f * vVal).roundToInt().coerceIn(0, 255)
                val b = (yVal + 1.772f * uVal).roundToInt().coerceIn(0, 255)

                val lum = yVal.toFloat()
                lumGrid[dy * sampleW + dx] = lum

                lumaHist[(yVal * HIST_BINS) / 256]++
                rHist[(r * HIST_BINS) / 256]++
                gHist[(g * HIST_BINS) / 256]++
                bHist[(b * HIST_BINS) / 256]++

                sumLum += lum
                sumLumSq += lum * lum
                sumR += r
                sumG += g
                sumB += b

                if (yVal >= 240) highlights++
                if (yVal <= 15) shadows++

                if (dx < sampleW / 2) { leftSum += lum; leftCnt++ } else { rightSum += lum; rightCnt++ }
                if (dy < sampleH / 3) { topSum += lum; topCnt++ }
                if (dy >= (sampleH * 2) / 3) { bottomSum += lum; bottomCnt++ }
                if (dx in (sampleW / 4)..(sampleW * 3 / 4) && dy in (sampleH / 4)..(sampleH * 3 / 4)) {
                    centerSum += lum; centerCnt++
                }

                if (enableZebras) {
                    val gx = (dx * GRID_W) / sampleW
                    val gy = (dy * GRID_H) / sampleH
                    val cellIdx = gy * GRID_W + gx
                    if (yVal > zebraMax[cellIdx]) zebraMax[cellIdx] = yVal
                }
            }
        }

        val total = (sampleW * sampleH).toDouble()
        val avgLum = sumLum / total
        val variance = max(0.0, (sumLumSq / total) - (avgLum * avgLum))
        val stdDev = sqrt(variance)

        val avgR = max(1.0, sumR / total)
        val avgB = max(1.0, sumB / total)
        val rbRatio = avgR / avgB
        val rawKelvin = (5600.0 / rbRatio.pow(0.78)).roundToInt().coerceIn(2800, 7500)
        val estimatedKelvin = ((rawKelvin + 50) / 100) * 100

        // Sobel edge magnitude for clutter score + focus peaking grid
        val peakingGrid = IntArray(GRID_W * GRID_H)
        var edgeHits = 0
        var edgeSamples = 0
        var maxEdge = 1f

        for (y in 1 until sampleH - 1) {
            for (x in 1 until sampleW - 1) {
                val gx = -lumGrid[(y - 1) * sampleW + (x - 1)] + lumGrid[(y - 1) * sampleW + (x + 1)] -
                    2f * lumGrid[y * sampleW + (x - 1)] + 2f * lumGrid[y * sampleW + (x + 1)] -
                    lumGrid[(y + 1) * sampleW + (x - 1)] + lumGrid[(y + 1) * sampleW + (x + 1)]
                val gy = -lumGrid[(y - 1) * sampleW + (x - 1)] - 2f * lumGrid[(y - 1) * sampleW + x] -
                    lumGrid[(y - 1) * sampleW + (x + 1)] + lumGrid[(y + 1) * sampleW + (x - 1)] +
                    2f * lumGrid[(y + 1) * sampleW + x] + lumGrid[(y + 1) * sampleW + (x + 1)]
                val mag = sqrt(gx * gx + gy * gy)
                if (mag > 48f) edgeHits++
                edgeSamples++
                if (enablePeaking) {
                    val cellIdx = ((y * GRID_H) / sampleH) * GRID_W + ((x * GRID_W) / sampleW)
                    val mInt = mag.roundToInt()
                    if (mInt > peakingGrid[cellIdx]) peakingGrid[cellIdx] = mInt
                    if (mag > maxEdge) maxEdge = mag
                }
            }
        }
        val clutterScore = ((edgeHits.toDouble() / max(1, edgeSamples)) * 185.0).coerceIn(0.0, 100.0)
        // Compute a sharpness score (higher = crisper focus!)
        val focusSharpness = ((peakingGrid.average() / 180.0) * 100.0).coerceIn(0.0, 100.0)

        // Normalize peaking grid to 0..255
        if (enablePeaking) {
            val scale = 255f / max(maxEdge, 90f)
            for (i in peakingGrid.indices) {
                peakingGrid[i] = (peakingGrid[i] * scale).roundToInt().coerceIn(0, 255)
            }
        }

        val leftLum = leftSum / max(1, leftCnt)
        val rightLum = rightSum / max(1, rightCnt)
        val topLum = topSum / max(1, topCnt)
        val bottomLum = bottomSum / max(1, bottomCnt)
        val centerLum = centerSum / max(1, centerCnt)

        val brightest = when {
            topLum > avgLum + 15 && topLum >= leftLum && topLum >= rightLum -> "Top"
            leftLum > rightLum + 10 -> "Left"
            rightLum > leftLum + 10 -> "Right"
            else -> "Center"
        }

        // Enrich primary face with actual face luminance from lumGrid
        val faces = cachedFaces
        val enrichedFaces = if (faces.isNotEmpty()) {
            faces.mapIndexed { idx, f ->
                val l = ((f["left"] as? Double) ?: 0.3) * (sampleW - 1)
                val t = ((f["top"] as? Double) ?: 0.2) * (sampleH - 1)
                val r = ((f["right"] as? Double) ?: 0.7) * (sampleW - 1)
                val b = ((f["bottom"] as? Double) ?: 0.7) * (sampleH - 1)
                val fLum = sampleRegionLuminance(
                    lumGrid, sampleW, sampleH,
                    l.roundToInt(), t.roundToInt(), r.roundToInt(), b.roundToInt()
                )
                if (idx == 0) cachedFaceAvgLum = fLum
                f.toMutableMap().apply { put("faceLum", fLum) }
            }
        } else {
            cachedFaceAvgLum = -1.0
            emptyList()
        }

        // Calculate backlight delta specifically using real face vs rest of frame when face exists
        val bgDelta = if (cachedFaceAvgLum >= 0) {
            avgLum - cachedFaceAvgLum
        } else {
            topLum - centerLum
        }

        return mapOf(
            "avgLum" to avgLum,
            "contrast" to stdDev,
            "highlightClipPct" to (highlights / total) * 100.0,
            "shadowClipPct" to (shadows / total) * 100.0,
            "estimatedKelvin" to estimatedKelvin,
            "edgeClutterScore" to clutterScore,
            "focusSharpness" to focusSharpness,
            "brightestQuadrant" to brightest,
            "leftLum" to leftLum,
            "rightLum" to rightLum,
            "topLum" to topLum,
            "bottomLum" to bottomLum,
            "centerLum" to centerLum,
            "faceBgDelta" to bgDelta,
            "lumaHist" to normalizeHist(lumaHist),
            "rHist" to normalizeHist(rHist),
            "gHist" to normalizeHist(gHist),
            "bHist" to normalizeHist(bHist),
            "zebraGrid" to if (enableZebras) zebraMax.toList() else emptyList<Int>(),
            "peakingGrid" to if (enablePeaking) peakingGrid.toList() else emptyList<Int>(),
            "gridW" to GRID_W,
            "gridH" to GRID_H,
            "faces" to enrichedFaces
        )
    }

    private fun sampleRegionLuminance(
        lumGrid: FloatArray,
        w: Int,
        h: Int,
        l: Int,
        t: Int,
        r: Int,
        b: Int
    ): Double {
        val x0 = min(l, r).coerceIn(0, w - 1)
        val x1 = max(l, r).coerceIn(x0, w - 1)
        val y0 = min(t, b).coerceIn(0, h - 1)
        val y1 = max(t, b).coerceIn(y0, h - 1)
        var sum = 0.0
        var cnt = 0
        for (y in y0..y1) {
            for (x in x0..x1) {
                sum += lumGrid[y * w + x]
                cnt++
            }
        }
        return if (cnt > 0) sum / cnt else 120.0
    }

    private fun normalizeHist(hist: IntArray): List<Double> {
        var peak = 1
        for (v in hist) if (v > peak) peak = v
        val out = ArrayList<Double>(hist.size)
        for (v in hist) out.add((v.toDouble() / peak).coerceIn(0.0, 1.0))
        return out
    }

    private fun mapFaces(
        faces: List<Face>,
        dispW: Int,
        dispH: Int,
        isFront: Boolean
    ): List<Map<String, Any>> {
        if (faces.isEmpty() || dispW <= 0 || dispH <= 0) return emptyList()
        return faces.take(4).map { face ->
            val box = face.boundingBox
            var left = (box.left.toDouble() / dispW).coerceIn(0.0, 1.0)
            var right = (box.right.toDouble() / dispW).coerceIn(0.0, 1.0)
            val top = (box.top.toDouble() / dispH).coerceIn(0.0, 1.0)
            val bottom = (box.bottom.toDouble() / dispH).coerceIn(0.0, 1.0)
            if (isFront) {
                val nl = 1.0 - right
                val nr = 1.0 - left
                left = nl
                right = nr
            }
            val eyeLinePct = (top + (bottom - top) * 0.35) * 100.0
            val headroomPct = top * 100.0
            mapOf(
                "left" to left,
                "top" to top,
                "right" to right,
                "bottom" to bottom,
                "headroomPct" to headroomPct,
                "eyeLinePct" to eyeLinePct,
                "tiltZ" to face.headEulerAngleZ.toDouble(),
                "yawY" to face.headEulerAngleY.toDouble(),
                "smile" to (face.smilingProbability ?: -1f).toDouble(),
                "trackingId" to (face.trackingId ?: -1)
            )
        }
    }

    /**
     * Stride-safe YUV_420_888 -> NV21 conversion so ML Kit never crashes on OEM padding bytes.
     */
    private fun yuv420ToNv21(image: Image): ByteArray? {
        val width = image.width
        val height = image.height
        val ySize = width * height
        val uvSize = ySize / 2
        val nv21 = ByteArray(ySize + uvSize)

        val yPlane = image.planes[0]
        val uPlane = image.planes[1]
        val vPlane = image.planes[2]

        val yBuf = yPlane.buffer
        val uBuf = uPlane.buffer
        val vBuf = vPlane.buffer

        val yRowStride = yPlane.rowStride
        val yPixStride = yPlane.pixelStride
        var pos = 0
        if (yPixStride == 1 && yRowStride == width) {
            yBuf.rewind()
            yBuf.get(nv21, 0, ySize)
            pos = ySize
        } else {
            for (row in 0 until height) {
                val rowStart = row * yRowStride
                for (col in 0 until width) {
                    val idx = rowStart + col * yPixStride
                    nv21[pos++] = if (idx in 0 until yBuf.limit()) yBuf.get(idx) else 0
                }
            }
        }

        val chromaH = height / 2
        val chromaW = width / 2
        val vRowStride = vPlane.rowStride
        val vPixStride = vPlane.pixelStride
        val uRowStride = uPlane.rowStride
        val uPixStride = uPlane.pixelStride

        for (row in 0 until chromaH) {
            val vRowStart = row * vRowStride
            val uRowStart = row * uRowStride
            for (col in 0 until chromaW) {
                val vIdx = vRowStart + col * vPixStride
                val uIdx = uRowStart + col * uPixStride
                if (pos + 1 < nv21.size) {
                    nv21[pos++] = if (vIdx in 0 until vBuf.limit()) vBuf.get(vIdx) else 128.toByte()
                    nv21[pos++] = if (uIdx in 0 until uBuf.limit()) uBuf.get(uIdx) else 128.toByte()
                }
            }
        }
        return nv21
    }
}
