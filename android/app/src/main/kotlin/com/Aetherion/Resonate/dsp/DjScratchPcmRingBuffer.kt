package com.aetherion.resonate.dsp

import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Fixed-capacity, interleaved PCM16 history for one physical DJ deck.
 *
 * The owner must call every method from the same audio-processing thread.
 * No locks, resizing, callbacks or per-frame objects are used. Absolute frame
 * indices remain monotonic while storage wraps; timestamps are retained per
 * frame so discontinuous input blocks cannot be mistaken for contiguous media.
 *
 * The timestamp processor appends each Media3 PCM block before native DSP.
 * The per-deck render policy reads this bounded history when a validated
 * platter control is active; normal playback remains pass-through.
 */
internal class DjScratchPcmRingBuffer(
    val sampleRate: Int,
    val channelCount: Int,
    val capacityFrames: Int,
) {
    companion object {
        const val MAX_CAPACITY_FRAMES = 192_000 // Four seconds at 48 kHz.
    }

    private val samples: ShortArray
    private val mediaTimesUs: LongArray
    // Binary media-time lookup is safe while retained timestamps are strictly increasing.
    // Forward gaps are allowed; interpolation checks each local frame interval.
    private var mediaTimesMonotonic = true
    // First frame in the newest contiguous timestamp segment. Older segments
    // remain readable, but readiness only advertises this segment to avoid
    // accepting an anchor in a timestamp hole after a protected append stall.
    private var latestContiguousSegmentStartFrame = 0L

    val latestContiguousSegmentStartMediaTimeUs: Long?
        get() {
            if (nextWriteFrame <= oldestFrame) return null
            val start = maxOf(oldestFrame, latestContiguousSegmentStartFrame)
            return mediaTimeUsAtFrame(start)
        }

    val latestContiguousSegmentEndMediaTimeUs: Long?
        get() = newestMediaTimeUs

    val latestContiguousSegmentAvailableFrames: Int
        get() = if (nextWriteFrame <= oldestFrame) 0 else
            (nextWriteFrame - maxOf(oldestFrame, latestContiguousSegmentStartFrame))
                .coerceAtMost(Int.MAX_VALUE.toLong()).toInt()

    /** Absolute index assigned to the next appended frame. */
    var nextWriteFrame: Long = 0L
        private set

    /** First absolute frame still valid after wrap or an explicit clear. */
    var oldestFrame: Long = 0L
        private set

    val availableFrames: Int
        get() = (nextWriteFrame - oldestFrame).toInt()

    /** Bounds of the currently retained timestamped history; audio-thread owned. */
    val oldestMediaTimeUs: Long?
        get() = mediaTimeUsAtFrame(oldestFrame)

    val newestMediaTimeUs: Long?
        get() = if (nextWriteFrame > oldestFrame) mediaTimeUsAtFrame(nextWriteFrame - 1L) else null

    val hasMonotonicMediaTimes: Boolean
        get() = mediaTimesMonotonic

    init {
        require(sampleRate > 0) { "sampleRate must be positive" }
        require(channelCount in 1..2) { "only mono/stereo PCM16 is supported" }
        require(capacityFrames in 1..MAX_CAPACITY_FRAMES) {
            "capacityFrames must be between 1 and $MAX_CAPACITY_FRAMES"
        }
        samples = ShortArray(capacityFrames * channelCount)
        mediaTimesUs = LongArray(capacityFrames)
    }

    /**
     * Copies complete PCM16 frames from [input] and associates every stored
     * frame with its source-media timestamp. [input] is not advanced.
     *
     * If a block exceeds capacity, only its newest frames are retained.
     * Returns the number of frames appended, or zero for malformed/empty data.
     */
    fun append(
        input: ByteBuffer,
        presentationTimeUs: Long,
        protectedFrame: Long? = null,
    ): Int {
        if (presentationTimeUs < 0L || !input.hasRemaining()) return 0
        val bytesPerFrame = channelCount * Short.SIZE_BYTES
        val byteCount = input.remaining()
        if (byteCount % bytesPerFrame != 0) return 0

        val totalFrames = byteCount / bytesPerFrame
        if (protectedFrame != null) {
            // Do not evict the active platter cursor. If the decoder has moved
            // more than one ring-capacity ahead during a long reverse gesture,
            // stop accepting new history until the cursor catches up.
            if (protectedFrame !in oldestFrame until nextWriteFrame) return 0
            val projectedOldest = maxOf(
                oldestFrame,
                (nextWriteFrame + totalFrames.toLong() - capacityFrames).coerceAtLeast(0L),
            )
            if (projectedOldest > kotlin.math.floor(protectedFrame.toDouble()).toLong()) return 0
        }
        val skippedFrames = (totalFrames - capacityFrames).coerceAtLeast(0)
        val framesToCopy = totalFrames - skippedFrames
        val source = input.duplicate().order(ByteOrder.LITTLE_ENDIAN)
        source.position(source.position() + skippedFrames * bytesPerFrame)

        val skippedTimeNumerator = skippedFrames.toLong() * 1_000_000L
        var framePtsUs = presentationTimeUs + skippedTimeNumerator / sampleRate
        val firstAbsoluteFrame = nextWriteFrame + skippedFrames
        if (totalFrames > 0) {
            if (nextWriteFrame == oldestFrame) {
                latestContiguousSegmentStartFrame = firstAbsoluteFrame
            } else if (skippedFrames == 0) {
                val previousPts = mediaTimesUs[((nextWriteFrame - 1L) % capacityFrames).toInt()]
                val expectedIntervalUs = 1_000_000.0 / sampleRate
                // A protected append can be rejected while the platter cursor
                // is holding old PCM. Mark the new contiguous segment explicitly
                // so control-thread readiness cannot mistake a timestamp hole
                // between retained segments for a valid scratch anchor.
                val deltaUs = framePtsUs - previousPts
                if (deltaUs <= 0L) {
                    mediaTimesMonotonic = false
                } else if (kotlin.math.abs(deltaUs - expectedIntervalUs) > 1.5) {
                    latestContiguousSegmentStartFrame = firstAbsoluteFrame
                }
            } else {
                latestContiguousSegmentStartFrame = firstAbsoluteFrame
            }
        }
        var ptsRemainder = skippedTimeNumerator % sampleRate
        val ptsStepWholeUs = 1_000_000L / sampleRate
        val ptsStepRemainder = 1_000_000L % sampleRate
        for (frame in 0 until framesToCopy) {
            val absoluteFrame = firstAbsoluteFrame + frame
            val slot = (absoluteFrame % capacityFrames).toInt()
            val sampleOffset = slot * channelCount
            for (channel in 0 until channelCount) {
                samples[sampleOffset + channel] = source.short
            }
            if (frame > 0) {
                val previousPts = mediaTimesUs[((absoluteFrame - 1L) % capacityFrames).toInt()]
                if (framePtsUs <= previousPts) mediaTimesMonotonic = false
            }
            mediaTimesUs[slot] = framePtsUs
            framePtsUs += ptsStepWholeUs
            ptsRemainder += ptsStepRemainder
            if (ptsRemainder >= sampleRate) {
                framePtsUs += ptsRemainder / sampleRate
                ptsRemainder %= sampleRate.toLong()
            }
        }
        nextWriteFrame += totalFrames.toLong()
        oldestFrame = maxOf(oldestFrame, (nextWriteFrame - capacityFrames).coerceAtLeast(0L))
        return framesToCopy
    }

    /** Copies one retained interleaved frame into [destination]. */
    fun readFrame(absoluteFrame: Long, destination: ShortArray, offset: Int = 0): Boolean {
        if (absoluteFrame !in oldestFrame until nextWriteFrame) return false
        if (offset < 0 || offset + channelCount > destination.size) return false
        val slot = (absoluteFrame % capacityFrames).toInt()
        val sourceOffset = slot * channelCount
        for (channel in 0 until channelCount) {
            destination[offset + channel] = samples[sourceOffset + channel]
        }
        return true
    }

    /** Returns the original media PTS associated with a retained frame. */
    fun mediaTimeUsAtFrame(absoluteFrame: Long): Long? {
        if (absoluteFrame !in oldestFrame until nextWriteFrame) return null
        return mediaTimesUs[(absoluteFrame % capacityFrames).toInt()]
    }

    /**
     * Resolves a media-time anchor to a fractional absolute PCM frame.
     *
     * Lookup is logarithmic and rejects out-of-window anchors, non-monotonic
     * timestamp history, and gaps larger than one sample interval. This keeps
     * a platter anchor from silently snapping across a seek/discontinuity.
     */
    fun framePositionAtMediaTimeUs(mediaTimeUs: Long): Double? {
        if (mediaTimeUs < 0L || !mediaTimesMonotonic ||
            nextWriteFrame <= oldestFrame
        ) return null
        val firstPts = mediaTimeUsAtFrame(oldestFrame) ?: return null
        val lastPts = mediaTimeUsAtFrame(nextWriteFrame - 1L) ?: return null
        if (mediaTimeUs < firstPts || mediaTimeUs > lastPts) return null

        var low = oldestFrame
        var high = nextWriteFrame - 1L
        while (low < high) {
            val middle = low + (high - low) / 2L
            val pts = mediaTimeUsAtFrame(middle) ?: return null
            if (pts < mediaTimeUs) low = middle + 1L else high = middle
        }

        val upperFrame = low
        val upperPts = mediaTimeUsAtFrame(upperFrame) ?: return null
        if (upperPts == mediaTimeUs || upperFrame == oldestFrame) {
            return upperFrame.toDouble()
        }
        val lowerFrame = upperFrame - 1L
        val lowerPts = mediaTimeUsAtFrame(lowerFrame) ?: return null
        val intervalUs = upperPts - lowerPts
        val expectedIntervalUs = 1_000_000.0 / sampleRate
        if (intervalUs <= 0L ||
            kotlin.math.abs(intervalUs - expectedIntervalUs) > 1.5
        ) return null
        val fraction = (mediaTimeUs - lowerPts).toDouble() / intervalUs.toDouble()
        return lowerFrame.toDouble() + fraction.coerceIn(0.0, 1.0)
    }

    /** Resolves a fractional retained frame to source media time without allocating. */
    fun mediaTimeUsAtFramePosition(framePosition: Double): Long? {
        if (!framePosition.isFinite() || !mediaTimesMonotonic ||
            nextWriteFrame <= oldestFrame
        ) return null
        val lower = kotlin.math.floor(framePosition).toLong()
        val fraction = framePosition - lower
        val upper = if (fraction == 0.0) lower else lower + 1L
        if (lower !in oldestFrame until nextWriteFrame ||
            upper !in oldestFrame until nextWriteFrame
        ) return null
        val lowerPts = mediaTimeUsAtFrame(lower) ?: return null
        if (upper == lower) return lowerPts
        val upperPts = mediaTimeUsAtFrame(upper) ?: return null
        val intervalUs = upperPts - lowerPts
        val expectedIntervalUs = 1_000_000.0 / sampleRate
        if (intervalUs <= 0L || kotlin.math.abs(intervalUs - expectedIntervalUs) > 1.5) {
            return null
        }
        return (lowerPts.toDouble() + intervalUs.toDouble() * fraction)
            .toLong().takeIf { it >= 0L }
    }

    /**
     * Linearly interpolates a fractional source-frame position into [destination].
     * Interpolation is rejected across a media-time discontinuity, so a scratch
     * reader cannot blend unrelated blocks after a seek or decoder timestamp jump.
     */
    fun readInterpolatedFrame(
        framePosition: Double,
        destination: FloatArray,
        offset: Int = 0,
    ): Boolean {
        if (!framePosition.isFinite() || offset < 0 ||
            offset + channelCount > destination.size ||
            nextWriteFrame <= oldestFrame
        ) return false
        val lowerFrame = kotlin.math.floor(framePosition).toLong()
        val fraction = framePosition - lowerFrame
        val upperFrame = if (fraction == 0.0) lowerFrame else lowerFrame + 1L
        if (lowerFrame !in oldestFrame until nextWriteFrame ||
            upperFrame !in oldestFrame until nextWriteFrame
        ) return false

        if (upperFrame != lowerFrame) {
            val lowerPts = mediaTimeUsAtFrame(lowerFrame) ?: return false
            val upperPts = mediaTimeUsAtFrame(upperFrame) ?: return false
            val expectedStep = 1_000_000.0 / sampleRate
            if (kotlin.math.abs((upperPts - lowerPts) - expectedStep) > 1.5) {
                return false
            }
        }

        val lowerSlot = (lowerFrame % capacityFrames).toInt() * channelCount
        val upperSlot = (upperFrame % capacityFrames).toInt() * channelCount
        for (channel in 0 until channelCount) {
            val first = samples[lowerSlot + channel].toFloat()
            val second = samples[upperSlot + channel].toFloat()
            destination[offset + channel] = first + (second - first) * fraction.toFloat()
        }
        return true
    }

    /** Invalidates history in O(1), preserving absolute frame-index monotonicity. */
    fun clear() {
        oldestFrame = nextWriteFrame
        mediaTimesMonotonic = true
        latestContiguousSegmentStartFrame = nextWriteFrame
    }
}

/**
 * Audio-thread-owned bidirectional playback cursor over a ring's absolute frame
 * range. Velocity is measured in source frames per output frame: 1 is forward
 * normal-rate, -1 reverse, and 0 holds. This is control math only; it does not
 * render audio or imply that reverse playback is enabled in the application.
 */
internal class DjScratchFrameCursor(
    private val maximumAbsVelocity: Double = 4.0,
) {
    var positionFrame: Double = 0.0
        private set

    var velocity: Double = 1.0
        private set

    init {
        require(maximumAbsVelocity.isFinite() && maximumAbsVelocity >= 1.0)
    }

    fun setVelocity(value: Double): Boolean {
        if (!value.isFinite()) return false
        velocity = value.coerceIn(-maximumAbsVelocity, maximumAbsVelocity)
        return true
    }

    fun seekTo(frame: Double, oldestFrame: Long, nextWriteFrame: Long): Boolean {
        if (!frame.isFinite() || nextWriteFrame <= oldestFrame) return false
        positionFrame = frame.coerceIn(oldestFrame.toDouble(), (nextWriteFrame - 1L).toDouble())
        return true
    }

    /**
     * Advances by [outputFrames], clamping to retained history. Returns null
     * when the ring has no frames. A reverse cursor cannot underflow the oldest
     * retained frame; a forward cursor cannot read beyond the newest frame.
     */
    fun advance(
        outputFrames: Int,
        oldestFrame: Long,
        nextWriteFrame: Long,
    ): Double? {
        if (outputFrames < 0 || nextWriteFrame <= oldestFrame) return null
        positionFrame = (positionFrame + velocity * outputFrames)
            .coerceIn(oldestFrame.toDouble(), (nextWriteFrame - 1L).toDouble())
        return positionFrame
    }
}
