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
    ): OfflineTrackPreparationResult {
        var spool: OfflinePcmSpool? = null
        var normalizer: OfflinePcmNormalizer? = null
        var keepFile = false

        try {
            require(targetSampleRate in 8_000..96_000) { "Unsupported output sample rate." }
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
                    activeSpool.appendStereoPcm16(activeNormalizer.process(samples))
                    true
                }
            }

            if (decoded.status != OfflineDecodeResult.Status.COMPLETED) {
                return OfflineTrackPreparationResult(decoded.status, detail = decoded.detail)
            }

            val activeNormalizer = normalizer
                ?: return OfflineTrackPreparationResult(
                    OfflineDecodeResult.Status.FAILED,
                    detail = "Decoder completed without delivering PCM blocks.",
                )
            activeSpool.appendStereoPcm16(activeNormalizer.finish())
            if (activeSpool.frameCount <= 0L) {
                return OfflineTrackPreparationResult(
                    OfflineDecodeResult.Status.FAILED,
                    detail = "Normalized track contains no PCM frames.",
                )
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
}
