package com.Aetherion.Resonate.dsp

import com.aetherion.resonate.dsp.DjScratchControlMailbox
import com.aetherion.resonate.dsp.DjScratchTrackPcmWindowSource
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.roundToInt
import kotlin.math.min
import kotlin.math.max

/**
 * Audio-thread renderer for immutable, asynchronously decoded track windows.
 * It snapshots one window per PCM block; no decoder, locks, or allocations run
 * in the render loop. A cache miss is recoverable and leaves decoder PCM audible.
 */
internal class DjScratchTrackWindowRenderPolicy {
    private val interpolated = FloatArray(2)
    private var cursorMediaTimeUs = 0.0
    private var velocity = 1.0
    private var lastSequence = Long.MIN_VALUE
    private var scratchActive = false
    private var releaseHold = false
    // If a requested track window is missing, keep decoder passthrough until
    // the platter publishes a newer position. Re-entering at the old anchor
    // after the decoder has advanced would create an audible backwards jump.
    private var cacheMissSequence: Long? = null
    private var cacheMissPublicationGeneration: Long? = null

    fun isScratchActive(): Boolean = scratchActive
    fun cursorMediaTimeUs(): Long? =
        if (scratchActive && cursorMediaTimeUs.isFinite()) cursorMediaTimeUs.toLong() else null

    fun render(
        input: ByteBuffer,
        output: ByteBuffer,
        source: DjScratchTrackPcmWindowSource,
        outputSampleRate: Int,
        outputChannelCount: Int,
        snapshot: DjScratchControlMailbox.Snapshot?,
    ): Boolean {
        val bytesPerFrame = outputChannelCount * Short.SIZE_BYTES
        val inputBytes = input.remaining()
        if (snapshot == null || inputBytes <= 0 || outputSampleRate <= 0 ||
            outputChannelCount !in 1..2 || inputBytes % bytesPerFrame != 0 ||
            output.capacity() < inputBytes
        ) return false

        if (snapshot.active) {
            if (!snapshot.velocity.isFinite() || kotlin.math.abs(snapshot.velocity) > MAX_ABS_VELOCITY) {
                reset()
                return false
            }
            if (cacheMissSequence == snapshot.sequence) {
                val missedAt = cacheMissPublicationGeneration ?: source.publicationGeneration()
                val pageWasPublished = source.publicationGeneration() != missedAt
                // Only a stationary platter can safely retry its exact anchor after
                // a cache publication. During motion, wait for a fresh platter sample
                // so the renderer cannot jump back behind decoder playback.
                if (!pageWasPublished || kotlin.math.abs(snapshot.velocity) > 0.001) return false
                cacheMissSequence = null
                cacheMissPublicationGeneration = null
            }
            if (snapshot.sequence != lastSequence) {
                cacheMissSequence = null
                cacheMissPublicationGeneration = null
                cursorMediaTimeUs = snapshot.anchorMediaTimeUs.toDouble()
                velocity = snapshot.velocity
                lastSequence = snapshot.sequence
            }
            releaseHold = false
        } else {
            if (!scratchActive) return false
            if (snapshot.sequence != lastSequence) {
                // Pointer-up is the final, authoritative platter position. High-rate
                // movement commands are coalesced, so the audio-thread cursor may
                // lag behind the last UI sample when this release snapshot arrives.
                // Align the captured release tail to the exact same anchor that the
                // service will use for its cursor-derived Media3 seek.
                cursorMediaTimeUs = snapshot.anchorMediaTimeUs.toDouble()
                lastSequence = snapshot.sequence
                velocity = 1.0
                releaseHold = true
            }
            if (!releaseHold) return false
        }

        val frames = inputBytes / bytesPerFrame
        val stepUs = velocity * 1_000_000.0 / outputSampleRate.toDouble()
        val finalTimeUs = cursorMediaTimeUs + (frames - 1).coerceAtLeast(0) * stepUs
        // At higher platter velocities the next PCM page must be decoded
        // earlier in media time; scale lookahead so fast reverses/scrubs do not
        // reach a page boundary before the worker can replenish it.
        val prefetchLeadUs = (DjScratchTrackPcmWindowSource.PREFETCH_LEAD_US *
            kotlin.math.abs(velocity)).toLong().coerceAtLeast(
                DjScratchTrackPcmWindowSource.PREFETCH_LEAD_US,
            )
        if (!source.canReadRange(
                min(cursorMediaTimeUs, finalTimeUs),
                max(cursorMediaTimeUs, finalTimeUs),
                prefetchLeadUs,
            )
        ) {
            if (snapshot.active) {
                cacheMissSequence = snapshot.sequence
                cacheMissPublicationGeneration = source.publicationGeneration()
            }
            return false
        }

        val blockStartCursor = cursorMediaTimeUs
        output.clear()
        output.order(ByteOrder.LITTLE_ENDIAN)
        for (frame in 0 until frames) {
            val sourceChannelCount = source.readFrameCached(cursorMediaTimeUs, interpolated)
            if (sourceChannelCount == 0) {
                cursorMediaTimeUs = blockStartCursor
                output.clear()
                return false
            }
            when {
                outputChannelCount == sourceChannelCount -> {
                    for (channel in 0 until outputChannelCount) {
                        output.putShort(toPcm16(interpolated[channel]))
                    }
                }
                outputChannelCount == 2 && sourceChannelCount == 1 -> {
                    val sample = toPcm16(interpolated[0])
                    output.putShort(sample)
                    output.putShort(sample)
                }
                outputChannelCount == 1 && sourceChannelCount == 2 -> {
                    output.putShort(toPcm16((interpolated[0] + interpolated[1]) * 0.5f))
                }
            }
            cursorMediaTimeUs += stepUs
        }
        scratchActive = true
        output.flip()
        return true
    }

    fun reset() {
        cursorMediaTimeUs = 0.0
        velocity = 1.0
        lastSequence = Long.MIN_VALUE
        scratchActive = false
        releaseHold = false
        cacheMissSequence = null
        cacheMissPublicationGeneration = null
    }

    private fun toPcm16(sample: Float): Short =
        sample.coerceIn(Short.MIN_VALUE.toFloat(), Short.MAX_VALUE.toFloat()).roundToInt().toShort()

    private companion object {
        const val MAX_ABS_VELOCITY = 4.0
    }
}
