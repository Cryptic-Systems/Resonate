package com.Aetherion.Resonate.export

import java.math.BigInteger

/** Conservative disk budget for the bounded PCM cache and temporary MP3 copies. */
internal object OfflineMixStorageBudget {
    data class Estimate(
        val pcmBytes: Long,
        val mp3Bytes: Long,
        val requiredFreeBytes: Long,
    )

    fun estimate(plan: OfflineMixRenderPlan, bitrateKbps: Int): Estimate {
        require(bitrateKbps in setOf(128, 192, 256, 320)) { "Unsupported MP3 bitrate." }
        val pcmBytesBig = plan.tracks.fold(BigInteger.ZERO) { total, track ->
            require(track.sourceEndFrame > 0L) { "Track source window must be positive." }
            total.add(BigInteger.valueOf(track.sourceEndFrame).multiply(BigInteger.valueOf(BYTES_PER_STEREO_FRAME)))
        }
        require(pcmBytesBig <= MAX_PCM_CACHE_BYTES_BIG) {
            "This mix requires more than the 1 GiB temporary PCM safety limit."
        }
        val mp3Numerator = BigInteger.valueOf(plan.totalFrames)
            .multiply(BigInteger.valueOf(bitrateKbps.toLong() * 1_000L))
        val mp3Denominator = BigInteger.valueOf(plan.sampleRate.toLong() * 8L)
        val mp3BytesBig = mp3Numerator.add(mp3Denominator.subtract(BigInteger.ONE)).divide(mp3Denominator)
        // The render pipeline temporarily holds an encoder output and a validated
        // staged MP3 before MediaStore publication. Reserve both copies plus headroom.
        val requiredBig = pcmBytesBig.add(mp3BytesBig.multiply(TWO)).add(RESERVE_BYTES_BIG)
        require(requiredBig <= LONG_MAX) { "Estimated export storage requirement is too large." }
        return Estimate(
            pcmBytes = pcmBytesBig.toLong(),
            mp3Bytes = mp3BytesBig.toLong(),
            requiredFreeBytes = requiredBig.toLong(),
        )
    }

    fun requireAvailable(
        plan: OfflineMixRenderPlan,
        bitrateKbps: Int,
        availableBytes: Long,
        reusablePcmBytes: Long = 0L,
    ): Estimate {
        require(availableBytes >= 0L && reusablePcmBytes >= 0L) { "Storage availability cannot be negative." }
        val estimate = estimate(plan, bitrateKbps)
        val reusable = reusablePcmBytes.coerceAtMost(estimate.pcmBytes)
        val effectiveBytes = BigInteger.valueOf(availableBytes) + BigInteger.valueOf(reusable)
        if (effectiveBytes < BigInteger.valueOf(estimate.requiredFreeBytes)) {
            val requiredMiB = estimate.requiredFreeBytes / MEBIBYTE +
                if (estimate.requiredFreeBytes % MEBIBYTE == 0L) 0L else 1L
            val availableMiB = (effectiveBytes / BigInteger.valueOf(MEBIBYTE)).toLong()
            throw IllegalStateException(
                "Not enough free storage for this mix. Approximately ${requiredMiB} MiB is required; ${availableMiB} MiB is available. Free space and try again.",
            )
        }
        return estimate
    }

    private val MAX_PCM_CACHE_BYTES_BIG = BigInteger.valueOf(MAX_PCM_CACHE_BYTES)
    private val LONG_MAX = BigInteger.valueOf(Long.MAX_VALUE)
    private val RESERVE_BYTES_BIG = BigInteger.valueOf(RESERVE_BYTES)
    private val TWO = BigInteger.valueOf(2L)
    private const val BYTES_PER_STEREO_FRAME = 4L
    private const val MAX_PCM_CACHE_BYTES = 1_073_741_824L
    private const val RESERVE_BYTES = 64L * 1024L * 1024L
    private const val MEBIBYTE = 1024L * 1024L
}
