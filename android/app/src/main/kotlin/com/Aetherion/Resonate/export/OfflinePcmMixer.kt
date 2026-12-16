package com.Aetherion.Resonate.export

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * Stateless block mixer for the offline export path.
 *
 * Inputs are stereo PCM16 blocks already aligned to the output sample rate.
 * The caller supplies silence for a deck outside its decoded source window.
 * No live Media3/DSP processor is read or mutated here.
 */
internal object OfflinePcmMixer {
    fun mixStereoPcm16(
        outgoing: ShortArray,
        incoming: ShortArray,
        outputStartFrame: Long,
        crossfadeStartFrame: Long,
        crossfadeDurationFrames: Long,
    ): ShortArray {
        require(outgoing.size == incoming.size) { "Deck blocks must have equal sample counts." }
        require(outgoing.size % 2 == 0) { "Stereo PCM16 blocks must contain complete frames." }
        require(crossfadeStartFrame >= 0L) { "Crossfade start must not be negative." }
        require(crossfadeDurationFrames > 0L) { "Crossfade duration must be positive." }

        val result = ShortArray(outgoing.size)
        val frameCount = outgoing.size / 2
        val fadeEnd = crossfadeStartFrame + crossfadeDurationFrames

        for (frame in 0 until frameCount) {
            val timelineFrame = outputStartFrame + frame
            val incomingGain: Double
            val outgoingGain: Double
            when {
                timelineFrame < crossfadeStartFrame -> {
                    outgoingGain = 1.0
                    incomingGain = 0.0
                }
                timelineFrame >= fadeEnd -> {
                    outgoingGain = 0.0
                    incomingGain = 1.0
                }
                else -> {
                    val progress = if (crossfadeDurationFrames == 1L) {
                        1.0
                    } else {
                        (timelineFrame - crossfadeStartFrame).toDouble() /
                            (crossfadeDurationFrames - 1L).toDouble()
                    }
                    val angle = progress.coerceIn(0.0, 1.0) * (PI / 2.0)
                    outgoingGain = cos(angle)
                    incomingGain = sin(angle)
                }
            }

            val sampleIndex = frame * 2
            result[sampleIndex] = saturate(
                outgoing[sampleIndex] * outgoingGain + incoming[sampleIndex] * incomingGain,
            )
            result[sampleIndex + 1] = saturate(
                outgoing[sampleIndex + 1] * outgoingGain + incoming[sampleIndex + 1] * incomingGain,
            )
        }
        return result
    }

    private fun saturate(value: Double): Short =
        value.roundToInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
}
