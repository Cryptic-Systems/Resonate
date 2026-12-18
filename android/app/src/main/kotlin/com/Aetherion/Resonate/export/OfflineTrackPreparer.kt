package com.Aetherion.Resonate.export

import java.io.File

internal data class OfflinePreparedTrack(
    val file: File,
    val frameCount: Long,
    val sampleRate: Int,
)

internal data class OfflineTrackPreparationResult(
    val status: OfflineDecodeResult.Status,
    val preparedTrack: OfflinePreparedTrack? = null,
    val detail: String? = null,
)

/**
 * Connects the streaming decoder, stateful PCM normalizer and disk spool.
 * The decoder callback is injected so the preparation lifecycle can be tested
 * without Android MediaCodec or a device.
 */
internal object OfflineTrackPreparer {
    fun prepare(
        spoolFile: File,
        targetSampleRate: Int,
        decode: (onPcmBlock: (ShortArray, OfflinePcmFormat, Long) -> Boolean) -> OfflineDecodeResult,
        shouldContinue: () -> Boolean = { true },
        maxOutputFrames: Long? = null,
    ): OfflineTrackPreparationResult {
        var spool: OfflinePcmSpool? = null
        var normalizer: OfflinePcmNormalizer? = null
        var keepFile = false

        try {
            require(targetSampleRate in 8_000..96_000) { "Unsupported output sample rate." }
            require(maxOutputFrames == null || maxOutputFrames > 0L) { "Maximum output frames must be positive." }
            val activeSpool = OfflinePcmSpool(spoolFile)
            spool = activeSpool
            val decoded = decode { samples, format, _ ->
                if (!shouldContinue()) {
                    false
                } else {
                    val activeNormalizer = normalizer ?: OfflinePcmNormalizer(
                        sourceSampleRate = format.sampleRate,
                        sourceChannels = format.channels,
                        targetSampleRate = targetSampleRate,
                    ).also { normalizer = it }
                    appendBounded(activeSpool, activeNormalizer.process(samples), maxOutputFrames)
                    maxOutputFrames == null || activeSpool.frameCount < maxOutputFrames
                }
            }

            // Cancellation can race with the decoder's final output/EOS event.
            // Do not turn a late stop into a successful (and cacheable) short track.
            if (!shouldContinue()) {
                return OfflineTrackPreparationResult(OfflineDecodeResult.Status.CANCELLED)
            }

            val stoppedAtPlannedLimit = decoded.status == OfflineDecodeResult.Status.CANCELLED &&
                maxOutputFrames != null && activeSpool.frameCount == maxOutputFrames && shouldContinue()
            if (decoded.status != OfflineDecodeResult.Status.COMPLETED && !stoppedAtPlannedLimit) {
                return OfflineTrackPreparationResult(decoded.status, detail = decoded.detail)
            }

            val activeNormalizer = normalizer
                ?: return OfflineTrackPreparationResult(
                    OfflineDecodeResult.Status.FAILED,
                    detail = "Decoder completed without delivering PCM blocks.",
                )
            appendBounded(activeSpool, activeNormalizer.finish(), maxOutputFrames)
            if (activeSpool.frameCount <= 0L) {
                return OfflineTrackPreparationResult(
                    OfflineDecodeResult.Status.FAILED,
                    detail = "Normalized track contains no PCM frames.",
                )
            }

            if (!shouldContinue()) {
                return OfflineTrackPreparationResult(OfflineDecodeResult.Status.CANCELLED)
            }

            val result = OfflinePreparedTrack(
                file = spoolFile,
                frameCount = activeSpool.frameCount,
                sampleRate = targetSampleRate,
            )
            keepFile = true
            return OfflineTrackPreparationResult(
                OfflineDecodeResult.Status.COMPLETED,
                preparedTrack = result,
            )
        } catch (error: Exception) {
            return OfflineTrackPreparationResult(
                OfflineDecodeResult.Status.FAILED,
                detail = error.message ?: "Track preparation failed.",
            )
        } finally {
            try {
                spool?.close()
            } catch (_: Exception) {
                keepFile = false
            }
            if (!keepFile) spoolFile.delete()
        }
    }

    private fun appendBounded(spool: OfflinePcmSpool, samples: ShortArray, maxFrames: Long?) {
        if (samples.isEmpty()) return
        if (maxFrames == null) {
            spool.appendStereoPcm16(samples)
            return
        }
        val remainingFrames = (maxFrames - spool.frameCount).coerceAtLeast(0L)
        if (remainingFrames == 0L) return
        val maxSamples = remainingFrames.coerceAtMost((Int.MAX_VALUE / 2).toLong()) * 2L
        val sampleCount = minOf(samples.size.toLong(), maxSamples).toInt()
        if (sampleCount > 0) spool.appendStereoPcm16(if (sampleCount == samples.size) samples else samples.copyOf(sampleCount))
    }
}
