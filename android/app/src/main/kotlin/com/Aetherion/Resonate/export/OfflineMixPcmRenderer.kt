package com.Aetherion.Resonate.export

import com.Aetherion.Resonate.dsp.OfflineDspSession
import java.nio.ByteBuffer
import java.nio.ByteOrder

internal class OfflineRenderCancelledException : RuntimeException()

internal data class OfflineRenderSfxCue(
    val outputStartFrame: Long,
    val stereoPcm16: ShortArray,
    val gain: Double,
    val fadeInFrames: Long = 0L,
    val fadeOutFrames: Long = 0L,
)

internal data class OfflineRenderTransition(
    val outputStartFrame: Long,
    val durationFrames: Long,
    val outgoingSourceStartFrame: Long,
    val incomingSourceStartFrame: Long,
    val bassDuckAmount: Double? = null,
    val bassDuckDurationFrames: Long? = null,
    val crossfadeCurve: String = "equal_power",
)

internal data class OfflineMixRenderResult(
    val status: Status,
    val renderedFrames: Long,
    val detail: String? = null,
) {
    enum class Status { COMPLETED, CANCELLED, FAILED }
}

/**
 * Sequential, bounded-memory renderer for already prepared normalized tracks.
 *
 * It emits the outgoing-only section, each adjacent selected-curve transition,
 * and the final incoming-only section in timeline order. One isolated DSP
 * session processes the continuous output stream; live playback is untouched.
 */
internal class OfflineMixPcmRenderer(
    private val blockFrames: Int = DEFAULT_BLOCK_FRAMES,
) {
    init {
        require(blockFrames in 1..MAX_BLOCK_FRAMES) { "Render block size must be 1–4096 frames." }
    }

    fun render(
        tracks: List<OfflinePcmSpool>,
        transitions: List<OfflineRenderTransition>,
        totalFrames: Long,
        initialSourceStartFrame: Long = 0L,
        sampleRate: Int = 44_100,
        dspSession: OfflineDspSession? = null,
        sfxCues: List<OfflineRenderSfxCue> = emptyList(),
        shouldContinue: () -> Boolean = { true },
        onPcmBlock: (outputStartFrame: Long, stereoPcm16: ShortArray) -> Unit,
    ): OfflineMixRenderResult {
        if (tracks.isEmpty() || transitions.size != tracks.size - 1 || totalFrames <= 0L) {
            return OfflineMixRenderResult(
                OfflineMixRenderResult.Status.FAILED,
                0L,
                "Render plan must contain tracks and one transition per adjacent pair.",
            )
        }

        require(sfxCues.size <= 500) { "Render plan contains too many SFX cues." }
        sfxCues.forEach { cue ->
            val cueFrames = cue.stereoPcm16.size / 2
            require(cue.outputStartFrame >= 0L && cue.stereoPcm16.isNotEmpty() &&
                cueFrames > 0 && cue.gain.isFinite() &&
                cue.gain > 0.0 && cue.gain <= 0.12 &&
                cue.fadeInFrames >= 0L && cue.fadeOutFrames >= 0L &&
                cue.fadeInFrames <= cueFrames.toLong() &&
                cue.fadeOutFrames <= cueFrames.toLong() &&
                cue.fadeInFrames + cue.fadeOutFrames <= cueFrames.toLong()) {
                "Invalid offline SFX cue."
            }
            Math.addExact(cue.outputStartFrame, cueFrames.toLong())
        }
        fun applySfx(start: Long, samples: ShortArray) {
            sfxCues.forEach { cue ->
                OfflinePcmSfxMixer.mixInto(
                    samples, start, cue.outputStartFrame, cue.stereoPcm16, cue.gain,
                    cue.fadeInFrames, cue.fadeOutFrames,
                )
            }
        }

        require(initialSourceStartFrame >= 0L) {
            "Initial source cue must not be negative."
        }
        var outputCursor = 0L
        // The output timeline always begins at frame zero, but the first
        // source window may begin later when the project has a saved cue-in.
        var activeSourceCursor = initialSourceStartFrame
        var renderedFrames = 0L

        fun emitSingle(track: OfflinePcmSpool, outputStart: Long, sourceStart: Long, frames: Long): Boolean {
            require(sourceStart >= 0L && frames >= 0L && sourceStart <= track.frameCount &&
                frames <= track.frameCount - sourceStart) {
                "Single-track render segment exceeds its prepared PCM source."
            }
            var offset = 0L
            while (offset < frames) {
                if (!shouldContinue()) return false
                val count = minOf(blockFrames.toLong(), frames - offset).toInt()
                val pcm = track.readFrames(sourceStart + offset, count)
                if (!processDsp(dspSession, pcm, count)) {
                    throw IllegalStateException("Offline DSP processing failed.")
                }
                applySfx(outputStart + offset, pcm)
                onPcmBlock(outputStart + offset, pcm)
                offset += count
                renderedFrames += count
            }
            return true
        }

        try {
            for (index in transitions.indices) {
                val transition = transitions[index]
                if (transition.outputStartFrame < outputCursor ||
                    transition.outputStartFrame > totalFrames ||
                    transition.durationFrames <= 0L ||
                    transition.durationFrames > totalFrames - transition.outputStartFrame
                ) {
                    return OfflineMixRenderResult(
                        OfflineMixRenderResult.Status.FAILED,
                        renderedFrames,
                        "Transition windows are not ordered or exceed the output timeline.",
                    )
                }

                val outgoingSourceAtTransition = activeSourceCursor +
                    (transition.outputStartFrame - outputCursor)
                if (transition.outgoingSourceStartFrame != outgoingSourceAtTransition) {
                    return OfflineMixRenderResult(
                        OfflineMixRenderResult.Status.FAILED,
                        renderedFrames,
                        "Outgoing transition cue does not continue the preceding track segment.",
                    )
                }

                if (!emitSingle(
                        tracks[index],
                        outputCursor,
                        activeSourceCursor,
                        transition.outputStartFrame - outputCursor,
                    )
                ) {
                    return OfflineMixRenderResult(
                        OfflineMixRenderResult.Status.CANCELLED,
                        renderedFrames,
                    )
                }

                require(transition.outgoingSourceStartFrame >= 0L &&
                    transition.incomingSourceStartFrame >= 0L &&
                    transition.outgoingSourceStartFrame <= tracks[index].frameCount &&
                    transition.durationFrames <= tracks[index].frameCount - transition.outgoingSourceStartFrame &&
                    transition.incomingSourceStartFrame <= tracks[index + 1].frameCount &&
                    transition.durationFrames <= tracks[index + 1].frameCount - transition.incomingSourceStartFrame) {
                    "Transition exceeds a prepared PCM source."
                }

                val bassDuck = if (transition.bassDuckAmount != null && transition.bassDuckDurationFrames != null) {
                    OfflineBassDuckProcessor(sampleRate, transition.bassDuckAmount, transition.bassDuckDurationFrames)
                } else null
                var transitionOffset = 0L
                while (transitionOffset < transition.durationFrames) {
                    if (!shouldContinue()) {
                        return OfflineMixRenderResult(
                            OfflineMixRenderResult.Status.CANCELLED,
                            renderedFrames,
                        )
                    }
                    val count = minOf(
                        blockFrames.toLong(),
                        transition.durationFrames - transitionOffset,
                    ).toInt()
                    val outgoing = tracks[index].readFrames(
                        transition.outgoingSourceStartFrame + transitionOffset,
                        count,
                    )
                    val incoming = tracks[index + 1].readFrames(
                        transition.incomingSourceStartFrame + transitionOffset,
                        count,
                    )
                    bassDuck?.process(incoming, count, transitionOffset)
                    val mixed = OfflinePcmMixer.mixStereoPcm16(
                        outgoing = outgoing,
                        incoming = incoming,
                        outputStartFrame = transition.outputStartFrame + transitionOffset,
                        crossfadeStartFrame = transition.outputStartFrame,
                        crossfadeDurationFrames = transition.durationFrames,
                        crossfadeCurve = transition.crossfadeCurve,
                    )
                    if (!processDsp(dspSession, mixed, count)) {
                        throw IllegalStateException("Offline DSP processing failed.")
                    }
                    applySfx(transition.outputStartFrame + transitionOffset, mixed)
                    onPcmBlock(transition.outputStartFrame + transitionOffset, mixed)
                    transitionOffset += count
                    renderedFrames += count
                }

                outputCursor = transition.outputStartFrame + transition.durationFrames
                activeSourceCursor = transition.incomingSourceStartFrame + transition.durationFrames
            }

            if (outputCursor > totalFrames) {
                return OfflineMixRenderResult(
                    OfflineMixRenderResult.Status.FAILED,
                    renderedFrames,
                    "Rendered transition sequence exceeds output duration.",
                )
            }
            if (!emitSingle(
                    tracks.last(),
                    outputCursor,
                    activeSourceCursor,
                    totalFrames - outputCursor,
                )
            ) {
                return OfflineMixRenderResult(
                    OfflineMixRenderResult.Status.CANCELLED,
                    renderedFrames,
                )
            }
            return OfflineMixRenderResult(
                OfflineMixRenderResult.Status.COMPLETED,
                renderedFrames,
            )
        } catch (_: OfflineRenderCancelledException) {
            return OfflineMixRenderResult(OfflineMixRenderResult.Status.CANCELLED, renderedFrames)
        } catch (error: Exception) {
            return OfflineMixRenderResult(
                OfflineMixRenderResult.Status.FAILED,
                renderedFrames,
                error.message ?: "Offline PCM rendering failed.",
            )
        }
    }

    private fun processDsp(
        session: OfflineDspSession?,
        samples: ShortArray,
        frames: Int,
    ): Boolean {
        if (session == null) return true
        val buffer = ByteBuffer.allocateDirect(samples.size * Short.SIZE_BYTES)
            .order(ByteOrder.LITTLE_ENDIAN)
        for (sample in samples) buffer.putShort(sample)
        buffer.flip()
        if (!session.processPcm16(buffer, frames)) return false
        buffer.position(0)
        buffer.asShortBuffer().get(samples)
        return true
    }

    private companion object {
        const val DEFAULT_BLOCK_FRAMES = 2048
        const val MAX_BLOCK_FRAMES = 4096
    }
}
