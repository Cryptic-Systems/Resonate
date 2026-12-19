package com.aetherion.resonate.dsp

import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.floor
import kotlin.math.min

/**
 * Lock-free read side and bounded asynchronous prefetch coordinator for track-wide
 * scratch PCM. Decoder work is supplied by the media layer and MUST run on the
 * supplied worker executor, never on the audio render thread.
 *
 * Two immutable overlapping windows are retained per deck: the current region and
 * its prefetched neighbor. The cache slides with the platter, so an individual
 * decode window is a bounded memory page, not a maximum scratch-performance
 * duration. The render thread only reads snapshots; cache misses enqueue/coalesce
 * decode requests and return immediately. The control plane pumps those requests, so
 * the audio callback never submits work to the executor.
 */
internal class DjScratchTrackPcmWindowSource(
    private val worker: Executor,
    private val decoder: Decoder,
    private val windowDurationUs: Long = DEFAULT_WINDOW_DURATION_US,
) : AutoCloseable {
    fun interface Decoder {
        fun decode(trackKey: String, centerMediaTimeUs: Long, durationUs: Long): Window?
    }

    data class Window(
        val trackKey: String,
        val startMediaTimeUs: Long,
        val sampleRate: Int,
        val channelCount: Int,
        val samples: ShortArray,
    ) {
        val frameCount: Int get() = samples.size / channelCount
        val endMediaTimeUs: Long
            get() = startMediaTimeUs + (frameCount - 1L).coerceAtLeast(0L) * 1_000_000L / sampleRate

        init {
            require(trackKey.isNotBlank())
            require(startMediaTimeUs >= 0L)
            require(sampleRate in 8_000..192_000)
            require(channelCount in 1..2)
            require(samples.isNotEmpty() && samples.size % channelCount == 0)
            require(frameCount <= MAX_WINDOW_FRAMES)
        }

        internal fun readInterpolated(mediaTimeUs: Long, output: FloatArray): Boolean =
            readInterpolated(mediaTimeUs.toDouble(), output)

        internal fun readInterpolated(mediaTimeUs: Double, output: FloatArray): Boolean {
            if (output.size < channelCount || !mediaTimeUs.isFinite() ||
                mediaTimeUs < startMediaTimeUs.toDouble() ||
                mediaTimeUs > endMediaTimeUs.toDouble()
            ) return false
            val framePosition = (mediaTimeUs - startMediaTimeUs.toDouble()) *
                sampleRate.toDouble() / 1_000_000.0
            val first = floor(framePosition).toInt()
            val fraction = framePosition - first
            if (first < 0 || first >= frameCount) return false
            val second = (first + 1).coerceAtMost(frameCount - 1)
            for (channel in 0 until channelCount) {
                val a = samples[first * channelCount + channel].toFloat()
                val b = samples[second * channelCount + channel].toFloat()
                output[channel] = a + (b - a) * fraction.toFloat()
            }
            return true
        }
    }

    private data class Track(val key: String, val generation: Long)
    private val generation = AtomicLong(0L)
    private val track = AtomicReference<Track?>(null)
    // Arrays are replaced only by the worker/control plane and are immutable once published.
    private val published = AtomicReference<Array<Window>>(emptyArray())
    private val requestedCenterUs = AtomicLong(NO_REQUEST)
    private val workerScheduled = AtomicBoolean(false)
    private val publicationVersion = AtomicLong(0L)
    private val closed = AtomicBoolean(false)

    /** Replaces the active source and invalidates every old-track window/request. */
    fun setTrack(trackKey: String?) {
        val nextGeneration = generation.incrementAndGet()
        track.set(if (trackKey.isNullOrBlank()) null else Track(trackKey, nextGeneration))
        published.set(emptyArray())
        requestedCenterUs.set(NO_REQUEST)
        publicationVersion.incrementAndGet()
    }

    /** Changes whenever a new immutable PCM page becomes visible to the render thread. */
    fun publicationGeneration(): Long = publicationVersion.get()

    /** Audio-thread-safe, non-blocking sample read. A miss schedules a coalesced background request. */
    fun readFrame(mediaTimeUs: Long, output: FloatArray): Boolean {
        if (readFrameCached(mediaTimeUs.toDouble(), output) > 0) {
            val active = track.get() ?: return false
            for (window in published.get()) {
                if (window.trackKey == active.key &&
                    mediaTimeUs in window.startMediaTimeUs..window.endMediaTimeUs
                ) {
                    maybePrefetch(window, mediaTimeUs.toDouble(), mediaTimeUs.toDouble())
                    break
                }
            }
            return true
        }
        requestWindow(mediaTimeUs)
        return false
    }

    /** Reads from the current immutable snapshot without scheduling work per sample. */
    /** Returns the source channel count, or zero when the requested sample is unavailable. */
    fun readFrameCached(mediaTimeUs: Double, output: FloatArray): Int {
        if (closed.get() || !mediaTimeUs.isFinite() || mediaTimeUs < 0.0) return 0
        val active = track.get() ?: return 0
        for (window in published.get()) {
            if (window.trackKey == active.key &&
                mediaTimeUs >= window.startMediaTimeUs.toDouble() &&
                mediaTimeUs <= window.endMediaTimeUs.toDouble() &&
                window.readInterpolated(mediaTimeUs, output)
            ) return window.channelCount
        }
        return 0
    }

    /**
     * Checks whether one or more overlapping pages cover the complete render
     * block. A block may straddle a page boundary; requiring one page to cover
     * every frame would create an avoidable audio dropout despite a warm neighbor.
     */
    fun canReadRange(
        startMediaTimeUs: Double,
        endMediaTimeUs: Double,
        prefetchLeadUs: Long = PREFETCH_LEAD_US,
    ): Boolean {
        if (closed.get() || !startMediaTimeUs.isFinite() || !endMediaTimeUs.isFinite()) return false
        val active = track.get() ?: return false
        val low = min(startMediaTimeUs, endMediaTimeUs)
        val high = maxOf(startMediaTimeUs, endMediaTimeUs)
        val windows = published.get()
        var coveredUntil = low
        var first: Window? = null
        var last: Window? = null
        for (window in windows) {
            if (window.trackKey != active.key) continue
            val start = window.startMediaTimeUs.toDouble()
            val end = window.endMediaTimeUs.toDouble()
            if (end < coveredUntil || start > coveredUntil) continue
            if (first == null) first = window
            if (end > coveredUntil) {
                coveredUntil = end
                last = window
            }
            if (coveredUntil >= high) {
                maybePrefetch(first, low, low, prefetchLeadUs)
                maybePrefetch(last ?: first, high, high, prefetchLeadUs)
                return true
            }
        }
        // The render block has crossed beyond the currently published PCM.
        // Request the first missing point, not the block midpoint: at high platter
        // velocity the midpoint can still lie inside the old page, causing
        // requestWindow() to incorrectly conclude that no decode is needed.
        // A one-microsecond step also avoids hasPublishedWindowAt() treating an
        // inclusive page endpoint as already covering the missing next sample.
        val missingPointUs = when {
            first == null -> low
            coveredUntil < high -> coveredUntil + 1.0
            else -> (low + high) * 0.5
        }
        // Queue directional neighbor replenishment first. It may request a
        // speculative page beyond the retained edge; the exact missing render
        // point must be the final request so coalescing cannot replace the page
        // required to resume the current platter position.
        first?.let { maybePrefetch(it, low, low, prefetchLeadUs) }
        last?.let { maybePrefetch(it, coveredUntil, coveredUntil, prefetchLeadUs) }
        requestWindow(missingPointUs.toLong().coerceAtLeast(0L))
        return false
    }

    private fun maybePrefetch(
        window: Window, lowUs: Double, highUs: Double, prefetchLeadUs: Long = PREFETCH_LEAD_US,
    ) {
        val leftRemaining = lowUs - window.startMediaTimeUs.toDouble()
        val rightRemaining = window.endMediaTimeUs.toDouble() - highUs
        when {
            leftRemaining in 0.0..prefetchLeadUs.toDouble() ->
                requestWindow((window.startMediaTimeUs - PREFETCH_OVERLAP_US).coerceAtLeast(0L))
            rightRemaining in 0.0..prefetchLeadUs.toDouble() ->
                requestWindow(safeAdd(window.endMediaTimeUs, PREFETCH_OVERLAP_US))
        }
    }

    private fun requestWindow(mediaTimeUs: Long) {
        if (closed.get() || mediaTimeUs < 0L || track.get() == null ||
            hasPublishedWindowAt(mediaTimeUs)
        ) return
        // Audio callback only publishes a request; executor submission is deferred
        // to request(), which is called by the service control plane.
        requestedCenterUs.set(mediaTimeUs)
    }

    private fun hasPublishedWindowAt(mediaTimeUs: Long): Boolean {
        val active = track.get() ?: return false
        for (window in published.get()) {
            if (window.trackKey == active.key &&
                mediaTimeUs in window.startMediaTimeUs..window.endMediaTimeUs
            ) return true
        }
        return false
    }

    /** Can be called from the control plane to warm a platter anchor in advance. */
    fun request(mediaTimeUs: Long) {
        if (closed.get() || mediaTimeUs < 0L || track.get() == null) return
        // Preserve a precise missing-page request published by canReadRange().
        requestedCenterUs.compareAndSet(NO_REQUEST, mediaTimeUs)
        scheduleWorker()
    }

    fun isReadyAt(mediaTimeUs: Long): Boolean =
        !closed.get() && mediaTimeUs >= 0L && hasPublishedWindowAt(mediaTimeUs)

    private fun scheduleWorker() {
        if (closed.get() || !workerScheduled.compareAndSet(false, true)) return
        try {
            worker.execute {
                try {
                    while (!closed.get()) {
                        val targetUs = requestedCenterUs.getAndSet(NO_REQUEST)
                        if (targetUs == NO_REQUEST) break
                        val active = track.get() ?: continue
                        if (hasPublishedWindowAt(targetUs)) continue
                        val decoded = runCatching {
                            decoder.decode(active.key, targetUs, windowDurationUs)
                        }.getOrNull() ?: continue
                        if (closed.get() || generation.get() != active.generation ||
                            track.get() != active || decoded.trackKey != active.key ||
                            targetUs !in decoded.startMediaTimeUs..decoded.endMediaTimeUs
                        ) continue
                        publishNeighbor(active, decoded, targetUs)
                    }
                } finally {
                    workerScheduled.set(false)
                    if (requestedCenterUs.get() != NO_REQUEST) scheduleWorker()
                }
            }
        } catch (_: RuntimeException) {
            workerScheduled.set(false)
        }
    }

    /** Keep the decoded page and the closest useful existing neighbor; never allocate on render. */
    private fun publishNeighbor(active: Track, decoded: Window, targetUs: Long) {
        if (track.get() != active || generation.get() != active.generation) return
        val existing = published.get()
        val candidates = ArrayList<Window>(MAX_CACHED_WINDOWS + 1)
        candidates.add(decoded)
        for (window in existing) {
            if (window.trackKey != active.key || window === decoded) continue
            // Exact duplicate/near-identical decode pages waste memory; keep the fresher page.
            if (window.startMediaTimeUs != decoded.startMediaTimeUs) {
                candidates.add(window)
            }
        }
        candidates.sortBy { kotlin.math.abs(windowCenterUs(it) - targetUs.toDouble()) }
        val retained = candidates.take(MAX_CACHED_WINDOWS).sortedBy { it.startMediaTimeUs }.toTypedArray()
        published.set(retained)
        publicationVersion.incrementAndGet()
    }

    private fun windowCenterUs(window: Window): Double =
        (window.startMediaTimeUs.toDouble() + window.endMediaTimeUs.toDouble()) * 0.5

    private fun safeAdd(value: Long, increment: Long): Long =
        if (value > Long.MAX_VALUE - increment) Long.MAX_VALUE else value + increment

    override fun close() {
        if (closed.compareAndSet(false, true)) {
            generation.incrementAndGet()
            track.set(null)
            published.set(emptyArray())
            requestedCenterUs.set(NO_REQUEST)
            publicationVersion.incrementAndGet()
        }
    }

    companion object {
        const val DEFAULT_WINDOW_DURATION_US = 8_000_000L
        const val MAX_WINDOW_FRAMES = 1_536_000 // 8s at 192 kHz; 6 MiB stereo PCM16.
        const val MAX_CACHED_WINDOWS = 2
        const val PREFETCH_LEAD_US = 1_500_000L
        const val PREFETCH_OVERLAP_US = 2_000_000L
        private const val NO_REQUEST = Long.MIN_VALUE
    }
}
