package com.aetherion.resonate.dsp

import android.media.AudioFormat
import java.nio.ByteBuffer

/**
 * Single control-plane owner for a sealed release-tail transfer.
 *
 * Call only off the audio callback. The caller is responsible for establishing
 * the Media3 silence barrier before invoking this operation; the renderer
 * independently refuses to open without that confirmation.
 */
internal class DjScratchReleaseTransferCoordinator(
    private val ownership: DjScratchReleaseTailOwnership,
    private val renderer: Renderer,
) {
    interface Renderer {
        fun open(contract: DjScratchPcmReleaseRenderer.Contract, media3OutputSilenced: Boolean): Boolean
        fun render(tail: DjScratchReleaseTailBuffer, scratchBuffer: ByteBuffer): Boolean
        fun awaitDrain(): Boolean
        fun setGain(gain: Float): Boolean
        fun isOpenOnVerifiedRoute(): Boolean
        fun close()
        val framesAccepted: Long
    }

    enum class Result {
        DRAINED,
        TAIL_HELD,
        REJECTED,
        ABORTED,
    }

    private var heldGeneration: Long? = null

    /** Cancel an in-flight or sealed transfer on transport/route invalidation. */
    @Synchronized
    fun abort(nextGeneration: Long): Boolean {
        renderer.close()
        heldGeneration = null
        return ownership.abort(nextGeneration)
    }

    /**
     * Transfers a sealed tail exactly once on the same verified route/session.
     * One-shot transfers wait for hardware drain; held transfers only queue PCM
     * and expose a separate drain wait so Media3 can seek concurrently.
     */
    @Synchronized
    fun transferAndDrain(
        generation: Long,
        mediaId: String,
        consumerId: String,
        output: DjScratchReleaseTailOwnership.OutputContract,
        rendererContract: DjScratchPcmReleaseRenderer.Contract,
        tail: DjScratchReleaseTailBuffer,
        scratchBuffer: ByteBuffer,
        media3OutputSilenced: Boolean,
    ): Result = transfer(generation, mediaId, consumerId, output, rendererContract,
        tail, scratchBuffer, media3OutputSilenced, keepRendererOpen = false)

    /** Queue the tail and retain its verified AudioTrack while Media3 seeks in parallel. */
    @Synchronized
    fun transferAndHold(
        generation: Long,
        mediaId: String,
        consumerId: String,
        output: DjScratchReleaseTailOwnership.OutputContract,
        rendererContract: DjScratchPcmReleaseRenderer.Contract,
        tail: DjScratchReleaseTailBuffer,
        scratchBuffer: ByteBuffer,
        media3OutputSilenced: Boolean,
    ): Result = transfer(generation, mediaId, consumerId, output, rendererContract,
        tail, scratchBuffer, media3OutputSilenced, keepRendererOpen = true)

    /**
     * Wait for the retained tail to leave hardware while Media3 seeks in parallel.
     *
     * Deliberately do not hold the coordinator monitor during the hardware wait:
     * transport/route invalidation runs on the service looper and must be able
     * to close the renderer immediately instead of blocking behind this wait.
     */
    fun awaitHeldRendererDrain(generation: Long): Boolean {
        val consumerId = synchronized(this) {
            val state = ownership.snapshot()
            if (heldGeneration != generation || state.generation != generation ||
                state.phase != DjScratchReleaseTailOwnership.Phase.QUEUED ||
                !renderer.isOpenOnVerifiedRoute()
            ) {
                renderer.close()
                if (heldGeneration == generation) heldGeneration = null
                ownership.abort(generation + 1L)
                return false
            }
            state.consumerId ?: return false
        }

        // abort() may close the AudioTrack concurrently. Renderer implementations
        // treat that as a failed drain; generation checks below prevent stale
        // completion from marking a cancelled tail as drained.
        val drained = runCatching { renderer.awaitDrain() }.getOrDefault(false)

        return synchronized(this) {
            val state = ownership.snapshot()
            if (heldGeneration != generation || state.generation != generation ||
                state.phase != DjScratchReleaseTailOwnership.Phase.QUEUED
            ) return@synchronized false
            if (!drained || !renderer.isOpenOnVerifiedRoute() ||
                !ownership.markHardwareDrained(generation, consumerId)
            ) {
                renderer.close()
                heldGeneration = null
                ownership.abort(generation + 1L)
                return@synchronized false
            }
            true
        }
    }

    /** Change gain only while the retained renderer and its generation remain valid. */
    @Synchronized
    fun setHeldRendererGain(generation: Long, gain: Float): Boolean {
        if (heldGeneration != generation || ownership.snapshot().generation != generation ||
            ownership.snapshot().phase != DjScratchReleaseTailOwnership.Phase.DRAINED ||
            !renderer.isOpenOnVerifiedRoute()
        ) {
            renderer.close()
            heldGeneration = null
            return false
        }
        val changed = renderer.setGain(gain)
        if (!changed) {
            renderer.close()
            heldGeneration = null
        }
        return changed
    }

    /** Close after Media3 has taken over, or during cancellation. */
    @Synchronized
    fun closeHeldRenderer(generation: Long): Boolean {
        if (heldGeneration != generation) return false
        renderer.close()
        heldGeneration = null
        return true
    }

    private fun transfer(
        generation: Long,
        mediaId: String,
        consumerId: String,
        output: DjScratchReleaseTailOwnership.OutputContract,
        rendererContract: DjScratchPcmReleaseRenderer.Contract,
        tail: DjScratchReleaseTailBuffer,
        scratchBuffer: ByteBuffer,
        media3OutputSilenced: Boolean,
        keepRendererOpen: Boolean,
    ): Result {
        if (heldGeneration != null) return Result.REJECTED
        val state = ownership.snapshot()
        if (!media3OutputSilenced ||
            state.generation != generation ||
            state.mediaId != mediaId ||
            state.phase != DjScratchReleaseTailOwnership.Phase.SEALED ||
            state.output != output ||
            !output.isValid() ||
            output.pcmEncoding != AudioFormat.ENCODING_PCM_16BIT ||
            rendererContract.sampleRate != output.sampleRate ||
            rendererContract.channelCount != output.channelCount ||
            rendererContract.audioSessionId != output.audioSessionId ||
            rendererContract.routeDeviceId != output.routeDeviceId ||
            rendererContract.routeGeneration != output.routeGeneration ||
            rendererContract.processingChainId != output.processingChainId ||
            !tail.isSealed || !tail.hasValidTimestamps ||
            tail.sampleRate != output.sampleRate ||
            tail.channelCount != output.channelCount ||
            tail.remainingFrames != state.remainingFrames ||
            !scratchBuffer.isDirect
        ) return Result.REJECTED

        if (!ownership.transfer(generation, consumerId, output)) return Result.REJECTED
        if (!ownership.beginDrain(generation, consumerId)) {
            renderer.close()
            ownership.abort(generation + 1L)
            return Result.ABORTED
        }

        val startFrames = renderer.framesAccepted
        val opened = renderer.open(rendererContract, media3OutputSilenced)
        val rendered = opened && renderer.render(tail, scratchBuffer)
        val accepted = (renderer.framesAccepted - startFrames).coerceAtLeast(0L)
        // A held transfer only queues the bounded tail into AudioTrack. The
        // service starts the Media3 catch-up seek immediately, while a second
        // worker waits for the hardware playback head to consume this tail.
        val fullyQueued = rendered && accepted == state.remainingFrames.toLong() &&
            tail.remainingFrames == 0

        if (!fullyQueued || accepted > Int.MAX_VALUE ||
            !ownership.recordDrainedFrames(generation, consumerId, accepted.toInt())
        ) {
            renderer.close()
            ownership.abort(generation + 1L)
            return Result.ABORTED
        }
        if (!keepRendererOpen &&
            (!renderer.awaitDrain() || !ownership.markHardwareDrained(generation, consumerId))
        ) {
            renderer.close()
            ownership.abort(generation + 1L)
            return Result.ABORTED
        }

        return if (ownership.snapshot().phase ==
            (if (keepRendererOpen) DjScratchReleaseTailOwnership.Phase.QUEUED
             else DjScratchReleaseTailOwnership.Phase.DRAINED)
        ) {
            if (keepRendererOpen) {
                if (!renderer.isOpenOnVerifiedRoute()) {
                    renderer.close()
                    ownership.abort(generation + 1L)
                    return Result.ABORTED
                }
                heldGeneration = generation
                Result.TAIL_HELD
            } else {
                renderer.close()
                Result.DRAINED
            }
        } else {
            ownership.abort(generation + 1L)
            Result.ABORTED
        }
    }
}
