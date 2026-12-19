package com.Aetherion.Resonate.export

/** Sample-accurate additive one-shot overlay with bounded gain and PCM16 saturation. */
internal object OfflinePcmSfxMixer {
    fun mixInto(
        output: ShortArray,
        outputStartFrame: Long,
        cueStartFrame: Long,
        cueStereoPcm16: ShortArray,
        gain: Double,
    ) {
        require(output.size % 2 == 0 && cueStereoPcm16.size % 2 == 0) {
            "SFX mixing requires complete interleaved stereo frames."
        }
        require(outputStartFrame >= 0L && cueStartFrame >= 0L) { "SFX frame positions cannot be negative." }
        require(gain.isFinite() && gain > 0.0 && gain <= 0.12) { "SFX gain is outside the approved range." }
        if (output.isEmpty() || cueStereoPcm16.isEmpty()) return

        val outputFrames = output.size / 2
        val cueFrames = cueStereoPcm16.size / 2
        val outputEnd = Math.addExact(outputStartFrame, outputFrames.toLong())
        val cueEnd = Math.addExact(cueStartFrame, cueFrames.toLong())
        val overlapStart = maxOf(outputStartFrame, cueStartFrame)
        val overlapEnd = minOf(outputEnd, cueEnd)
        if (overlapStart >= overlapEnd) return

        var outputIndex = ((overlapStart - outputStartFrame) * 2L).toInt()
        var cueIndex = ((overlapStart - cueStartFrame) * 2L).toInt()
        val samples = ((overlapEnd - overlapStart) * 2L).toInt()
        repeat(samples) {
            val mixed = output[outputIndex].toDouble() +
                cueStereoPcm16[cueIndex].toDouble() * gain
            output[outputIndex] = mixed.toInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
            outputIndex++
            cueIndex++
        }
    }
}
