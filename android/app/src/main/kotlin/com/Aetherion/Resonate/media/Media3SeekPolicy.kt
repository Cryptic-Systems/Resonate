package com.Aetherion.Resonate.media

/**
 * Validates and bounds a native seek before it reaches an ExoPlayer deck.
 *
 * Unknown duration is allowed for seekable streams; non-seekable, missing,
 * negative, and otherwise invalid requests fail closed.
 */
internal object Media3SeekPolicy {
    fun resolve(
        requestedPositionMs: Long,
        durationMs: Long?,
        isSeekable: Boolean,
    ): Long? {
        if (!isSeekable || requestedPositionMs < 0L) return null
        if (durationMs != null && durationMs < 0L) return null
        return durationMs?.let { requestedPositionMs.coerceAtMost(it) }
            ?: requestedPositionMs
    }
}
