package com.cineai.cineai_director

import android.hardware.camera2.CameraMetadata
import android.hardware.camera2.params.ColorSpaceTransform
import android.hardware.camera2.params.RggbChannelVector
import android.util.Rational
import kotlin.math.ln
import kotlin.math.pow

/**
 * Universal hardware color science helpers for Android Camera2.
 *
 * IMPORTANT (Verified on Samsung Galaxy Tab S9 FE+ & budget/Exynos/MediaTek sensors):
 * Bypassing the sensor's native Color Correction Matrix (CCM) with an identity matrix
 * causes a strong greenish-yellow shift on whites and bright screens.
 *
 * Default strategy ("Factory-Safe Cinema WB"):
 *   Map Kelvin targets to calibrated hardware CONTROL_AWB_MODE presets while keeping
 *   the sensor's real factory CCM intact (plus optional CONTROL_AWB_LOCK to freeze tint).
 *
 * Raw RGGB manual gains are kept strictly opt-in for verified LEVEL_3 devices only.
 */
object ColorScience {

    fun kelvinToAwbPreset(kelvin: Int): Int {
        return when {
            kelvin <= 3200 -> CameraMetadata.CONTROL_AWB_MODE_INCANDESCENT
            kelvin <= 3800 -> CameraMetadata.CONTROL_AWB_MODE_WARM_FLUORESCENT
            kelvin <= 4400 -> CameraMetadata.CONTROL_AWB_MODE_FLUORESCENT
            kelvin <= 5500 -> CameraMetadata.CONTROL_AWB_MODE_DAYLIGHT
            kelvin <= 6400 -> CameraMetadata.CONTROL_AWB_MODE_CLOUDY_DAYLIGHT
            else -> CameraMetadata.CONTROL_AWB_MODE_SHADE
        }
    }

    fun awbPresetLabel(mode: Int): String {
        return when (mode) {
            CameraMetadata.CONTROL_AWB_MODE_INCANDESCENT -> "3000K INC"
            CameraMetadata.CONTROL_AWB_MODE_WARM_FLUORESCENT -> "3600K WFL"
            CameraMetadata.CONTROL_AWB_MODE_FLUORESCENT -> "4200K FLR"
            CameraMetadata.CONTROL_AWB_MODE_DAYLIGHT -> "5200K DAY"
            CameraMetadata.CONTROL_AWB_MODE_CLOUDY_DAYLIGHT -> "6000K CLD"
            CameraMetadata.CONTROL_AWB_MODE_SHADE -> "6800K SHD"
            else -> "AWB"
        }
    }

    /**
     * Opt-in raw RGGB gains (only for verified LEVEL_3 hardware with explicit user toggle).
     * Gently clamped to prevent extreme channel clipping or green casts.
     */
    fun kelvinToRggbGains(kelvinInput: Int, tintInput: Float = 0f): RggbChannelVector {
        val temp = (kelvinInput.coerceIn(2800, 9000)) / 100.0
        val r: Double
        val g: Double
        val b: Double

        if (temp <= 66.0) {
            r = 255.0
            g = (99.4708025861 * ln(temp) - 161.1195681661).coerceIn(1.0, 255.0)
            b = if (temp <= 19.0) {
                1.0
            } else {
                (138.5177312231 * ln(temp - 10.0) - 305.0447927307).coerceIn(1.0, 255.0)
            }
        } else {
            r = (329.698727446 * (temp - 60.0).pow(-0.1332047592)).coerceIn(1.0, 255.0)
            g = (288.1221695283 * (temp - 60.0).pow(-0.0755148492)).coerceIn(1.0, 255.0)
            b = 255.0
        }

        val nr = (r / g).coerceAtLeast(0.45)
        val nb = (b / g).coerceAtLeast(0.45)

        val tintFactor = 1.0 + (tintInput.coerceIn(-50f, 50f) / 100.0) * 0.25
        val redGain = ((1.0 / nr) * tintFactor).toFloat().coerceIn(0.8f, 2.8f)
        val greenGain = (1.0 / tintFactor).toFloat().coerceIn(0.85f, 1.35f)
        val blueGain = ((1.0 / nb) * tintFactor).toFloat().coerceIn(0.8f, 2.8f)

        return RggbChannelVector(redGain, greenGain, greenGain, blueGain)
    }

    /**
     * Identity matrix only used when rawSensorWb is explicitly enabled on LEVEL_3 sensors.
     */
    fun identityTransform(): ColorSpaceTransform {
        return ColorSpaceTransform(
            arrayOf(
                Rational(1, 1), Rational(0, 1), Rational(0, 1),
                Rational(0, 1), Rational(1, 1), Rational(0, 1),
                Rational(0, 1), Rational(0, 1), Rational(1, 1)
            )
        )
    }
}
