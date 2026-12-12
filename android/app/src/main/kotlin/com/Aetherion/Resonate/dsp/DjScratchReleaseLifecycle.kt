package com.aetherion.resonate.dsp

import java.nio.ByteBuffer

// Do not begin the return crossfade if the actual sink playback head has
// already advanced materially beyond the requested catch-up seek position.
private const val SCRATCH_AUDIBLE_CLOCK_MAX_OVERSHOOT_US = 80_000L

/**
 * Control-plane orchestration for the final scratch-to-Media3 ownership handoff.
 *
 * Control-plane methods are called from the service looper or its dedicated
 * release worker, never from an AudioProcessor callback. Capture/sealing remains owned by DspEngineSinkHook;
 * this class enforces the silence barrier, one seek, timestamp alignment and
 * complementary gain ramp around the already route-verified tail renderer.
 */
internal class DjScratchReleaseLifecycle(
    private val transferCoordinator: DjScratchReleaseTransferCoordinator,
    private val handoff: DjScratchReleaseHandoff = DjScratchReleaseHandoff(),
) {
    interface Host {
        fun isCurrentMedia(deckId: String, mediaId: String): Boolean
        fun setScratchGain(deckId: String, gain: Float): Boolean
        /** Restore the prior factor even when a crossfade currently owns the ramp. */
        fun restoreScratchGain(deckId: String, gain: Float): Boolean =
            setScratchGain(deckId, gain)
        fun currentScratchGain(deckId: String): Float?
        fun seekTo(deckId: String, positionMs: Long, expectedMediaId: String): Boolean
    }

    enum class Result {
        READY_FOR_RELEASE,
        WAITING_FOR_PCM_ALIGNMENT,
        CROSSFADE_IN_PROGRESS,
        COMPLETE,
        REJECTED,
        ABORTED,
    }

    private var deckId: String? = null
    private var mediaId: String? = null
    private var generation: Long = -1L
    private var media3Silenced = false
    private var priorScratchGain = 1f
    private var rendererBaseGain = 1f
    private var postSeekPcmAligned = false
    private var audibleClockReachedTarget = false
    private var rendererTailDrained = false

    @Synchronized
    fun begin(generation: Long, deckId: String, mediaId: String): Boolean {
        if (deckId !in setOf("A", "B") || mediaId.isBlank() ||
            !handoff.begin(generation, mediaId)
        ) return false
        this.generation = generation
        this.deckId = deckId
        this.mediaId = mediaId
        media3Silenced = false
        postSeekPcmAligned = false
        audibleClockReachedTarget = false
        rendererTailDrained = false
        return true
    }

    /**
     * Establish Media3 silence through the canonical deck-gain owner before
     * transferring the sealed tail to the exact route-bound renderer.
     */
    @Synchronized
    fun transferSealedTail(
        host: Host,
        output: DjScratchReleaseTailOwnership.OutputContract,
        rendererContract: DjScratchPcmReleaseRenderer.Contract,
        tail: DjScratchReleaseTailBuffer,
        scratchBuffer: ByteBuffer,
        consumerId: String = "resonate-scratch-release",
    ): Result {
        val deck = deckId ?: return Result.REJECTED
        val media = mediaId ?: return Result.REJECTED
        val priorGain = host.currentScratchGain(deck)
        if (!host.isCurrentMedia(deck, media) || media3Silenced ||
            priorGain == null || !priorGain.isFinite() || priorGain !in 0f..1f ||
            !rendererContract.deckVolume.isFinite() || rendererContract.deckVolume !in 0f..1f ||
            !host.setScratchGain(deck, 0f)
        ) return abortInternal(host, generation + 1L)

        priorScratchGain = priorGain
        rendererBaseGain = rendererContract.deckVolume
        media3Silenced = true
        postSeekPcmAligned = false
        audibleClockReachedTarget = false
        rendererTailDrained = false
        val result = transferCoordinator.transferAndHold(
            generation = generation,
            mediaId = media,
            consumerId = consumerId,
            output = output,
            rendererContract = rendererContract,
            tail = tail,
            scratchBuffer = scratchBuffer,
            media3OutputSilenced = true,
        )
        if (result != DjScratchReleaseTransferCoordinator.Result.TAIL_HELD ||
            !host.isCurrentMedia(deck, media)
        ) return abortInternal(host, generation + 1L)
        return Result.READY_FOR_RELEASE
    }

    /** Freeze the platter cursor and issue the only permitted Media3 seek. */
    @Synchronized
    fun requestRelease(host: Host, cursorMediaTimeUs: Long): Result {
        val deck = deckId ?: return Result.REJECTED
        val media = mediaId ?: return Result.REJECTED
        if (!media3Silenced || !host.isCurrentMedia(deck, media) || cursorMediaTimeUs < 0L) {
            return abortInternal(host, generation + 1L)
        }
        // ExoPlayer seeks in milliseconds. Align the state machine to the exact
        // quantized seek target rather than a sub-millisecond cursor value.
        val targetUs = (cursorMediaTimeUs / 1_000L) * 1_000L
        val target = handoff.requestRelease(generation, media, targetUs)
            ?: return abortInternal(host, generation + 1L)
        if (!host.seekTo(deck, target / 1_000L, media) ||
            !handoff.markSeekIssued(generation, media)
        ) return abortInternal(host, generation + 1L)
        return Result.WAITING_FOR_PCM_ALIGNMENT
    }

    /** Called with source-media PTS observed at the post-DSP timestamp boundary. */
    @Synchronized
    fun observePostSeekPcm(
        host: Host,
        mediaId: String,
        presentationTimeUs: Long,
        audibleMediaPositionUs: Long? = null,
    ): Result {
        val deck = deckId ?: return Result.REJECTED
        val expectedMedia = this.mediaId ?: return Result.REJECTED
        if (mediaId != expectedMedia || !host.isCurrentMedia(deck, expectedMedia)) {
            return abortInternal(host, generation + 1L)
        }
        if (!postSeekPcmAligned &&
            handoff.observePostSeekPcm(generation, expectedMedia, presentationTimeUs)
        ) {
            postSeekPcmAligned = true
        }
        val targetPositionUs = handoff.snapshot().targetPositionUs
        if (postSeekPcmAligned && targetPositionUs != null &&
            audibleMediaPositionUs != null
        ) {
            if (audibleMediaPositionUs > targetPositionUs &&
                audibleMediaPositionUs - targetPositionUs >
                    SCRATCH_AUDIBLE_CLOCK_MAX_OVERSHOOT_US
            ) {
                // The playback head has passed the handoff window. Restoring
                // Media3 at this point would splice the tail behind audible
                // playback and create a discontinuity, so fail closed.
                return abortInternal(host, generation + 1L)
            }
            if (audibleMediaPositionUs >= targetPositionUs) {
                audibleClockReachedTarget = true
            }
        }
        return if (postSeekPcmAligned && audibleClockReachedTarget && rendererTailDrained) {
            Result.CROSSFADE_IN_PROGRESS
        } else {
            Result.WAITING_FOR_PCM_ALIGNMENT
        }
    }

    /**
     * Wait for the independent renderer's queued tail to reach the hardware
     * playback head. This is called on a worker while the main looper issues
     * the catch-up seek and observes post-seek PCM.
     */
    fun awaitRendererDrain(host: Host): Result {
        val snapshot = synchronized(this) {
            val deck = deckId ?: return Result.REJECTED
            val media = mediaId ?: return Result.REJECTED
            if (!media3Silenced || !host.isCurrentMedia(deck, media)) {
                return abortInternal(host, generation + 1L)
            }
            Triple(generation, deck, media)
        }

        // Do not hold the lifecycle monitor during the hardware wait: the main
        // looper must remain free to observe fresh post-seek PCM concurrently.
        val drained = transferCoordinator.awaitHeldRendererDrain(snapshot.first)
        return synchronized(this) {
            if (generation != snapshot.first || deckId != snapshot.second ||
                mediaId != snapshot.third
            ) return@synchronized Result.ABORTED
            if (!drained || !host.isCurrentMedia(snapshot.second, snapshot.third)) {
                return@synchronized abortInternal(host, generation + 1L)
            }
            rendererTailDrained = true
            if (postSeekPcmAligned && audibleClockReachedTarget &&
                handoff.snapshot().phase == DjScratchReleaseHandoff.Phase.CROSSFADE_READY
            ) Result.CROSSFADE_IN_PROGRESS else Result.WAITING_FOR_PCM_ALIGNMENT
        }
    }

    /**
     * Apply a linear, complementary crossfade only after timestamp alignment.
     * Media3 gain is always set through Host's canonical gain composer.
     */
    @Synchronized
    fun advanceCrossfade(host: Host, progress: Float): Result {
        val deck = deckId ?: return Result.REJECTED
        val media = mediaId ?: return Result.REJECTED
        if (!progress.isFinite() || progress !in 0f..1f ||
            !postSeekPcmAligned || !audibleClockReachedTarget || !rendererTailDrained ||
            handoff.snapshot().phase != DjScratchReleaseHandoff.Phase.CROSSFADE_READY ||
            !host.isCurrentMedia(deck, media)
        ) return abortInternal(host, generation + 1L)

        val rendererGain = rendererBaseGain * (1f - progress)
        val media3Gain = priorScratchGain * progress
        if (!transferCoordinator.setHeldRendererGain(generation, rendererGain) ||
            !host.setScratchGain(deck, media3Gain)
        ) return abortInternal(host, generation + 1L)

        if (progress < 1f) return Result.CROSSFADE_IN_PROGRESS
        if (!transferCoordinator.closeHeldRenderer(generation) ||
            !handoff.complete(generation, media)
        ) return abortInternal(host, generation + 1L)

        media3Silenced = false
        priorScratchGain = 1f
        rendererBaseGain = 1f
        postSeekPcmAligned = false
        audibleClockReachedTarget = false
        rendererTailDrained = false
        deckId = null
        mediaId = null
        return Result.COMPLETE
    }

    /** Transport, route, media or service lifecycle invalidation. */
    @Synchronized
    fun abort(host: Host, nextGeneration: Long): Result =
        abortInternal(host, maxOf(nextGeneration, generation + 1L))

    @Synchronized
    fun snapshot(): DjScratchReleaseHandoff.State = handoff.snapshot()

    private fun abortInternal(host: Host, nextGeneration: Long): Result {
        val deck = deckId
        val restoreGain = media3Silenced
        transferCoordinator.abort(nextGeneration)
        handoff.abort(nextGeneration)
        if (deck != null && restoreGain) host.restoreScratchGain(deck, priorScratchGain)
        priorScratchGain = 1f
        rendererBaseGain = 1f
        postSeekPcmAligned = false
        audibleClockReachedTarget = false
        rendererTailDrained = false
        generation = nextGeneration
        deckId = null
        mediaId = null
        media3Silenced = false
        return Result.ABORTED
    }
}
