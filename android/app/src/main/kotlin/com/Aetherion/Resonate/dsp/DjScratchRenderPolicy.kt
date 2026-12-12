package com.Aetherion.Resonate.dsp

import com.aetherion.resonate.dsp.DjScratchPcmRingBuffer
import com.aetherion.resonate.dsp.DjScratchControlMailbox
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.roundToInt

/**
 * Per-physical-deck PCM render policy, owned exclusively by the audio thread.
 *
 * Active platter control reads timestamp-anchored frames from that deck's
 * bounded PCM history. On pointer release it continues rendering the buffered
 * history at 1x; it MUST NOT crossfade to the current Media3 input because the
 * decoder can be ahead of the audible scratch cursor. The service owns the
 * later sealed-tail / seek / PCM-alignment handoff. A generation reset ends
 * this hold. Invalid history fails closed so the caller can abort the handoff.
 *
 * No locks, callbacks, collection operations, or per-frame allocations occur
 * in render(). The interpolation array is allocated once per policy.
 */
internal class DjScratchRenderPolicy {
    private val interpolated = FloatArray(2)
    private var cursorFrame = 0.0
    private var velocity = 1.0
    private var lastSequence = Long.MIN_VALUE
    private var scratchActive = false
    private var releaseHold = false

    internal fun isScratchActiveForTest(): Boolean = scratchActive
    internal fun isReleaseHoldForTest(): Boolean = releaseHold
    internal fun cursorFrameForTest(): Double = cursorFrame

    /** Cursor destination after the last rendered output frame, in media time. */
    fun cursorMediaTimeUs(ring: DjScratchPcmRingBuffer): Long? =
        if (scratchActive) ring.mediaTimeUsAtFramePosition(cursorFrame) else null

    /**
     * Renders a complete PCM16 block into [output]. The input buffer is never
     * advanced or modified. Returns true only when output contains a complete
     * scratch block; false means the caller must pass input through and abort
     * any release handoff that was relying on scratch continuity.
     */
    fun render(
        input: ByteBuffer,
        output: ByteBuffer,
        ring: DjScratchPcmRingBuffer,
        snapshot: DjScratchControlMailbox.Snapshot?,
    ): Boolean {
        val inputBytes = input.remaining()
        val bytesPerFrame = ring.channelCount * Short.SIZE_BYTES
        if (snapshot == null || inputBytes == 0 || inputBytes % bytesPerFrame != 0 ||
            output.capacity() < inputBytes || ring.availableFrames == 0
        ) {
            reset()
            return false
        }

        val frameCount = inputBytes / bytesPerFrame
        output.clear()
        output.order(ByteOrder.LITTLE_ENDIAN)

        if (snapshot.active) {
            if (!snapshot.velocity.isFinite() || kotlin.math.abs(snapshot.velocity) > MAX_ABS_VELOCITY) {
                reset()
                return false
            }
            if (snapshot.sequence != lastSequence) {
                val anchor = ring.framePositionAtMediaTimeUs(snapshot.anchorMediaTimeUs)
                if (anchor == null) {
                    reset()
                    return false
                }
                cursorFrame = anchor
                velocity = snapshot.velocity
                lastSequence = snapshot.sequence
            }
            releaseHold = false
        } else {
            if (!scratchActive) return false
            if (snapshot.sequence != lastSequence) {
                // Pointer-up is not permission to jump to decoder-ahead input.
                // Keep reading the same PCM history at normal forward rate while
                // the control plane seals/transfers the release tail and seeks.
                lastSequence = snapshot.sequence
                velocity = 1.0
                releaseHold = true
            }
            if (!releaseHold) return false
        }

        val blockStartCursor = cursorFrame
        for (frame in 0 until frameCount) {
            if (!ring.readInterpolatedFrame(cursorFrame, interpolated)) {
                cursorFrame = blockStartCursor
                output.clear()
                return false
            }
            for (channel in 0 until ring.channelCount) {
                output.putShort(toPcm16(interpolated[channel]))
            }
            cursorFrame += velocity
        }
        scratchActive = true
        output.flip()
        return true
    }

    /**
     * Continue a track-window gesture from its final platter anchor when the
     * decoded window no longer covers the release block. The rolling PCM ring
     * is a bounded fallback: it may continue the handoff only if it still owns
     * the exact release anchor. This avoids falling straight to decoder-ahead
     * PCM merely because the larger asynchronous window missed its boundary.
     */
    fun renderReleaseFromAnchor(
        input: ByteBuffer,
        output: ByteBuffer,
        ring: DjScratchPcmRingBuffer,
        snapshot: DjScratchControlMailbox.Snapshot?,
    ): Boolean {
        if (snapshot == null || snapshot.active || input.remaining() == 0) return false
        val anchor = ring.framePositionAtMediaTimeUs(snapshot.anchorMediaTimeUs) ?: return false
        cursorFrame = anchor
        velocity = 1.0
        lastSequence = snapshot.sequence
        scratchActive = true
        releaseHold = true
        return render(input, output, ring, snapshot)
    }

    /** Clears per-track/per-flush cursor state without touching the PCM ring. */
    fun reset() {
        cursorFrame = 0.0
        velocity = 1.0
        lastSequence = Long.MIN_VALUE
        scratchActive = false
        releaseHold = false
    }

    private fun toPcm16(sample: Float): Short =
        sample.coerceIn(Short.MIN_VALUE.toFloat(), Short.MAX_VALUE.toFloat())
            .roundToInt().toShort()

    private companion object {
        const val MAX_ABS_VELOCITY = 4.0
    }
}
