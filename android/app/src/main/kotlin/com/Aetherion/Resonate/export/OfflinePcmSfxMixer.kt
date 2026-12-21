package com.Aetherion.Resonate.export

/** Sample-accurate additive one-shot overlay with bounded gain and PCM16 saturation. */
internal object OfflinePcmSfxMixer {
    fun mixInto(
        output: ShortArray,
        outputStartFrame: Long,
        cueStartFrame: Long,
        cueStereoPcm16: ShortArray,
        gain: Double,
        fadeInFrames: Long = 0L,
        fadeOutFrames: Long = 0L,
    ) {
        require(output.size % 2 == 0 && cueStereoPcm16.size % 2 == 0) {
            "SFX mixing requires complete interleaved stereo frames."
        }
        require(outputStartFrame >= 0L && cueStartFrame >= 0L) { "SFX frame positions cannot be negative." }
        require(gain.isFinite() && gain > 0.0 && gain <= 0.12) { "SFX gain is outside the approved range." }
        require(fadeInFrames >= 0L && fadeOutFrames >= 0L) { "SFX fade frames cannot be negative." }
        if (output.isEmpty() || cueStereoPcm16.isEmpty()) return

        val outputFrames = output.size / 2
        val cueFrames = cueStereoPcm16.size / 2
        val outputEnd = Math.addExact(outputStartFrame, outputFrames.toLong())
        require(fadeInFrames <= cueFrames.toLong() && fadeOutFrames <= cueFrames.toLong() &&
            fadeInFrames + fadeOutFrames <= cueFrames.toLong()) { "SFX fades exceed the cue duration." }
        val cueEnd = Math.addExact(cueStartFrame, cueFrames.toLong())
        val overlapStart = maxOf(outputStartFrame, cueStartFrame)
        val overlapEnd = minOf(outputEnd, cueEnd)
        if (overlapStart >= overlapEnd) return

        var outputIndex = ((overlapStart - outputStartFrame) * 2L).toInt()
        var cueIndex = ((overlapStart - cueStartFrame) * 2L).toInt()
        val overlapFrames = overlapEnd - overlapStart
        val firstCueFrame = overlapStart - cueStartFrame
        repeat(overlapFrames.toInt()) { frameOffset ->
            val cueFrame = firstCueFrame + frameOffset
            val fadeIn = if (fadeInFrames > 0L && cueFrame < fadeInFrames) {
                cueFrame.toDouble() / fadeInFrames.toDouble()
            } else 1.0
            val fadeOutStart = cueFrames.toLong() - fadeOutFrames
            val fadeOut = if (fadeOutFrames > 0L && cueFrame >= fadeOutStart) {
                (cueFrames.toLong() - 1L - cueFrame).coerceAtLeast(0L).toDouble() /
                    fadeOutFrames.toDouble()
            } else 1.0
            val envelope = minOf(fadeIn, fadeOut).coerceIn(0.0, 1.0)
            repeat(2) {
                val mixed = output[outputIndex].toDouble() +
                    cueStereoPcm16[cueIndex].toDouble() * gain * envelope
                output[outputIndex] = mixed.toInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
                outputIndex++
                cueIndex++
            }
        }
    }
}
