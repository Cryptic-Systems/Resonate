package com.Aetherion.Resonate.export

import android.content.Context
import android.net.Uri
import com.Aetherion.Resonate.dsp.OfflineDspSession
import java.io.ByteArrayOutputStream
import java.io.File
import android.util.Log

/**
 * Executes a validated plan without touching Media3 or live playback state.
 * Call from a dedicated worker thread; PCM is delivered synchronously in bounded blocks.
 */
internal class OfflineMixRenderCoordinator(
    private val context: Context,
    private val decoderFactory: (Context) -> OfflineTrackDecoder = { OfflineTrackDecoder(it) },
) {
    fun render(
        plan: OfflineMixRenderPlan,
        cacheDirectory: File,
        dspSession: OfflineDspSession? = null,
        shouldContinue: () -> Boolean = { true },
        onPcmBlock: (outputStartFrame: Long, stereoPcm16: ShortArray) -> Unit,
    ): OfflineMixRenderResult {
        if (!cacheDirectory.exists() && !cacheDirectory.mkdirs()) {
            return OfflineMixRenderResult(
                OfflineMixRenderResult.Status.FAILED,
                0L,
                "Could not create offline render cache directory.",
            )
        }
        if (!cacheDirectory.isDirectory) {
            return OfflineMixRenderResult(
                OfflineMixRenderResult.Status.FAILED,
                0L,
                "Offline render cache path is not a directory.",
            )
        }

        val spools = mutableListOf<OfflinePcmSpool>()
        return try {
            val decoder = decoderFactory(context.applicationContext)
            for ((index, track) in plan.tracks.withIndex()) {
                if (!shouldContinue()) return OfflineMixRenderResult(OfflineMixRenderResult.Status.CANCELLED, 0L)
                val spoolFile = File(cacheDirectory, "track-${index.toString().padStart(3, '0')}.pcm")
                val sourceUri = Uri.parse(track.sourceUri)
                val sourceRevision = OfflineSourceRevision.resolve(context.applicationContext, sourceUri)
                // Cache only when the source exposes a trustworthy revision.
                // Missing provider metadata means decode afresh on every attempt.
                val fingerprint = sourceRevision?.let {
                    OfflinePreparedTrackCache.fingerprint(track, plan.sampleRate, it)
                }
                val cachedTrack = fingerprint?.let {
                    OfflinePreparedTrackCache.load(spoolFile, it, plan.sampleRate, track.sourceEndFrame)
                }
                if (fingerprint == null) OfflinePreparedTrackCache.discard(spoolFile)
                val preparedTrack = cachedTrack ?: run {
                    val prepared = OfflineTrackPreparer.prepare(
                        spoolFile = spoolFile,
                        targetSampleRate = plan.sampleRate,
                        shouldContinue = shouldContinue,
                        maxOutputFrames = track.sourceEndFrame,
                        decode = { onPcmBlock -> decoder.decode(sourceUri, onPcmBlock, shouldContinue) },
                    )
                    if (prepared.status != OfflineDecodeResult.Status.COMPLETED) {
                        val status = if (prepared.status == OfflineDecodeResult.Status.CANCELLED) OfflineMixRenderResult.Status.CANCELLED else OfflineMixRenderResult.Status.FAILED
                        return OfflineMixRenderResult(status, 0L, prepared.detail)
                    }
                    val ready = prepared.preparedTrack ?: return OfflineMixRenderResult(OfflineMixRenderResult.Status.FAILED, 0L, "Track preparation completed without a spool.")
                    if (sourceRevision != null) {
                        val currentRevision = OfflineSourceRevision.resolve(
                            context.applicationContext,
                            sourceUri,
                        )
                        if (!OfflineSourceRevision.matches(sourceRevision, currentRevision)) {
                            OfflinePreparedTrackCache.discard(spoolFile)
                            return OfflineMixRenderResult(
                                OfflineMixRenderResult.Status.FAILED,
                                0L,
                                "Source track ${track.songId} changed while it was being prepared. Retry the export after the library source has stabilized.",
                            )
                        }
                    }
                    if (fingerprint != null) OfflinePreparedTrackCache.save(ready, fingerprint)
                    ready
                }
                if (preparedTrack.sampleRate != plan.sampleRate ||
                    preparedTrack.frameCount < track.sourceEndFrame) {
                    return OfflineMixRenderResult(
                        OfflineMixRenderResult.Status.FAILED,
                        0L,
                        "Decoded track ${track.songId} is shorter than its planned source window.",
                    )
                }
                spools += OfflinePcmSpool.openExisting(preparedTrack.file)
            }

            if (!shouldContinue()) {
                return OfflineMixRenderResult(OfflineMixRenderResult.Status.CANCELLED, 0L)
            }
            val decodedSfx = mutableMapOf<String, ShortArray>()
            val sfxCues = mutableListOf<OfflineRenderSfxCue>()
            val sfxFallbacks = mutableListOf<String>()
            for (transition in plan.transitions) {
                for (cue in transition.sfxCues) {
                    if (!shouldContinue()) {
                        return OfflineMixRenderResult(OfflineMixRenderResult.Status.CANCELLED, 0L)
                    }
                    try {
                        val pcm = decodedSfx.getOrPut(cue.assetId) {
                            val bytes = context.assets.open("flutter_assets/" + cue.assetPath).use { input ->
                                val output = ByteArrayOutputStream()
                                val buffer = ByteArray(8192)
                                var total = 0
                                while (true) {
                                    if (!shouldContinue()) {
                                        return OfflineMixRenderResult(OfflineMixRenderResult.Status.CANCELLED, 0L)
                                    }
                                    val count = input.read(buffer)
                                    if (count < 0) break
                                    total = Math.addExact(total, count)
                                    require(total <= OfflineSfxWavDecoder.MAX_ASSET_BYTES) {
                                        "Bundled SFX asset exceeds the 8 MiB limit."
                                    }
                                    output.write(buffer, 0, count)
                                }
                                output.toByteArray()
                            }
                            OfflineMixSfxCatalog.verifyAssetBytes(cue.assetId, bytes)
                            OfflineSfxWavDecoder.decode(bytes, plan.sampleRate)
                        }
                        val fadeInFrames = cue.fadeInMs.toLong() * plan.sampleRate.toLong() / 1000L
                        val fadeOutFrames = cue.fadeOutMs.toLong() * plan.sampleRate.toLong() / 1000L
                        sfxCues += OfflineRenderSfxCue(
                            cue.outputFrame, pcm, cue.gain, fadeInFrames, fadeOutFrames,
                        )
                    } catch (error: Exception) {
                        val warning = cue.assetId + ": " + (error.message ?: "asset unavailable")
                        sfxFallbacks += warning
                        Log.w("ResonateMixExport", "Using safe-crossfade fallback for SFX " + warning)
                    }
                }
            }
            val rendered = OfflineMixPcmRenderer().render(
                tracks = spools,
                transitions = plan.rendererTransitions(),
                totalFrames = plan.totalFrames,
                initialSourceStartFrame = plan.tracks.first().sourceStartFrame,
                sampleRate = plan.sampleRate,
                dspSession = dspSession,
                sfxCues = sfxCues,
                shouldContinue = shouldContinue,
                onPcmBlock = onPcmBlock,
            )
            if (rendered.status == OfflineMixRenderResult.Status.COMPLETED && sfxFallbacks.isNotEmpty()) {
                rendered.copy(detail = "Completed with safe-crossfade SFX fallback: ${sfxFallbacks.joinToString("; ").take(180)}")
            } else rendered
        } catch (error: Exception) {
            return OfflineMixRenderResult(
                OfflineMixRenderResult.Status.FAILED,
                0L,
                error.message ?: "Offline mix preparation or rendering failed.",
            )
        } finally {
            spools.forEach { spool -> try { spool.close() } catch (_: Exception) {} }
        }
    }
}
