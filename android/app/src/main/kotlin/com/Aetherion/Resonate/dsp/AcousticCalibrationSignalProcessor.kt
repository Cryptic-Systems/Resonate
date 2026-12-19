package com.aetherion.resonate.dsp

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Deterministic signal and measurement primitives for route-specific acoustic calibration.
 *
 * The host must play these signals through the selected output and capture the response
 * with an unprocessed microphone path. The resulting curve is relative, not an absolute
 * SPL measurement; microphone placement and room noise still affect confidence.
 */
internal object AcousticCalibrationSignalProcessor {
    val bandFrequenciesHz = floatArrayOf(50f, 100f, 200f, 400f, 800f, 1600f, 3200f, 6400f)

    fun createTone(
        frequencyHz: Float,
        sampleRateHz: Int,
        frameCount: Int,
        amplitude: Float = 0.12f,
    ): ShortArray {
        require(frequencyHz.isFinite() && frequencyHz > 0f)
        require(sampleRateHz >= 16000)
        require(frameCount >= 256)
        require(amplitude.isFinite() && amplitude in 0.01f..0.25f)
        require(frequencyHz < sampleRateHz * 0.45f)

        return ShortArray(frameCount) { index ->
            val fadeFrames = minOf(frameCount / 8, sampleRateHz / 20).coerceAtLeast(1)
            val fadeIn = (index.toFloat() / fadeFrames).coerceIn(0f, 1f)
            val fadeOut = ((frameCount - 1 - index).toFloat() / fadeFrames).coerceIn(0f, 1f)
            val envelope = minOf(fadeIn, fadeOut)
            val sample = sin(2.0 * PI * frequencyHz * index / sampleRateHz) *
                amplitude * envelope
            (sample * Short.MAX_VALUE).toInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
        }
    }

    /** Returns the captured fundamental level in dBFS, or null for invalid/inaudible input. */
    fun measureToneDbfs(
        samples: ShortArray,
        sampleRateHz: Int,
        frequencyHz: Float,
    ): Float? {
        if (samples.size < 1024 || sampleRateHz < 16000 ||
            !frequencyHz.isFinite() || frequencyHz <= 0f ||
            frequencyHz >= sampleRateHz * 0.45f
        ) return null

        // Ignore the first and last 10% to avoid playback/capture scheduling and tone fades.
        val start = samples.size / 10
        val end = samples.size - start
        val count = end - start
        if (count < 512) return null

        val omega = 2.0 * PI * frequencyHz / sampleRateHz
        val coefficient = 2.0 * cos(omega)
        var q1 = 0.0
        var q2 = 0.0
        var totalSquare = 0.0
        for (i in start until end) {
            val sample = samples[i].toDouble() / Short.MAX_VALUE
            val q0 = sample + coefficient * q1 - q2
            q2 = q1
            q1 = q0
            totalSquare += sample * sample
        }
        val power = (q1 * q1 + q2 * q2 - coefficient * q1 * q2).coerceAtLeast(0.0)
        val fundamentalRms = sqrt(power) * 2.0 / count
        val totalRms = sqrt(totalSquare / count)
        if (!fundamentalRms.isFinite() || !totalRms.isFinite() ||
            fundamentalRms <= 1e-5 || totalRms <= 1e-5
        ) return null

        val dbfs = (20.0 * ln(fundamentalRms) / ln(10.0)).toFloat()
        return dbfs.takeIf { it.isFinite() && it in -100f..0f }
    }

    /** A conservative signal-quality score; silence and grossly distorted captures fail. */
    fun confidence(samples: ShortArray, sampleRateHz: Int, frequencyHz: Float): Float {
        val level = measureToneDbfs(samples, sampleRateHz, frequencyHz) ?: return 0f
        val start = samples.size / 10
        val end = samples.size - start
        var squareSum = 0.0
        for (index in start until end) {
            val sample = samples[index].toDouble() / Short.MAX_VALUE
            squareSum += sample * sample
        }
        val rms = squareSum / (end - start)
        if (!rms.isFinite() || rms <= 1e-10) return 0f
        val totalDbfs = (10.0 * ln(rms) / ln(10.0)).toFloat()
        val margin = (level - totalDbfs).coerceIn(0f, 12f)
        return ((margin - 0.5f) / 4f).coerceIn(0f, 1f)
    }

    fun relativeBandLevelsDb(levelsDb: FloatArray): FloatArray? {
        if (levelsDb.size != bandFrequenciesHz.size ||
            levelsDb.any { !it.isFinite() || it !in -100f..0f }
        ) return null
        val reference = levelsDb.average().toFloat()
        return FloatArray(levelsDb.size) { (levelsDb[it] - reference).coerceIn(-24f, 24f) }
    }
}
