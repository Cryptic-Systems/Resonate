package com.aetherion.resonate.dsp

import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.floor

/**
 * Lock-free read side and bounded asynchronous prefetch coordinator for track-wide
 * scratch PCM. Decoder work is supplied by the media layer and MUST run on the
 * supplied worker executor, never on the audio render thread.
 *
 * A published window is immutable. The render thread only reads its snapshot;
 * cache misses enqueue/coalesce a decode request and return immediately.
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
    private val published = AtomicReference<Window?>(null)
    private val requestedCenterUs = AtomicLong(NO_REQUEST)
    private val workerScheduled = AtomicBoolean(false)
    private val closed = AtomicBoolean(false)

    /** Replaces the active source and invalidates every old-track window/request. */
    fun setTrack(trackKey: String?) {
        val nextGeneration = generation.incrementAndGet()
        track.set(if (trackKey.isNullOrBlank()) null else Track(trackKey, nextGeneration))
        published.set(null)
        requestedCenterUs.set(NO_REQUEST)
    }

    /**
     * Audio-thread-safe, non-blocking sample read. A miss schedules a coalesced
     * background request and returns false so the caller can use safe fallback.
     */
    fun readFrame(mediaTimeUs: Long, output: FloatArray): Boolean {
        if (closed.get() || mediaTimeUs < 0L) return false
        val active = track.get() ?: return false
        val window = published.get()
        if (window != null && window.trackKey == active.key &&
            mediaTimeUs >= window.startMediaTimeUs && mediaTimeUs <= window.endMediaTimeUs &&
            window.readInterpolated(mediaTimeUs, output)
        ) return true
        request(mediaTimeUs)
        return false
    }

    /** Immutable cache snapshot covering an entire render block, or a non-blocking miss. */
    fun windowForRange(startMediaTimeUs: Double, endMediaTimeUs: Double): Window? {
        if (closed.get() || !startMediaTimeUs.isFinite() || !endMediaTimeUs.isFinite()) return null
        val active = track.get() ?: return null
        val window = published.get()
        if (window != null && window.trackKey == active.key &&
            startMediaTimeUs >= window.startMediaTimeUs.toDouble() &&
            endMediaTimeUs <= window.endMediaTimeUs.toDouble()
        ) return window
        requestWindow(((startMediaTimeUs + endMediaTimeUs) * 0.5).toLong().coerceAtLeast(0L))
        return null
    }

    private fun requestWindow(mediaTimeUs: Long) {
        if (closed.get() || mediaTimeUs < 0L || track.get() == null) return
        requestedCenterUs.set(mediaTimeUs)
        scheduleWorker()
    }

    fun isReadyAt(mediaTimeUs: Long): Boolean {
        if (closed.get() || mediaTimeUs < 0L) return false
        val active = track.get() ?: return false
        val window = published.get() ?: return false
        return window.trackKey == active.key &&
            mediaTimeUs in window.startMediaTimeUs..window.endMediaTimeUs
    }

    /** Can be called from the control plane to warm a platter anchor in advance. */
    fun request(mediaTimeUs: Long) {
        if (closed.get() || mediaTimeUs < 0L || track.get() == null) return
        val current = published.get()
        if (current != null && mediaTimeUs >= current.startMediaTimeUs &&
            mediaTimeUs <= current.endMediaTimeUs
        ) return
        requestedCenterUs.set(mediaTimeUs)
        scheduleWorker()
    }

    private fun scheduleWorker() {
        if (closed.get() || !workerScheduled.compareAndSet(false, true)) return
        try {
            worker.execute {
                try {
                    while (!closed.get()) {
                        val targetUs = requestedCenterUs.getAndSet(NO_REQUEST)
                        if (targetUs == NO_REQUEST) break
                        val active = track.get() ?: continue
                        val decoded = runCatching {
                            decoder.decode(active.key, targetUs, windowDurationUs)
                        }.getOrNull() ?: continue
                        if (closed.get() || generation.get() != active.generation ||
                            track.get() != active || decoded.trackKey != active.key ||
                            targetUs !in decoded.startMediaTimeUs..decoded.endMediaTimeUs
                        ) continue
                        published.set(decoded)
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

    override fun close() {
        if (closed.compareAndSet(false, true)) {
            generation.incrementAndGet()
            track.set(null)
            published.set(null)
            requestedCenterUs.set(NO_REQUEST)
        }
    }

    companion object {
        const val DEFAULT_WINDOW_DURATION_US = 8_000_000L
        const val MAX_WINDOW_FRAMES = 1_536_000 // 8s at 192 kHz; 6 MiB stereo PCM16.
        private const val NO_REQUEST = Long.MIN_VALUE
    }
}
