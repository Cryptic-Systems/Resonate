package com.Aetherion.Resonate.export

import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.roundToInt

/**
 * Stateful, bounded-memory PCM16 normalizer for offline mix rendering.
 *
 * Converts mono/stereo source frames to stereo at the requested output rate.
 * Linear interpolation state is retained across calls, so decoder block
 * boundaries do not reset the resampling phase or create discontinuities.
 * The final endpoint is extended by its last sample when required to produce
 * the rounded duration-preserving output frame count.
 */
internal class OfflinePcmNormalizer(
    private val sourceSampleRate: Int,
    private val sourceChannels: Int,
    private val targetSampleRate: Int,
) {
    private val sourceFramesPerOutputFrame: Double
    private var sourceFramesSeen = 0L
    private var outputFramesEmitted = 0L
    private var nextSourcePosition = 0.0
    private var previousLeft = 0
    private var previousRight = 0
    private var hasPreviousFrame = false
    private var finished = false

    init {
        require(sourceSampleRate in 8_000..192_000) { "Unsupported source sample rate." }
        require(targetSampleRate in 8_000..96_000) { "Unsupported target sample rate." }
        require(sourceChannels in 1..2) { "Only mono and stereo PCM are supported." }
        sourceFramesPerOutputFrame = sourceSampleRate.toDouble() / targetSampleRate
    }

    /** Returns interleaved stereo PCM16. Input samples are not retained after this call. */
    fun process(samples: ShortArray): ShortArray {
        check(!finished) { "Normalizer has already been finished." }
        require(samples.size % sourceChannels == 0) { "Input contains a partial PCM frame." }
        val frameCount = samples.size / sourceChannels
        if (frameCount == 0) return ShortArray(0)

        val blockStart = sourceFramesSeen
        val lastAvailableFrame = blockStart + frameCount - 1L
        val estimatedFrames = ceil(
            ((lastAvailableFrame - nextSourcePosition).coerceAtLeast(0.0) /
                sourceFramesPerOutputFrame)
        ).toInt() + 2
        val output = ShortArray(estimatedFrames * 2)
        var outputSamples = 0

        while (nextSourcePosition < lastAvailableFrame.toDouble()) {
            val leftIndex = floor(nextSourcePosition).toLong()
            val rightIndex = leftIndex + 1L
            val fraction = (nextSourcePosition - leftIndex).toFloat()
            val leftA = sampleAt(samples, blockStart, frameCount, leftIndex, 0)
            val rightA = sampleAt(samples, blockStart, frameCount, rightIndex, 0)
            val leftB = if (sourceChannels == 1) leftA else
                sampleAt(samples, blockStart, frameCount, leftIndex, 1)
            val rightB = if (sourceChannels == 1) rightA else
                sampleAt(samples, blockStart, frameCount, rightIndex, 1)

            output[outputSamples++] = interpolate(leftA, rightA, fraction)
            output[outputSamples++] = interpolate(leftB, rightB, fraction)
            outputFramesEmitted++
            nextSourcePosition += sourceFramesPerOutputFrame
        }

        val lastOffset = (frameCount - 1) * sourceChannels
        previousLeft = samples[lastOffset].toInt()
        previousRight = if (sourceChannels == 1) previousLeft else samples[lastOffset + 1].toInt()
        hasPreviousFrame = true
        sourceFramesSeen += frameCount

        return if (outputSamples == output.size) output else output.copyOf(outputSamples)
    }

    /**
     * Flushes the final endpoint and returns the remaining stereo frames.
     * The output length is round(inputFrames * targetRate / sourceRate).
     */
    fun finish(): ShortArray {
        if (finished) return ShortArray(0)
        finished = true
        if (!hasPreviousFrame || sourceFramesSeen == 0L) return ShortArray(0)

        val expectedFrames = (sourceFramesSeen.toDouble() * targetSampleRate /
            sourceSampleRate).roundToInt().toLong()
        val remaining = (expectedFrames - outputFramesEmitted).coerceAtLeast(0L)
        require(remaining <= Int.MAX_VALUE / 2) { "Final PCM block is too large." }
        val output = ShortArray(remaining.toInt() * 2)
        var offset = 0
        val lastIndex = sourceFramesSeen - 1L

        while (outputFramesEmitted < expectedFrames) {
            val position = nextSourcePosition.coerceAtMost(lastIndex.toDouble())
            val leftIndex = floor(position).toLong().coerceAtMost(lastIndex)
            val rightIndex = (leftIndex + 1L).coerceAtMost(lastIndex)
            val fraction = (position - leftIndex).toFloat()
            val left = if (leftIndex == lastIndex) previousLeft else error("Unexpected unflushed source frame.")
            val right = if (rightIndex == lastIndex) previousRight else previousRight
            // At flush time only the final source frame is retained. Positions
            // still requiring an earlier frame should have been emitted in process().
            output[offset++] = interpolate(left, right, fraction)
            output[offset++] = interpolate(
                if (sourceChannels == 1) left else previousRight,
                if (sourceChannels == 1) right else previousRight,
                fraction,
            )
            outputFramesEmitted++
            nextSourcePosition += sourceFramesPerOutputFrame
        }
        return output
    }

    private fun sampleAt(
        block: ShortArray,
        blockStart: Long,
        blockFrames: Int,
        frameIndex: Long,
        channel: Int,
    ): Int {
        if (frameIndex == blockStart - 1L && hasPreviousFrame) {
            return if (channel == 0) previousLeft else previousRight
        }
        require(frameIndex >= blockStart && frameIndex < blockStart + blockFrames) {
            "Resampler requested a frame outside the current block."
        }
        val sourceChannel = if (sourceChannels == 1) 0 else channel
        return block[(frameIndex - blockStart).toInt() * sourceChannels + sourceChannel].toInt()
    }

    private fun interpolate(a: Int, b: Int, fraction: Float): Short =
        (a + (b - a) * fraction).roundToInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
}
