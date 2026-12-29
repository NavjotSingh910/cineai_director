package com.cineai.cineai_director

import android.hardware.camera2.params.ColorSpaceTransform
import android.hardware.camera2.params.RggbChannelVector
import android.util.Rational
import kotlin.math.ln
import kotlin.math.pow

/**
 * Real hardware color science helpers for Android Camera2 manual White Balance.
 * Converts Cinema Kelvin (2500K..10000K) + Tint (-50..+50) into Camera2 RGGB ISP gains
 * using Tanner Helland's blackbody approximation.
 */
object ColorScience {

    fun kelvinToRggbGains(kelvinInput: Int, tintInput: Float = 0f): RggbChannelVector {
        val temp = (kelvinInput.coerceIn(2500, 10000)) / 100.0
        var r: Double
        var g: Double
        var b: Double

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

        // Normalize illuminant relative to green channel, then invert to obtain WB gains.
        // Low Kelvin (warm light, high R / low B) => boost blue gain, reduce red gain to balance.
        // High Kelvin (cool shade, high B / low R) => boost red gain, reduce blue gain to warm.
        val nr = (r / g).coerceAtLeast(0.25)
        val nb = (b / g).coerceAtLeast(0.25)

        val tintFactor = 1.0 + (tintInput.coerceIn(-50f, 50f) / 100.0) * 0.35
        val redGain = ((1.0 / nr) * tintFactor).toFloat().coerceIn(0.6f, 4.0f)
        val greenGain = (1.0 / tintFactor).toFloat().coerceIn(0.6f, 2.0f)
        val blueGain = ((1.0 / nb) * tintFactor).toFloat().coerceIn(0.6f, 4.0f)

        return RggbChannelVector(redGain, greenGain, greenGain, blueGain)
    }

    /**
     * Safe identity 3x3 ColorSpaceTransform required by Camera2 when using
     * COLOR_CORRECTION_MODE_TRANSFORM_MATRIX with manual RGGB gains.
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
