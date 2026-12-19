package com.Aetherion.Resonate.export

import kotlin.math.exp
import kotlin.math.PI

/** Applies a smooth low-frequency attenuation envelope to the incoming deck only. */
internal class OfflineBassDuckProcessor(
    sampleRate: Int,
    private val amount: Double,
    private val durationFrames: Long,
    cutoffHz: Double = 150.0,
) {
    private val alpha: Double
    private var lowLeft = 0.0
    private var lowRight = 0.0
    private var initialized = false

    init {
        require(sampleRate in 8_000..192_000)
        require(amount.isFinite() && amount > 0.0 && amount <= 1.0)
        require(durationFrames > 0L)
        require(cutoffHz.isFinite() && cutoffHz > 0.0 && cutoffHz < sampleRate / 2.0)
        alpha = 1.0 - exp(-2.0 * PI * cutoffHz / sampleRate)
    }

    fun process(stereoPcm16: ShortArray, frames: Int, offsetFrames: Long) {
        require(frames >= 0 && stereoPcm16.size == frames * 2 && offsetFrames >= 0L)
        for (frame in 0 until frames) {
            val frameIndex = offsetFrames + frame
            val left = stereoPcm16[frame * 2].toDouble()
            val right = stereoPcm16[frame * 2 + 1].toDouble()
            if (!initialized) {
                lowLeft = left
                lowRight = right
                initialized = true
            } else {
                lowLeft += alpha * (left - lowLeft)
                lowRight += alpha * (right - lowRight)
            }
            val progress = (frameIndex.toDouble() / durationFrames).coerceIn(0.0, 1.0)
            val lowGain = 1.0 - amount * (1.0 - progress)
            stereoPcm16[frame * 2] = (left - lowLeft + lowLeft * lowGain).toInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
            stereoPcm16[frame * 2 + 1] = (right - lowRight + lowRight * lowGain).toInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
        }
    }
}
