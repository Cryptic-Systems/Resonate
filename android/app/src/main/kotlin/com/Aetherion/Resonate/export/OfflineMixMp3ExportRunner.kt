package com.Aetherion.Resonate.export

import android.content.Context
import android.net.Uri
import com.Aetherion.Resonate.dsp.OfflineDspSession
import java.io.File

/**
 * End-to-end synchronous worker body: render PCM -> stream LAME -> finalize ->
 * validate -> atomically publish. The caller supplies WorkManager/job lifecycle.
 */
internal class OfflineMixMp3ExportRunner(
    context: Context?,
    private val renderMix: (
        plan: OfflineMixRenderPlan,
        cacheDirectory: File,
        dspSession: OfflineDspSession?,
        shouldContinue: () -> Boolean,
        onPcmBlock: (Long, ShortArray) -> Unit,
    ) -> OfflineMixRenderResult = { plan, cache, dsp, shouldContinue, onBlock ->
        OfflineMixRenderCoordinator(requireNotNull(context).applicationContext).render(
            plan = plan,
            cacheDirectory = cache,
            dspSession = dsp,
            shouldContinue = shouldContinue,
            onPcmBlock = onBlock,
        )
    },
    private val publishFile: (File, File, Int, Int, Long) -> OfflineMp3Publisher.PublishedFile =
        { temporary, destination, sampleRate, bitrate, frames ->
            OfflineMp3Publisher.publish(temporary, destination, sampleRate, bitrate, frames)
        },
    private val decodeOutput: (File, () -> Boolean) -> OfflineDecodeResult = { file, shouldContinue ->
        OfflineTrackDecoder(requireNotNull(context).applicationContext)
            .decode(Uri.fromFile(file), onPcmBlock = { _, _, _ -> shouldContinue() }, shouldContinue = shouldContinue)
    },
) {
    data class Result(
        val status: Status,
        val outputFile: File? = null,
        val renderedFrames: Long = 0L,
        val detail: String? = null,
    ) {
        enum class Status { COMPLETED, CANCELLED, FAILED }
    }

    fun export(
        plan: OfflineMixRenderPlan,
        cacheDirectory: File,
        destinationFile: File,
        metadata: OfflineId3Tag.Metadata,
        bitrateKbps: Int,
        nativeApi: OfflineMp3Encoder.NativeApi,
        dspSession: OfflineDspSession? = null,
        shouldContinue: () -> Boolean = { true },
        onProgress: (renderedFrames: Long, totalFrames: Long) -> Unit = { _, _ -> },
    ): Result {
        val parent = destinationFile.parentFile
            ?: return Result(Result.Status.FAILED, detail = "Export destination has no parent directory.")
        if (!parent.exists() && !parent.mkdirs()) {
            return Result(Result.Status.FAILED, detail = "Could not create export destination directory.")
        }
        val temporary = try {
            File.createTempFile(".${destinationFile.nameWithoutExtension}-", ".pending.mp3", parent)
        } catch (error: Exception) {
            return Result(Result.Status.FAILED, detail = error.message ?: "Could not stage MP3 output.")
        }

        var encoder: OfflineMp3Encoder? = null
        try {
            if (!shouldContinue()) {
                temporary.delete()
                return Result(Result.Status.CANCELLED)
            }
            val activeEncoder = OfflineMp3Encoder.open(
                outputFile = temporary,
                metadata = metadata,
                sampleRate = plan.sampleRate,
                bitrateKbps = bitrateKbps,
                nativeApi = nativeApi,
            )
            encoder = activeEncoder
            val render = renderMix(
                plan,
                cacheDirectory,
                dspSession,
                shouldContinue,
            ) { _, pcm ->
                if (!shouldContinue()) throw ExportCancelledException()
                activeEncoder.encodeBlock(pcm)
                onProgress(activeEncoder.inputFrames, plan.totalFrames)
            }
            if (render.status == OfflineMixRenderResult.Status.CANCELLED || !shouldContinue()) {
                activeEncoder.abort()
                activeEncoder.close()
                return Result(Result.Status.CANCELLED, renderedFrames = render.renderedFrames, detail = render.detail)
            }
            if (render.status != OfflineMixRenderResult.Status.COMPLETED ||
                render.renderedFrames != plan.totalFrames ||
                activeEncoder.inputFrames != plan.totalFrames) {
                activeEncoder.abort()
                activeEncoder.close()
                return Result(
                    Result.Status.FAILED,
                    renderedFrames = render.renderedFrames,
                    detail = render.detail ?: "Rendered PCM length does not match the immutable export plan.",
                )
            }

            activeEncoder.finish()
            activeEncoder.close()
            encoder = null
            if (!shouldContinue()) {
                temporary.delete()
                return Result(Result.Status.CANCELLED, renderedFrames = render.renderedFrames)
            }
            val decoded = decodeOutput(temporary, shouldContinue)
            if (decoded.status == OfflineDecodeResult.Status.CANCELLED && !shouldContinue()) {
                temporary.delete()
                return Result(Result.Status.CANCELLED, renderedFrames = render.renderedFrames)
            }
            require(decoded.status == OfflineDecodeResult.Status.COMPLETED) {
                decoded.detail ?: "Android could not decode the completed MP3 export."
            }
            val decodedFormat = requireNotNull(decoded.format) {
                "Android MP3 decoder did not report an output format."
            }
            require(decodedFormat.sampleRate == plan.sampleRate && decodedFormat.channels == 2) {
                "Decoded MP3 output format does not match the export manifest."
            }
            val decodeToleranceFrames = 2L * 1152L
            val minimumDecodedFrames = (plan.totalFrames - decodeToleranceFrames).coerceAtLeast(1L)
            val maximumDecodedFrames = Math.addExact(plan.totalFrames, decodeToleranceFrames)
            require(decoded.decodedFrames in minimumDecodedFrames..maximumDecodedFrames) {
                "Decoded MP3 duration differs materially from the rendered PCM timeline."
            }
            if (!shouldContinue()) {
                temporary.delete()
                return Result(Result.Status.CANCELLED, renderedFrames = render.renderedFrames)
            }
            val published = publishFile(
                temporary,
                destinationFile,
                plan.sampleRate,
                bitrateKbps,
                plan.totalFrames,
            )
            onProgress(plan.totalFrames, plan.totalFrames)
            return Result(
                Result.Status.COMPLETED,
                outputFile = published.file,
                renderedFrames = render.renderedFrames,
            )
        } catch (_: ExportCancelledException) {
            encoder?.abort()
            encoder?.close()
            temporary.delete()
            return Result(Result.Status.CANCELLED)
        } catch (error: Exception) {
            try { encoder?.abort() } catch (_: Exception) {}
            try { encoder?.close() } catch (_: Exception) {}
            temporary.delete()
            return Result(
                Result.Status.FAILED,
                detail = error.message ?: "Offline MP3 export failed.",
            )
        }
    }

    private class ExportCancelledException : RuntimeException()
}
