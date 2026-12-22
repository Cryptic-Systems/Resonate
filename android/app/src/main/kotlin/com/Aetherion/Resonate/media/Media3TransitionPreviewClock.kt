package com.Aetherion.Resonate.media

/**
 * Monotonic, pausable clock for an isolated transition audition.
 *
 * Positions are elapsed offsets inside the clipped preview windows, not source
 * timestamps. The native preview players receive the same clip-relative offset.
 */
internal class Media3TransitionPreviewClock(
    private val durationMs: Long,
) {
    private var elapsedMs = 0L
    private var anchorElapsedRealtimeMs = 0L
    private var started = false
    private var running = false

    init {
        require(durationMs > 0L) { "Preview duration must be positive." }
    }

    fun start(nowElapsedRealtimeMs: Long) {
        elapsedMs = 0L
        anchorElapsedRealtimeMs = nowElapsedRealtimeMs
        started = true
        running = true
    }

    fun pause(nowElapsedRealtimeMs: Long): Boolean {
        if (!started || !running) return false
        elapsedMs = positionAt(nowElapsedRealtimeMs)
        running = false
        return true
    }

    fun resume(nowElapsedRealtimeMs: Long): Boolean {
        if (!started || running || elapsedMs >= durationMs) return false
        anchorElapsedRealtimeMs = nowElapsedRealtimeMs
        running = true
        return true
    }

    /** Seek to a clip-relative offset while preserving the running/paused state. */
    fun seek(positionMs: Long, nowElapsedRealtimeMs: Long): Long {
        require(positionMs >= 0L) { "Preview position must be non-negative." }
        elapsedMs = positionMs.coerceAtMost(durationMs)
        if (running) anchorElapsedRealtimeMs = nowElapsedRealtimeMs
        return elapsedMs
    }

    fun position(nowElapsedRealtimeMs: Long): Long =
        if (!started) 0L else positionAt(nowElapsedRealtimeMs)

    fun progress(nowElapsedRealtimeMs: Long): Double =
        (position(nowElapsedRealtimeMs).toDouble() / durationMs.toDouble()).coerceIn(0.0, 1.0)

    fun duration(): Long = durationMs

    fun isRunning(): Boolean = running

    fun isComplete(nowElapsedRealtimeMs: Long): Boolean =
        started && position(nowElapsedRealtimeMs) >= durationMs

    private fun positionAt(nowElapsedRealtimeMs: Long): Long {
        if (!running) return elapsedMs
        val delta = (nowElapsedRealtimeMs - anchorElapsedRealtimeMs).coerceAtLeast(0L)
        return (elapsedMs + delta).coerceAtMost(durationMs)
    }
}
