package com.Aetherion.Resonate.export

import kotlin.math.PI
import kotlin.math.floor
import kotlin.math.roundToInt
import kotlin.math.roundToLong
import kotlin.math.sin

/**
 * Streaming windowed-sinc PCM16 resampler.
 *
 * Uses a Blackman-windowed low-pass sinc kernel with a cutoff scaled for
 * downsampling. A bounded rolling source-frame window is retained across
 * decoder blocks; output is therefore independent of decoder block partitioning.
 * The final edge is extended with the last source sample to preserve the
 * manifest's rounded duration-derived frame count.
 */
internal class OfflinePcmNormalizer(
    private val sourceSampleRate: Int,
    private val sourceChannels: Int,
    private val targetSampleRate: Int,
) {
    private val sourceFramesPerOutputFrame: Double
    private val cutoff: Double
    private val radius = FILTER_RADIUS
    private val sourceWindow = HashMap<Long, Frame>()
    private var sourceFramesSeen = 0L
    private var outputFramesEmitted = 0L
    private var nextSourcePosition = 0.0
    private var firstFrame: Frame? = null
    private var lastFrame: Frame? = null
    private var finished = false

    private data class Frame(val left: Int, val right: Int)

    init {
        require(sourceSampleRate in 8_000..192_000) { "Unsupported source sample rate." }
        require(targetSampleRate in 8_000..96_000) { "Unsupported target sample rate." }
        require(sourceChannels in 1..2) { "Only mono and stereo PCM are supported." }
        sourceFramesPerOutputFrame = sourceSampleRate.toDouble() / targetSampleRate
        cutoff = minOf(1.0, targetSampleRate.toDouble() / sourceSampleRate) * 0.94
    }

    /** Returns interleaved stereo PCM16. Only the filter's bounded history is retained. */
    fun process(samples: ShortArray): ShortArray {
        check(!finished) { "Normalizer has already been finished." }
        require(samples.size % sourceChannels == 0) { "Input contains a partial PCM frame." }
        val frames = samples.size / sourceChannels
        if (frames == 0) return ShortArray(0)
        if (sourceSampleRate == targetSampleRate) {
            val output = ShortArray(frames * 2)
            for (index in 0 until frames) {
                val sampleOffset = index * sourceChannels
                val left = samples[sampleOffset].toInt()
                val right = if (sourceChannels == 1) left else samples[sampleOffset + 1].toInt()
                output[index * 2] = left.toShort()
                output[index * 2 + 1] = right.toShort()
                val frame = Frame(left, right)
                if (firstFrame == null) firstFrame = frame
                lastFrame = frame
            }
            sourceFramesSeen += frames
            outputFramesEmitted += frames
            return output
        }

        for (index in 0 until frames) {
            val sampleOffset = index * sourceChannels
            val left = samples[sampleOffset].toInt()
            val right = if (sourceChannels == 1) left else samples[sampleOffset + 1].toInt()
            val frame = Frame(left, right)
            val absoluteIndex = sourceFramesSeen++
            if (firstFrame == null) firstFrame = frame
            lastFrame = frame
            sourceWindow[absoluteIndex] = frame
        }
        return emitAvailable(final = false)
    }

    /** Flushes the right edge and returns the remaining duration-preserving frames. */
    fun finish(): ShortArray {
        if (finished) return ShortArray(0)
        finished = true
        if (sourceFramesSeen == 0L) return ShortArray(0)
        return emitAvailable(final = true)
    }

    private fun emitAvailable(final: Boolean): ShortArray {
        val expectedFrames = (sourceFramesSeen.toDouble() * targetSampleRate /
            sourceSampleRate).roundToLong()
        val available = if (final) {
            expectedFrames - outputFramesEmitted
        } else {
            var count = 0L
            var position = nextSourcePosition
            val lastIndex = sourceFramesSeen - 1L
            while (position + radius <= lastIndex.toDouble()) {
                count++
                position += sourceFramesPerOutputFrame
            }
            count
        }.coerceAtLeast(0L)
        require(available <= Int.MAX_VALUE / 2) { "Resampled PCM block is too large." }
        val output = ShortArray(available.toInt() * 2)
        var write = 0
        repeat(available.toInt()) {
            val center = floor(nextSourcePosition).toLong()
            var leftSum = 0.0
            var rightSum = 0.0
            var weightSum = 0.0
            for (tap in -radius..radius) {
                val sourceIndex = center + tap
                val distance = nextSourcePosition - sourceIndex
                val normalizedDistance = distance / radius
                if (kotlin.math.abs(normalizedDistance) > 1.0) continue
                val window = 0.42 + 0.5 * kotlin.math.cos(PI * normalizedDistance) +
                    0.08 * kotlin.math.cos(2.0 * PI * normalizedDistance)
                val weight = cutoff * sinc(cutoff * distance) * window
                val frame = when {
                    sourceIndex < 0L -> firstFrame!!
                    sourceIndex >= sourceFramesSeen -> lastFrame!!
                    else -> sourceWindow[sourceIndex]
                        ?: throw IllegalStateException("Resampler history was discarded too early.")
                }
                leftSum += frame.left * weight
                rightSum += frame.right * weight
                weightSum += weight
            }
            val left = if (kotlin.math.abs(weightSum) < 1e-12) 0 else (leftSum / weightSum).roundToInt()
            val right = if (kotlin.math.abs(weightSum) < 1e-12) 0 else (rightSum / weightSum).roundToInt()
            output[write++] = left.coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
            output[write++] = right.coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
            outputFramesEmitted++
            nextSourcePosition += sourceFramesPerOutputFrame
        }

        val earliestNeeded = floor(nextSourcePosition).toLong() - radius - 1L
        val iterator = sourceWindow.keys.iterator()
        while (iterator.hasNext()) {
            if (iterator.next() < earliestNeeded) iterator.remove()
        }
        return output
    }

    private fun sinc(value: Double): Double =
        if (kotlin.math.abs(value) < 1e-12) 1.0 else sin(PI * value) / (PI * value)

    private companion object {
        const val FILTER_RADIUS = 16
    }
}
